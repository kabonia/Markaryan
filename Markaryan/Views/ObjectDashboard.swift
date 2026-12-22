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

struct ObjectDashboard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @State private var barsShown = false
    /// «Ввести размеры» из шага «Обмер» — сразу экран ввода комнаты (а не вкладка «Дизайн»).
    @State private var manualRoom = false
    /// Дорогое для каждого кадра (расчёт материалов всех комнат, файл списка покупок, акт приёмки) — раз на появление и правку.
    @State private var facts = ObjectFacts()

    /// «Мой бюджет» — из объекта (виден всем участникам совместного доступа).
    private var limit: Double { store.budgetLimit(for: store.activeProjectID) }
    private var planned: Double { store.budgetPlanned }
    private var actual: Double { store.budgetActual }
    private var overspent: [ProjectBudgetItem] { store.budgetItems.filter { $0.included && $0.planned > 0 && $0.actual > $0.planned * 1.05 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ObjectKindAskChip()
            // Несколько сканов комнат дома — собрать из них весь дом (у квартиры и помещения не предлагаем).
            if store.objectKind.hasExterior { HouseFromRoomsNudge() }
            ObjectMoneyCard()
            BudgetLiveActivityToggle()
            stepsCard
            tasksCard
            PaymentStagesCard()
            ObjectTeamCard()
            ObjectVoiceCard()
            ObjectLinkedItems()
            ObjectToolsSection()
            ObjectShareCard()
            ObjectBackupCard()
            journalSection
        }
        .task(id: factsKey) { await loadFacts() }
        .assistantScreen("object", title: store.projectDisplayName, tools: Self.assistantTools,
                         details: { assistantDetails }, handle: { action in voiceHandle(action) })
        .navigationDestination(isPresented: $manualRoom) { MaketManualRoomView() }
        // Полосы «Пути объекта» растут при появлении (раньше их запускала карточка денег).
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.85).delay(0.15)) { barsShown = true } }
    }

    // MARK: Этапы: что сделано и что дальше

    private struct Step: Identifiable {
        let id: String
        let title: String
        let detail: String
        let done: Bool
        let icon: String
    }

    /// Шаги с готовыми (переведёнными) подписями: числа подставлены в перевод, а не в русскую строку.
    private var steps: [Step] {
        let object = store.activeProjectID ?? AppStore.looseWorkID
        let scans = links.items(in: object, kind: .houseScan).count
        let measured = !store.floorPlans.isEmpty || scans > 0
        let rooms = store.floorPlans.count
        let estimates = links.items(in: object, kind: .docEstimate).count
        let pictures = links.items(in: object, kind: .picture).count + store.floorPlans.filter { !$0.proposals.isEmpty }.count
        let doneTasks = store.projectTasks.filter { $0.status == .done }.count
        let inBuilding = store.objectKind.inBuilding
        let measureDetail = measured
            ? (inBuilding && scans == 0 ? String(format: "Комнат: %lld".tr, rooms) : String(format: "Комнат: %lld · домов: %lld".tr, rooms, scans))
            : (inBuilding ? "Скан комнат или размеры вручную" : "Скан комнаты или макет дома снаружи").tr
        let estimateHint = (store.objectKind == .apartment ? "Смета квартиры, по документам или материалы → «В бюджет»"
            : (store.objectKind == .premises ? "Смета помещения, по документам или материалы → «В бюджет»" : "Смета дома, по документам или материалы → «В бюджет»")).tr
        let estimateDetail = planned > 0
            ? String(format: "План %@".tr, CalculationEngine.money(planned)) + (estimates > 0 ? " · " + String(format: "смет: %lld".tr, estimates) : "")
            : estimateHint
        let purchaseDetail: String
        let purchaseDone: Bool
        if let shopping = facts.shopping {
            purchaseDetail = String(format: "Куплено %lld из %lld".tr, shopping.bought, shopping.total)
            purchaseDone = shopping.total > 0 && shopping.bought == shopping.total
        } else {
            purchaseDetail = facts.purchaseCount == 0 ? "Появится после расчёта материалов".tr : String(format: "Куплено %lld из %lld".tr, 0, facts.purchaseCount)
            purchaseDone = false
        }
        let taskCount = store.projectTasks.count
        let worksDetail = store.projectTasks.isEmpty ? "Смета → «План работ» или задачи вручную".tr
            : (AppLanguage.isRussian ? "Готово \(doneTasks) из \(taskCount) " + ShoppingText.plural(taskCount, "задачи", "задач", "задач")
                : String(format: "Готово %lld из %lld задач".tr, doneTasks, taskCount))
        return [
            Step(id: "measure", title: "Обмер", detail: measureDetail, done: measured, icon: "viewfinder"),
            Step(id: "materials", title: "Материалы", detail: (facts.materials ? "Посчитаны по скану" : "Откройте комнату → «Материалы, цены и визуализация»").tr, done: facts.materials, icon: "shippingbox.fill"),
            Step(id: "estimate", title: "Смета и бюджет", detail: estimateDetail, done: planned > 0, icon: "rublesign.circle.fill"),
            Step(id: "design", title: "Дизайн и визуализация", detail: pictures > 0 ? String(format: "Готово картинок и концепций: %lld".tr, pictures) : "Стиль комнаты или «Показать с этой отделкой»".tr, done: pictures > 0, icon: "paintpalette.fill"),
            Step(id: "purchase", title: "Закупка", detail: purchaseDetail, done: purchaseDone, icon: "cart.fill"),
            Step(id: "acceptance", title: "Приёмка работ", detail: acceptanceDetail, done: facts.acceptanceTotal > 0 && facts.acceptanceOpen == 0, icon: "checkmark.seal.fill"),
            Step(id: "works", title: "Работы", detail: worksDetail, done: !store.projectTasks.isEmpty && doneTasks == store.projectTasks.count, icon: "hammer.fill"),
        ]
    }

    private var acceptanceDetail: String {
        if facts.acceptanceTotal == 0 { return "Ровность с iPhone Pro и дефекты по фото → акт".tr }
        if facts.acceptanceOpen == 0 { return String(format: "Проверок %lld, замечаний нет".tr, facts.acceptanceTotal) }
        if AppLanguage.isRussian {
            return "Замечаний: \(facts.acceptanceOpen) из \(facts.acceptanceTotal) " + ShoppingText.plural(facts.acceptanceTotal, "проверки", "проверок", "проверок")
        }
        return String(format: "Замечаний: %lld из %lld проверок".tr, facts.acceptanceOpen, facts.acceptanceTotal)
    }

    // MARK: Дорогие факты — не на каждый кадр

    /// Когда пересчитывать: другой объект, комнаты, расчёты, задачи (и каждое появление экрана — `.task`).
    private var factsKey: String {
        let object = store.activeProjectID?.uuidString ?? "loose"
        return "\(object)|\(store.floorPlans.count)|\(store.calculations.count)|\(store.projectTasks.count)"
    }

    /// Материалы и закупка — расчёт по комнатам на главном потоке один раз, файл списка покупок — в фоне.
    @MainActor private func loadFacts() async {
        ObjectPurchase.migrateLegacyBought(store: store)
        var next = ObjectFacts()
        next.materials = store.floorPlans.contains { store.roomWorks(for: $0.id) != nil }
        next.purchaseCount = ObjectPurchase.lines(store: store).count
        let key = "acceptance.\(store.inObject ? store.activeProjectID?.uuidString ?? "loose" : "loose")"
        let checks = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([AcceptanceCheck].self, from: $0) } ?? []
        next.acceptanceTotal = checks.count
        next.acceptanceOpen = checks.filter { !$0.ok && !$0.fixed }.count
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let progress = await Task.detached(priority: .utility) { ShoppingListStore().progress(projectKey) }.value
        next.shopping = progress.map { ObjectFacts.Progress(bought: $0.bought, total: $0.total) }
        guard !Task.isCancelled else { return }
        if next != facts { facts = next }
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
                Text(step.detail).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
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

    /// Обмер: у квартиры и помещения — без «Макета дома снаружи» (он для дома снаружи).
    @ViewBuilder private var measureMenu: some View {
        Button("Скан комнаты", systemImage: "camera.metering.matrix") { store.showRoomScan = true }
        if store.objectKind.hasExterior {
            Button("Макет дома снаружи", systemImage: "house.lodge") { store.showHouseScan = true }
        } else {
            Button("Ввести размеры", systemImage: "ruler") { manualRoom = true }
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
            DashHeader(title: "Ближайшие задачи", link: open.isEmpty ? "Добавить" : String(format: "Все %lld".tr, store.projectTasks.count)) { ProjectTasksView() }
            if open.isEmpty {
                Text("Открытых задач нет. Добавьте вручную, голосом или из сметы → «План работ».").font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach(open.prefix(3)) { task in
                Button { complete(task) } label: {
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
                .accessibilityLabel(Text(String(format: "Отметить выполненной: %@".tr, task.title.tr)))
            }
            if !open.isEmpty { Text("Нажмите на задачу — она отметится выполненной.").font(.caption2).foregroundStyle(Theme.muted) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    /// Отметить выполненной одним касанием; 5 секунд — «Отменить» (статус возвращается прежний).
    private func complete(_ task: ProjectTask) {
        let store = self.store
        guard let index = store.projectTasks.firstIndex(where: { $0.id == task.id }) else { return }
        let previous = store.projectTasks[index].status
        let object = store.activeProjectID
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { store.projectTasks[index].status = .done }
        Haptics.success()
        UndoCenter.shared.offer("Задача выполнена".tr) {
            guard store.activeProjectID == object, let i = store.projectTasks.firstIndex(where: { $0.id == task.id }) else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { store.projectTasks[i].status = previous }
        }
    }

    // MARK: Журнал, фото, контроль, паспорт

    private var journalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Журнал и документы")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                NavigationLink { ProjectPhotoDiaryView() } label: {
                    DashTile(icon: "photo.stack.fill", palette: .pink, title: "Фото‑дневник", subtitle: store.projectPhotos.isEmpty ? "Скрытые работы и этапы на фото".tr : String(format: "Фото: %lld".tr, store.projectPhotos.count))
                }
                NavigationLink { ConstructionDiaryView() } label: {
                    DashTile(icon: "text.book.closed.fill", palette: .amber, title: "Журнал решений", subtitle: store.diary.isEmpty ? "Договорённости, даты, комментарии".tr : String(format: "Записей: %lld".tr, store.diary.count))
                }
                NavigationLink { ChecklistView() } label: {
                    DashTile(icon: "checkmark.shield.fill", palette: .green, title: "Чек‑листы контроля", subtitle: String(format: "Отмечено пунктов: %lld".tr, store.checklistDone.count))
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
                Label(String(format: "Смета больше бюджета на %@ (+%lld %%). Уберите часть работ или выберите «Эконом».".tr,
                             CalculationEngine.money(diff), Int(diff / limit * 100)), systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Label(String(format: "Укладываетесь в бюджет: запас %@.".tr, CalculationEngine.money(-diff)), systemImage: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        } else if limit == 0 && planned > 0 {
            Text("Укажите свой бюджет — покажем, укладывается ли смета.").font(.caption).foregroundStyle(Theme.muted)
        }
        if planned > 0 && actual > 0 {
            Text(String(format: "Потрачено %lld %% от сметы.".tr, Int(actual / planned * 100))).font(.caption).foregroundStyle(Theme.muted)
        }
    }
}

/// Сводка объекта, которую дорого считать на каждый кадр.
private struct ObjectFacts: Equatable {
    struct Progress: Equatable {
        var bought: Int
        var total: Int
    }
    /// Хотя бы в одной комнате посчитаны материалы.
    var materials = false
    /// Строк закупки из расчётов комнат и калькуляторов.
    var purchaseCount = 0
    /// Список покупок объекта (nil — списка ещё нет).
    var shopping: Progress?
    var acceptanceTotal = 0
    var acceptanceOpen = 0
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

// MARK: - Голосовой помощник в сводке объекта: одна кнопка — помощник слушает; оплата этапов и задачи по названию

/// Карточка «Скажите помощнику» в сводке объекта: одно нажатие открывает голосового помощника над экраном.
/// Бюджет, траты, задачи и заметки он ведёт общими командами; этапы оплаты и задачи объекта — инструментами obj.*.
struct ObjectVoiceCard: View {
    var body: some View {
        Button { Haptics.tap(); AssistantBus.shared.listen() } label: {
            HStack(spacing: 14) {
                Image(systemName: "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 54, height: 54)
                    .background(Theme.accentGradient, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Скажите помощнику").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("«Потратил 20 тысяч на плитку» · «Отметь оплату аванса» · «Задача купить клей»").font(.caption2).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(Text("Сказать команду помощнику"))
    }
}

extension ObjectDashboard {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("obj.payStage", "Отметить оплату этапа договора (уйдёт тратой в бюджет объекта)",
                      args: ["stage": "string — этап: название («аванс», «черновые работы») или номер с 1",
                             "amount": "number? — сумма, ₽; нет — сумма этапа по графику"]),
        AssistantTool("obj.unpayStage", "Снять отметку оплаты этапа", args: ["stage": "string — название или номер этапа"]),
        AssistantTool("obj.taskDone", "Отметить задачу объекта выполненной (или вернуть в работу)",
                      args: ["title": "string — какая задача", "done": "bool? — true выполнена (по умолчанию), false вернуть"]),
    ]

    /// Что видит помощник: бюджет и траты, перерасход, график платежей с отметками оплаты, открытые задачи.
    @MainActor var assistantDetails: String { Self.assistantDetails(store: store) }

    /// То же для любого экрана объекта: вкладки «Работы» и «Деньги» подключают эти инструменты помощника.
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

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? { Self.voiceHandle(action, store: store) }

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

    /// Сделать. Возвращает id созданной задачи или записи журнала — по нему её можно вернуть («отмени»); иначе nil.
    @discardableResult
    @MainActor func apply(store: AppStore) -> UUID? {
        switch self {
        case .budget(let v): store.setBudgetLimit(v, for: store.activeProjectID)
        case .spend(let v, let item):
            if let i = store.budgetItems.firstIndex(where: { $0.title == item }) { store.budgetItems[i].actual += v.rounded() }
            else { var b = ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: item); b.actual = v.rounded(); store.budgetItems.append(b) }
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
                    Label(action.title, systemImage: "wand.and.stars").font(.footnote.weight(.semibold)).foregroundStyle(Theme.assistant)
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
    /// Когда объект последний раз сошёлся с сервером (nil — ещё не синхронизировали или доступ выключен).
    static func syncedAt(_ id: UUID) -> Date? { UserDefaults.standard.object(forKey: "objectShareSynced.\(id.uuidString)") as? Date }
    private static func remember(_ id: UUID, code: String?, version: Int) {
        UserDefaults.standard.set(code, forKey: "objectShareCode.\(id.uuidString)")
        UserDefaults.standard.set(version, forKey: "objectShareVersion.\(id.uuidString)")
        if code == nil {
            UserDefaults.standard.removeObject(forKey: "objectShareSynced.\(id.uuidString)")
        } else {
            UserDefaults.standard.set(Date(), forKey: "objectShareSynced.\(id.uuidString)")
        }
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

    /// Объект без фото (они остаются в телефоне) — в JSON для сервера. Из команды — только те, кого отметили
    /// «Видно участникам объекта», и без личных заметок; в задачах — без контактов исполнителей, которых не показали.
    private static func payload(_ w: ProjectWorkspace) throws -> Any {
        var copy = w
        copy.projectPhotos = []
        if let team = copy.team {
            // Отметка правки личного участника не уходит, вместо неё — «надгробие»: у соавтора участник, которого
            // сделали личным, пропадает, а не возвращается общим при следующем слиянии (у себя он остаётся — merged).
            var stamps = copy.stamps ?? [:]
            var buried = copy.deletedIDs ?? [:]
            for member in team where !member.shared {
                let key = ProjectWorkspace.SyncKey.team + member.id.uuidString
                if let stamp = stamps.removeValue(forKey: key) { buried[key] = max(buried[key] ?? .distantPast, stamp) }
            }
            copy.stamps = stamps.isEmpty ? nil : stamps
            copy.deletedIDs = buried.isEmpty ? nil : buried
            copy.team = team.filter(\.shared).map { member in
                var shared = member
                shared.note = nil
                return shared
            }
        }
        // Задачи: имя и контакты исполнителя уходят, только если это общий участник команды (или его нет в команде —
        // тогда имя, но без телефона и Telegram).
        let team = w.team ?? []
        func digits(_ s: String?) -> String { String((s ?? "").filter(\.isNumber).suffix(10)) }
        func handle(_ s: String?) -> String { (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" } }
        let sharedPhones = Set(team.filter(\.shared).map { digits($0.phone) }.filter { !$0.isEmpty })
        let sharedHandles = Set(team.filter(\.shared).map { handle($0.telegram) }.filter { !$0.isEmpty })
        let sharedNames = Set(team.filter(\.shared).map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        let privateNames = Set(team.filter { !$0.shared }.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        copy.tasks = copy.tasks.map { task in
            var t = task
            if !sharedPhones.contains(digits(t.assigneePhone)) { t.assigneePhone = nil }
            if !sharedHandles.contains(handle(t.assigneeTelegram)) { t.assigneeTelegram = nil }
            let name = t.assignee.trimmingCharacters(in: .whitespaces).lowercased()
            if privateNames.contains(name) && !sharedNames.contains(name) { t.assignee = "" }
            return t
        }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(copy))
    }
    private static func decode(_ any: Any?) -> ProjectWorkspace? {
        guard let any, let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(ProjectWorkspace.self, from: data)
    }

    /// Слить правки: у каждой позиции побеждает более поздняя правка, удаление новее правки убирает позицию
    /// (`ProjectWorkspace.merged`). Фото и личные участники команды остаются свои.
    static func merge(local: ProjectWorkspace, remote: ProjectWorkspace) -> ProjectWorkspace {
        ProjectWorkspace.merged(local: local, remote: remote)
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
                // Пока шёл запрос, здесь могли что-то поправить — сливаем с тем, что есть сейчас, а не с отправленным.
                let current = store.workspaceSnapshot(id) ?? local
                store.replaceWorkspace(merge(local: current, remote: remote))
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

    /// Объект удалён на iPhone: закрыть доступ на сервере (владелец — объект удаляется, участник — выходит из него).
    /// Код берётся заранее: настройки объекта к этому времени уже стёрты.
    static func leave(code: String) async {
        _ = try? await request("v1/objects/\(code)/leave", method: "POST", body: [:])
    }
}

struct ObjectShareCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var busy = false
    @State private var message: String?
    @State private var joinCode = ""
    @State private var joining = false
    @State private var confirmLeave = false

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
                    ShareLink(item: String(format: "Откройте %1$@ → Работы → Команда → «Открыть объект по коду» и введите код %2$@".tr, Brand.name, code)) {
                        Image(systemName: "square.and.arrow.up").font(.headline).foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44).background(Theme.accentTint, in: Circle())
                    }
                    .accessibilityLabel("Поделиться")
                }
                .padding(14)
                .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 10) {
                    Button { Task { await run { try await ObjectSync.sync(id, store: store); return "Синхронизировано".tr } } } label: { SecondaryActionLabel(title: busy ? "Синхронизируем…" : "Синхронизировать", icon: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { confirmLeave = true } label: { SecondaryActionLabel(title: "Выключить", icon: "person.crop.circle.badge.xmark") }
                }
                .buttonStyle(PremiumPressStyle()).disabled(busy)
                if let synced = ObjectSync.syncedAt(id) {
                    Text(String(format: "Синхронизировано: %@".tr, synced.formatted(.relative(presentation: .named))))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Text("Супруг или прораб видят смету, бюджет, задачи и комнаты и вносят свои правки. Фото остаются у каждого в телефоне.").font(.caption2).foregroundStyle(Theme.muted)
            } else {
                Button { Task { await run { let c = try await ObjectSync.share(id, store: store); return String(format: "Код объекта: %@".tr, c) } } } label: {
                    SecondaryActionLabel(title: busy ? "Готовим…" : "Пригласить супруга или прораба", icon: "person.2.fill")
                }
                .buttonStyle(PremiumPressStyle()).disabled(busy || !store.inObject)
            }
            Button { joining = true } label: {
                Label("Открыть объект по коду", systemImage: "key.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            if let message { Text(message).font(.caption).foregroundStyle(Theme.muted) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .task(id: store.activeProjectID) { if ObjectSync.code(id) != nil { try? await ObjectSync.sync(id, store: store) } }
        .confirmationDialog("Выключить совместный доступ?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Выключить", role: .destructive) { Task { await ObjectSync.leave(id); message = "Совместный доступ выключен".tr; Haptics.success() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Участники перестанут получать изменения. Ваши данные останутся на этом iPhone.")
        }
        .alert("Открыть по коду", isPresented: $joining) {
            TextField("8 букв и цифр", text: $joinCode).textInputAutocapitalization(.characters)
            Button("Открыть") { Task { await run { try await ObjectSync.join(joinCode, store: store); return "Объект открыт".tr } } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Код вам пришлёт владелец объекта.") }
    }

    private func run(_ work: () async throws -> String) async {
        busy = true; defer { busy = false }
        do { message = try await work(); Haptics.success() } catch { message = error.localizedDescription }
    }
}

// MARK: - Команда объекта: прораб, мастера, дизайнер, магазин, УК

/// Черновик участника для листа правки.
private struct TeamDraft: Identifiable {
    var member: ObjectTeamMember
    var isNew: Bool
    var id: UUID { member.id }
}

/// Убрать участника из команды открытого объекта; 5 секунд — «Отменить».
@MainActor private func removeTeamMember(_ id: UUID, store: AppStore) {
    guard let index = store.projectTeam.firstIndex(where: { $0.id == id }) else { return }
    let removed = store.projectTeam.remove(at: index)
    let object = store.activeProjectID
    Haptics.warning()
    UndoCenter.shared.offer("Участник убран из команды".tr) {
        guard store.activeProjectID == object, !store.projectTeam.contains(where: { $0.id == removed.id }) else { return }
        store.projectTeam.insert(removed, at: min(index, store.projectTeam.count))
    }
}

/// «Команда объекта»: люди этого объекта с ролями — позвонить и написать в одно касание; добавить из «Моих мастеров»
/// или вручную. Участникам совместного доступа видны только отмеченные «Видно участникам объекта», без заметок.
struct ObjectTeamCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var editing: TeamDraft?
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Команда объекта").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                addMenu
            }
            if store.projectTeam.isEmpty {
                Text("Прораб, мастера, дизайнер, магазин и УК — позвонить и написать в одно касание.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.projectTeam) { member in memberRow(member) }
                }
                MaketHint("Нажмите на участника, чтобы изменить роль, телефон или убрать его из команды.", key: "object.team.edit")
            }
            NavigationLink { ContactsBookView() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.rectangle.stack.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    Text("Мои мастера и магазины").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            CallMasterButton(scope: scope)
            NearbyStoresButton()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .sheet(item: $editing) { draft in TeamMemberEditor(draft: draft).environmentObject(store) }
        .sheet(isPresented: $picking) {
            TeamContactPicker(taken: Set(store.projectTeam.compactMap(\.contactID))) { contact in add(contact) }
        }
    }

    private var addMenu: some View {
        Menu {
            Button { picking = true } label: { Label("Из моих мастеров", systemImage: "person.crop.rectangle.stack") }
            Button { editing = TeamDraft(member: ObjectTeamMember(name: ""), isNew: true) } label: { Label("Вручную", systemImage: "square.and.pencil") }
        } label: {
            Label("Добавить", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
        }
        .accessibilityLabel(Text("Добавить в команду"))
    }

    private func memberRow(_ member: ObjectTeamMember) -> some View {
        let role = ContactRole(rawValue: member.role)
        return HStack(spacing: 10) {
            Button { editing = TeamDraft(member: member, isNew: false) } label: {
                HStack(spacing: 12) {
                    GradientIconTile(role?.icon ?? "person.crop.circle", palette: Self.palette(role), size: 38)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(member.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            if member.shared {
                                Image(systemName: "person.2.fill").font(.caption2).foregroundStyle(Theme.accent)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(subtitle(member, role: role)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(member.name + ", " + subtitle(member, role: role) + (member.shared ? ", " + "видно участникам объекта".tr : "")))
            .accessibilityHint(Text("Изменить"))
            if member.phone != nil || member.telegram != nil {
                ContactActionsMenu(name: member.name, phone: member.phone, telegram: member.telegram,
                                   message: message(for: role), contactID: member.contactID)
            }
        }
        .padding(10)
        .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            Button("Изменить", systemImage: "pencil") { editing = TeamDraft(member: member, isNew: false) }
            Button("Убрать из команды", systemImage: "person.badge.minus", role: .destructive) { removeTeamMember(member.id, store: store) }
        }
    }

    /// Роль и телефон: «Прораб / технадзор · +7 918 123-45-67».
    private func subtitle(_ member: ObjectTeamMember, role: ContactRole?) -> String {
        let roleTitle = role?.title.tr ?? member.role
        let phone = member.phone.map { PhoneRU.normalize($0).map(PhoneRU.display) ?? $0 }
        return [roleTitle, phone ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Готовый текст сообщения (без цен). Прорабу — просьба о фотоотчёте.
    private func message(for role: ContactRole?) -> String? {
        role == .foreman ? "Пришлите, пожалуйста, фотоотчёт за сегодня.".tr : nil
    }

    private static func palette(_ role: ContactRole?) -> IconPalette {
        switch role {
        case .master?, .brigade?: return .orange
        case .foreman?: return .green
        case .designer?: return .violet
        case .store?, .supplier?: return .amber
        case .management?: return .blue
        case .other?, nil: return .slate
        }
    }

    /// Что сделать — открытые задачи объекта, иначе комнаты с площадью. Только город, без адреса и без цены рынка.
    private var scope: WorkScope {
        var lines = store.projectTasks.filter { $0.status != .done }.prefix(12).map { ScopeLine(name: $0.title) }
        if lines.isEmpty {
            lines = store.floorPlans.prefix(12).map { plan in
                ScopeLine(name: plan.name, quantity: (plan.area * 10).rounded() / 10, unit: "м²")
            }
        }
        let title: String = switch store.objectKind {
        case .apartment: "Ремонт квартиры".tr
        case .premises: "Ремонт помещения".tr
        case .house: "Ремонт дома".tr
        }
        return WorkScope(title: title, lines: Array(lines), place: store.projectCityOrNil)
    }

    private func add(_ contact: CraftContact) {
        guard !store.projectTeam.contains(where: { $0.contactID == contact.id }) else { return }
        store.projectTeam.append(ObjectTeamMember(name: contact.name, role: contact.role.rawValue, phone: contact.phone,
                                                  telegram: contact.telegram, contactID: contact.id))
        Haptics.success()
    }
}

/// Лист участника команды: имя, роль, телефон, Telegram, заметка (только на этом iPhone) и «Видно участникам объекта».
private struct TeamMemberEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var member: ObjectTeamMember
    private let isNew: Bool

    init(draft: TeamDraft) {
        _member = State(initialValue: draft.member)
        isNew = draft.isNew
    }

    private var cleanName: String { member.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func text(_ path: WritableKeyPath<ObjectTeamMember, String?>) -> Binding<String> {
        Binding(get: { member[keyPath: path] ?? "" }, set: { member[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Имя или название", text: $member.name).textContentType(.name)
                    Picker("Роль", selection: $member.role) {
                        ForEach(ContactRole.allCases) { role in
                            Label(role.title.tr, systemImage: role.icon).tag(role.rawValue)
                        }
                        if ContactRole(rawValue: member.role) == nil { Text(member.role).tag(member.role) }
                    }
                }
                Section("Связь") {
                    TextField("Телефон", text: text(\.phone)).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("Telegram", text: text(\.telegram)).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    TextField("Заметка", text: text(\.note), axis: .vertical).lineLimit(2...5)
                } footer: {
                    Text("Заметка остаётся только на этом iPhone.")
                }
                Section {
                    Toggle("Видно участникам объекта", isOn: $member.shared)
                } footer: {
                    Text("Имя и телефон увидят участники объекта")
                }
                if !isNew {
                    Section {
                        Button("Убрать из команды", role: .destructive) {
                            removeTeamMember(member.id, store: store)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle((isNew ? "Новый участник" : "Участник команды").tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() }.disabled(cleanName.isEmpty) }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func save() {
        var clean = member
        clean.name = cleanName
        let phone = clean.phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        clean.phone = phone.isEmpty ? nil : (PhoneRU.normalize(phone) ?? phone)
        let telegram = clean.telegram?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        clean.telegram = telegram.isEmpty ? nil : telegram
        let note = clean.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        clean.note = note.isEmpty ? nil : note
        if let index = store.projectTeam.firstIndex(where: { $0.id == clean.id }) {
            if store.projectTeam[index] != clean { store.projectTeam[index] = clean }
        } else {
            store.projectTeam.append(clean)
        }
        Haptics.success()
        dismiss()
    }
}

/// Выбор из «Моих мастеров и магазинов» (кто уже в команде — не показан).
private struct TeamContactPicker: View {
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    let taken: Set<UUID>
    let pick: (CraftContact) -> Void
    @State private var query = ""

    private var available: [CraftContact] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return book.contacts.filter { contact in
            !taken.contains(contact.id)
                && (q.isEmpty || contact.name.lowercased().contains(q) || (contact.company ?? "").lowercased().contains(q))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if book.contacts.isEmpty {
                    Section {
                        Text("В «Моих мастерах и магазинах» пока никого нет.").foregroundStyle(Theme.muted)
                        NavigationLink { ContactsBookView() } label: {
                            Label("Мои мастера и магазины", systemImage: "person.crop.rectangle.stack")
                        }
                    }
                } else if available.isEmpty && query.isEmpty {
                    Text("Все из «Моих мастеров» уже в команде.").foregroundStyle(Theme.muted)
                }
                ForEach(available) { contact in
                    Button {
                        pick(contact)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: contact.role.icon).foregroundStyle(Theme.accent).frame(width: 28)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(contact.name).foregroundStyle(Theme.ink)
                                Text([contact.role.title.tr, contact.company ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    .accessibilityHint(Text("Добавить в команду объекта"))
                }
            }
            .searchable(text: $query)
            .navigationTitle("Из моих мастеров".tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
}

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
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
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
                    .font(.caption).foregroundStyle(Theme.muted)
                if exported.skipped > 0 {
                    Text(String(format: "Не поместилось файлов: %lld — они остались на этом iPhone.".tr, exported.skipped))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.danger)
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

    /// Восстановить новым объектом; итог — в окне «Резервная копия» у корня приложения.
    @MainActor private func restore(_ url: URL) async {
        busy = true
        defer { busy = false }
        await store.restoreBackupFile(url)
    }
}
