import SwiftUI
import UIKit
import UserNotifications

// MARK: - Закупки: список покупок объекта
//
// Список собирается из расчётов материалов комнат, калькуляторов, добавленных в объект, и смет («В список
// покупок»). Герой с кольцом прогресса, чипы этапов, группы по этапам или отделам магазина, отметки «в корзине /
// куплено», план и факт цены, «Записать в траты» (бюджет объекта), сканер штрихкодов с памятью кодов,
// напоминание «Напомнить купить», «Отправить». Логика — Core/ShoppingList.swift (проверяется на Linux).

/// Что добавить в список при открытии: строки одного источника (комната, калькулятор, смета).
struct ShoppingImportPayload {
    var source: ShoppingImportSource
    var lines: [ShoppingSourceLine]

    init(source: ShoppingImportSource, lines: [ShoppingSourceLine]) {
        self.source = source
        self.lines = lines
    }

    /// Расчёт материалов комнаты, с найденными ценами города, если искали.
    static func room(_ plan: FloorPlan, groups: [MaterialGroup], prices: MarketEstimate? = nil) -> ShoppingImportPayload {
        var byName: [String: Double] = [:]
        for row in prices?.items ?? [] where row.hasPrice {
            if let price = row.typical, byName[row.name] == nil { byName[row.name] = price }
        }
        return ShoppingImportPayload(source: ShoppingImportSource(key: "room-" + plan.id.uuidString, title: plan.name),
                                     lines: ShoppingImport.materials(groups, prices: byName))
    }

    /// Результат калькулятора (с ценой из поля «Цена материала»).
    static func calculation(_ kind: CalculationKind, result: CalculationResult, values: [String: String], key: String? = nil) -> ShoppingImportPayload {
        ShoppingImportPayload(source: ShoppingImportSource(key: key ?? "calc-" + kind.rawValue, title: kind.title.tr),
                              lines: ShoppingImport.calculation(kind: kind, result: result, values: values))
    }

    /// Строки сметы с ценой материала (смета дома, типовая смета).
    static func estimate(key: String, title: String, lines: [ShoppingSourceLine]) -> ShoppingImportPayload {
        ShoppingImportPayload(source: ShoppingImportSource(key: key, title: title), lines: lines)
    }

    /// Всё, что уже посчитано в объекте: комнаты с открытым расчётом материалов и калькуляторы, добавленные в объект.
    @MainActor static func project(store: AppStore) -> [ShoppingImportPayload] {
        var out: [ShoppingImportPayload] = []
        for plan in store.floorPlans {
            // Работы комнаты — из объекта (с правками соавтора); старое место в UserDefaults читает сам AppStore.
            guard let works = store.roomWorks(for: plan.id) else { continue }
            out.append(room(plan, groups: RoomMaterials.calculate(plan, works: works)))
        }
        // Тот же ключ объекта, что у шага «Закупка» на экране объекта (без активного объекта — «вне объекта»).
        let object = store.activeProjectID ?? AppStore.looseWorkID
        for link in ObjectLinks.shared.items(in: object, kind: .calculation) {
            guard let calc = store.calculations.first(where: { $0.id.uuidString == link.itemID }) else { continue }
            out.append(calculation(calc.kind, result: calc.result, values: calc.values, key: "calc-" + calc.id.uuidString))
        }
        return out.filter { !$0.lines.isEmpty }
    }
}

struct ShoppingListView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    /// Пример (снимки экрана, витрина): не сохраняется и не трогает бюджет.
    private let demo: ShoppingList?
    private let incoming: ShoppingImportPayload?

    @State private var list = ShoppingList(projectKey: "", title: "")
    @State private var memory = ShoppingBarcodeMemory()
    @State private var loaded = false
    /// Группировка и «скрыть купленное» запоминаются между открытиями списка.
    @AppStorage("shopping.grouping") private var grouping: ShoppingGrouping = .stage
    @State private var stageFilter: ShoppingStage?
    @AppStorage("shopping.hideBought") private var hideBought = false
    @State private var sheet: ShoppingSheet?
    @State private var scanning = false
    @State private var toast: ShoppingToast?
    @State private var notificationsDenied = false
    @State private var confirmClear = false
    /// Лист, который откроется, когда закроется сканер или текущий лист (два листа сразу SwiftUI не показывает).
    @State private var pendingSheet: ShoppingSheet?

    private let io = ShoppingListStore()

    /// «Штрихкод» из поиска: список открывается сразу со сканером.
    private let scansAtOnce: Bool
    @State private var scannedAtOnce = false

    init(demo: ShoppingList? = nil, importing: ShoppingImportPayload? = nil, scansAtOnce: Bool = false) {
        self.scansAtOnce = scansAtOnce
        self.demo = demo
        self.incoming = importing
        if let demo { _list = State(initialValue: demo) }
    }

    /// Совпадает с ключом шага «Закупка» на экране объекта (`ShoppingListStore().progress(object.uuidString)`).
    private var projectKey: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }
    private var totals: ShoppingTotals { list.totals() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if list.isEmpty {
                    if loaded { emptyState } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
                } else {
                    hero
                    if totals.needed + totals.inCart > 0 {
                        MaketActionGroup { PlaceRow(.compareShops, "bag", "Где дешевле", "сравним магазины по этому списку", clip: "bag", last: true) }
                    }
                    spendBanner
                    reminderCard
                    controls
                    MaketHint("Кружок слева — отметить купленным. Нажмите на позицию — цена, где купить, удалить.", key: "shopping.rows")
                    suggestions
                    groupsList
                    footer
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .readableWidth()
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: list)
        }
        .screenBackground(mesh: false)
        .navigationTitle("Список покупок")
        .navigationBarTitleDisplayMode(.inline)
        .assistantScreen("shopping", title: "Список покупок".tr, tools: Self.assistantTools,
                         details: { assistantDetails }, snapshot: { voiceSnapshot() }, restore: { voiceRestore($0) },
                         handle: { action in voiceHandle(action) })
        .featureIntro(.purchase)
        .safeAreaInset(edge: .bottom) { cartBar }
        .overlay(alignment: .top) { toastView }
        .sheet(item: $sheet, onDismiss: presentPending) { sheetView($0) }
        .fullScreenCover(isPresented: $scanning, onDismiss: presentPending) {
            BarcodeScannerView { handleScan($0) }
        }
        .alert("Уведомления выключены", isPresented: $notificationsDenied) {
            Button("Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Не сейчас", role: .cancel) {}
        } message: {
            Text("Разрешите уведомления для приложения в Настройках — тогда напомним, что купить.")
        }
        .confirmationDialog("Очистить список покупок?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) { clearAll() }
        } message: {
            Text("Траты, уже записанные в бюджет, останутся.")
        }
        .onAppear(perform: load)
        .task { await openScanner() }
        .onChange(of: list) { _, newValue in save(newValue) }
        .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.received)) { reload($0) }
        .task { await StoreSearchCatalog.shared.refresh(city: store.projectCityOrNil ?? "") }
    }

    // MARK: Загрузка и сохранение

    private func load() {
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
        guard !loaded else { return }
        defer { loaded = true }
        guard demo == nil else { return }
        memory = io.loadMemory()
        // Новый список — без общего запаса: расчёты комнат, калькуляторы и сметы уже считают с запасом (у старых списков — как было).
        var current = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        current.title = store.projectDisplayName
        current.dropMissingRooms(existing: Set(store.floorPlans.map(\.id)))
        // Посчитанное в объекте подтягивается само: повторное добавление того же источника не задваивает.
        var added = 0
        for payload in ShoppingImportPayload.project(store: store) {
            added += current.merge(payload.lines, from: payload.source, automatic: true).added
        }
        if let incoming {
            let report = current.merge(incoming.lines, from: incoming.source)
            added += report.added
            if report.changed { show(String(format: "«%@»: добавлено %lld, обновлено %lld".tr, incoming.source.title, report.added, report.updated)) }
        } else if added > 0 {
            show(String(format: "Из сметы добавлено позиций: %lld".tr, added))
        }
        list = current
    }

    /// Камера — после перехода: обложка, вставшая раньше, сорвала бы анимацию страницы.
    private func openScanner() async {
        guard scansAtOnce, !scannedAtOnce else { return }
        scannedAtOnce = true
        try? await Task.sleep(for: .milliseconds(450))
        scanning = true
    }

    private func save(_ value: ShoppingList) {
        guard demo == nil, loaded, !value.projectKey.isEmpty else { return }
        try? io.save(value)
    }

    /// Соавтор отметил купленное или поправил список — показать его правки.
    private func reload(_ note: Notification) {
        guard demo == nil, loaded, note.object as? String == list.projectKey, let fresh = io.load(list.projectKey) else { return }
        list = fresh
    }

    private func saveMemory() {
        guard demo == nil else { return }
        try? io.saveMemory(memory)
    }

    private func refreshFromProject() {
        var report = ShoppingMergeReport()
        report.removed += list.dropMissingRooms(existing: Set(store.floorPlans.map(\.id)))
        for payload in ShoppingImportPayload.project(store: store) {
            let r = list.merge(payload.lines, from: payload.source)
            report.added += r.added
            report.updated += r.updated
            report.removed += r.removed
        }
        Haptics.success()
        show(report.changed ? String(format: "Обновлено: +%lld, изменено %lld".tr, report.added, report.updated + report.removed) : "Список уже совпадает со сметой".tr)
    }

    private func clearAll() {
        // Очищенное не возвращается при следующем открытии; «Обновить из сметы» вернёт.
        list.clear()
        cancelReminder()
    }

    // MARK: Герой

    private var hero: some View {
        let t = totals
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                ProgressRing(progress: t.progress, size: 88, lineWidth: 7, caption: "куплено", onPhoto: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: list.title.isEmpty ? "Закупка".tr : list.title)
                        .font(.captionMedium).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    Text("Куплено \(t.bought) из \(t.items)")
                        .font(.title2.weight(.heavy)).foregroundStyle(.white).monospacedDigit()
                        .contentTransition(.numericText(value: Double(t.bought)))
                    if t.planned > 0 || t.spent > 0 {
                        Text(String(format: "Потрачено %@ из %@".tr, CalculationEngine.money(t.spent), CalculationEngine.money(max(t.planned, t.spent))))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9)).monospacedDigit()
                            .minimumScaleFactor(0.7).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if t.remaining > 0 { ShoppingHeroPill(icon: "bag", text: String(format: "Осталось ≈ %@".tr, CalculationEngine.money(t.remaining))) }
                if t.savings > 0.5 { ShoppingHeroPill(icon: "arrow.down.circle", text: String(format: "Экономия %@".tr, CalculationEngine.money(t.savings))) }
                if t.unpriced > 0 { ShoppingHeroPill(icon: "questionmark.circle", text: String(format: "Без цены: %lld".tr, t.unpriced)) }
            }
            HStack(spacing: 10) {
                HeroButton("Сканировать", icon: "barcode.viewfinder", primary: true) { scanning = true }
                HeroButton("Добавить", icon: "plus") { sheet = .add(code: nil) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 18, x: 0, y: 10)
    }

    // MARK: Траты

    @ViewBuilder private var spendBanner: some View {
        let lines = list.unrecordedSpend()
        if !lines.isEmpty {
            let total = lines.reduce(0) { $0 + $1.amount }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    GradientIconTile("rublesign.circle.fill", palette: .green, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Записать в траты").font(.cardTitle).foregroundStyle(Theme.ink)
                        Text(verbatim: lines.map { "\($0.title.tr) — \(CalculationEngine.money($0.amount))" }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button { recordSpend(lines) } label: {
                        Label(String(format: "Записать %@".tr, CalculationEngine.money(total)), systemImage: "checkmark")
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button { list.markSpendRecorded(lines.flatMap(\.itemIDs)) } label: {
                        Text("Не нужно").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(16)
            .softCard(radius: 22)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// Купленное — в факт бюджета объекта по статьям (как «Потратил 20 тысяч на плитку» у помощника).
    private func recordSpend(_ lines: [ShoppingSpendLine]) {
        let total = lines.reduce(0) { $0 + $1.amount }
        if demo == nil, let draft = store.purchaseDraft(list, ids: lines.flatMap(\.itemIDs)) { store.recordPurchase(draft, list: $list) }
        list.markSpendRecorded(lines.flatMap(\.itemIDs).filter { list.item($0)?.recordedCount == nil })
        Haptics.success()
        show(String(format: "В бюджет объекта: %@".tr, CalculationEngine.money(total)))
    }

    // MARK: Напоминание

    @ViewBuilder private var reminderCard: some View {
        if let date = list.reminder, date > Date() {
            HStack(spacing: 12) {
                GradientIconTile("bell.badge.fill", palette: .amber, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Напомню купить").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                    Text(verbatim: date.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Изменить") { sheet = .reminder }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                Button { cancelReminder() } label: {
                    Text("Отменить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("Отменить напоминание")
            }
            .padding(14)
            .softCard(radius: 20)
        }
        // Предложение «Напомнить купить» — строкой в «Действиях со списком» внизу: наверху только то, что уже стоит.
    }

    /// Напоминание поставлено и ещё не прошло.
    private var reminderActive: Bool {
        if let date = list.reminder, date > Date() { return true }
        return false
    }

    private func scheduleReminder(_ date: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied:
            notificationsDenied = true
            return
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            guard granted else { notificationsDenied = true; return }
        default:
            break
        }
        let content = UNMutableNotificationContent()
        content.title = list.reminderTitle + (list.title.isEmpty ? "" : " · " + list.title)
        content.body = list.reminderBody()
        guard NotifyPrefs.configure(content, .deliveries, at: date) else {
            show("Уведомления о доставках выключены: Профиль → Уведомления".tr)
            return
        }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let request = UNNotificationRequest(identifier: reminderID, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        do {
            try await center.add(request)
            list.reminder = date
            Haptics.success()
            show(String(format: "Напомню %@".tr, date.formatted(.dateTime.day().month().hour().minute())))
        } catch {
            show("Не удалось поставить напоминание".tr)
        }
    }

    private func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
        list.reminder = nil
    }

    private var reminderID: String { "shopping-" + ShoppingListStore.fileName(for: list.projectKey) }

    // MARK: Фильтры

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            PillSegmented(selection: $grouping, segments: [
                PillSegment("По этапам", value: ShoppingGrouping.stage, icon: "list.number"),
                PillSegment("По отделам", value: ShoppingGrouping.section, icon: "storefront")
            ], style: .neutral)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GlassChip("Все", icon: "square.grid.2x2", selected: stageFilter == nil) { stageFilter = nil }
                    ForEach(ShoppingStage.allCases) { stage in
                        let count = list.count(stage: stage)
                        if count > 0 {
                            GlassChip("\(stage.shortTitle.tr) · \(count)", icon: stage.symbol, palette: Self.palette(stage),
                                      selected: stageFilter == stage) { stageFilter = stageFilter == stage ? nil : stage }
                        }
                    }
                    GlassChip(hideBought ? "Показать купленное" : "Скрыть купленное", icon: hideBought ? "eye" : "eye.slash",
                              selected: hideBought) { hideBought.toggle() }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let forgotten = ShoppingSuggestions.forgotten(in: list).filter { !list.dismissedSuggestions.contains($0.name) }
        if !forgotten.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                KickerLabel("Часто забывают", icon: "lightbulb.fill", color: Theme.accent)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(forgotten) { s in
                            HStack(spacing: 6) {
                                Button {
                                    list.addCustom(name: s.name.tr, unit: s.unit, count: s.count, stage: .tools)
                                    Haptics.tap()
                                } label: {
                                    Label(s.name.tr, systemImage: "plus.circle.fill")
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                }
                                Button { list.dismissedSuggestions.append(s.name) } label: {
                                    Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Theme.faint)
                                }
                                .accessibilityLabel("Скрыть подсказку")
                            }
                            .padding(.horizontal, 12).frame(height: 38)
                            .glassPanel(in: MaketPlate(), chip: true)
                            .overlay(MaketPlate().strokeBorder(Theme.hairline))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: Список

    @ViewBuilder private var groupsList: some View {
        let groups = list.groups(by: grouping, stage: stageFilter, hideBought: hideBought)
        if groups.isEmpty {
            Text(hideBought ? LocalizedStringKey("Всё куплено — молодцы!") : LocalizedStringKey("На этом этапе покупок нет."))
                .font(.subheadline).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 24)
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: group.symbol).font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    Text(group.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    Text(verbatim: "\(group.bought)/\(group.items.count)").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).monospacedDigit()
                    Spacer()
                    if group.planned > 0 {
                        Text(verbatim: CalculationEngine.money(group.planned)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                .padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 96) }
                        ShoppingItemRow(item: item, reserve: list.reserve, origins: list.sources.count > 1 ? list.origins(of: item) : [],
                                        request: list.lastRequest(for: item.id),
                                        toggle: { toggleBought(item) }, open: { sheet = .edit(item.id) })
                            .contextMenu { rowMenu(item) }
                    }
                }
                .padding(.vertical, 4)
                .softCard(radius: 22)
            }
        }
    }

    @ViewBuilder private func rowMenu(_ item: ShoppingItem) -> some View {
        if item.status != .bought {
            Button { list.toggleCart(item.id); Haptics.tap() } label: {
                Label(item.status == .inCart ? "Убрать из корзины" : "В корзину", systemImage: item.status == .inCart ? "cart.badge.minus" : "cart.badge.plus")
            }
        }
        Button { toggleBought(item) } label: {
            Label(item.isBought ? "Не куплено" : "Куплено", systemImage: item.isBought ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Button { sheet = .whereToBuy(item.id) } label: { Label("Где купить", systemImage: "magnifyingglass") }
        Button { sheet = .edit(item.id) } label: { Label("Изменить", systemImage: "pencil") }
        Button(role: .destructive) { remove(item.id) } label: { Label("Удалить", systemImage: "trash") }
    }

    /// Удалить позицию; 10 секунд — «Отменить»: позиция возвращается на своё место (и в файл списка, если экран уже закрыт).
    private func remove(_ id: UUID) {
        guard let index = list.items.firstIndex(where: { $0.id == id }) else { return }
        let item = list.items[index]
        let sources = list.sources.filter { item.contributions[$0.key] != nil }
        let key = list.projectKey
        let persist = demo == nil && loaded && !key.isEmpty
        let io = self.io
        let state = $list
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { list.remove(id) }
        Haptics.warning()
        UndoCenter.shared.deleted("Позиция удалена".tr) {
            if persist, var saved = io.load(key) {
                saved.restore(item, at: index, sources: sources)
                try? io.save(saved)
            }
            guard state.wrappedValue.projectKey == key else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { state.wrappedValue.restore(item, at: index, sources: sources) }
        }
    }

    private func toggleBought(_ item: ShoppingItem) {
        list.toggleBought(item.id)
        guard let updated = list.item(item.id) else { return }
        if updated.isBought {
            Haptics.success()
            if updated.effectivePrice == nil {
                show(String(format: "«%@» куплено. Укажите цену — запишем в траты".tr, updated.name.tr), action: ("Цена".tr, { sheet = .edit(updated.id) }))
            }
        } else {
            Haptics.tap()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !list.sources.isEmpty {
                Text(String(format: "Из сметы: %@".tr, list.sources.map(\.title).joined(separator: ", ")))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            if list.reservePercent > 0 {
                Text(String(format: "Общий запас списка +%@ %% — к позициям, где запас ещё не учтён в расчёте. Количество округлено до упаковок.".tr,
                            ShoppingText.number(list.reservePercent, digits: 0)))
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else if list.items.contains(where: { $0.reserveIncluded == true }) {
                Text("Запас уже учтён в расчёте. Количество округлено до упаковок.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Text("Действия со списком").font(.headline).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6)
            MaketActionGroup {
                if totals.items > totals.bought {
                    MaketActionRow(symbol: "paperplane.fill", title: "Заявка в магазин",
                                   detail: "отправим магазину список с количеством — пришлют счёт", palette: .blue,
                                   separator: true) { sheet = .storeRequest }
                }
                ShareLink(item: list.shareText(grouping: grouping, footer: Brand.shareFooter)) {
                    MaketActionRowLabel(symbol: "square.and.arrow.up", title: "Отправить список",
                                        detail: "текстом — мастеру, водителю или себе", palette: .green, separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                if !reminderActive && totals.items > totals.bought {
                    MaketActionRow(symbol: "bell.fill", title: "Напомнить купить",
                                   detail: "пришлём уведомление со списком к нужному дню", palette: .amber,
                                   separator: true) { sheet = .reminder }
                }
                if demo == nil {
                    MaketActionRow(symbol: "arrow.triangle.2.circlepath", title: "Обновить из сметы",
                                   detail: "добавим новое из расчётов объекта, купленное не тронем", palette: .teal,
                                   chevron: false, separator: true) { refreshFromProject() }
                }
                Menu {
                    Picker(selection: Binding(get: { list.reservePercent }, set: { list.reservePercent = $0 })) {
                        ForEach([0.0, 5, 10, 15], id: \.self) { value in
                            Text(verbatim: "+\(Int(value)) %").tag(value)
                        }
                    } label: {
                        Text("Общий запас списка")
                    }
                    .pickerStyle(.inline)
                } label: {
                    MaketActionRowLabel(symbol: "plus.forwardslash.minus", title: "Общий запас",
                                        detail: "на бой и подрезку — если в расчёте запас не учтён",
                                        value: "+" + ShoppingText.number(list.reservePercent, digits: 0) + " %", valueKind: .accent,
                                        palette: .violet, separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                if totals.bought > 0 {
                    MaketActionRow(symbol: "checkmark.circle.badge.xmark", title: "Убрать купленное",
                                   detail: "траты в бюджете останутся", palette: .slate,
                                   chevron: false, separator: true) { list.removeBought() }
                }
                MaketActionRow(symbol: "trash", title: "Очистить список", detail: "спросим ещё раз перед удалением",
                               destructive: true, chevron: false) { confirmClear = true }
            }
        }
        .padding(.top, 4)
    }

    // MARK: Пусто

    private var emptyState: some View {
        VStack(spacing: 18) {
            GradientIconTile("cart.fill", palette: .green, size: 76)
                .padding(.top, 24)
            Text("Список покупок пуст").font(.sectionTitle).foregroundStyle(Theme.ink)
            Text("Посчитайте материалы — они сами соберутся сюда: одинаковое сложено, округлено до мешков, коробок и рулонов, с запасом.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            PrimaryButton(title: "Добавить вручную", icon: "plus") { sheet = .add(code: nil) }
            VStack(alignment: .leading, spacing: 8) {
                Text("Или соберите из расчётов").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    .accessibilityAddTraits(.isHeader)
                MaketActionGroup {
                    // Списком приходят и с калькулятора, и из комнаты: PlaceRow ляжет поверх него, откуда бы ни открыли.
                    PlaceRow(.roomMaterials, "square.split.bottomrightquarter", "Из комнаты",
                             "«Материалы, цены и визуализация» → «В список покупок»")
                    PlaceRow(.estimate, "function", "Из сметы", "калькулятор или смета дома → «Список покупок»")
                    MaketActionRow(symbol: "barcode.viewfinder", title: "Сканировать штрихкод",
                                   detail: "в магазине — товар добавится или отметится сам", palette: .teal) { scanning = true }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Корзина

    @ViewBuilder private var cartBar: some View {
        let t = totals
        if t.inCart > 0 {
            HStack(spacing: 12) {
                Image(systemName: "cart.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("В корзине: \(t.inCart)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    if t.cart > 0 {
                        Text(verbatim: CalculationEngine.money(t.cart)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                Spacer()
                Button {
                    let ids = list.checkoutCart()
                    Haptics.success()
                    show(String(format: "Куплено позиций: %lld".tr, ids.count))
                } label: {
                    Label("Оплатил", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(Theme.accentGradient, in: MaketPlate())
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassCard(radius: 24)
            .padding(.horizontal, 16).padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder private func sheetView(_ sheet: ShoppingSheet) -> some View {
        switch sheet {
        case .add(let code):
            ShoppingAddSheet(code: code) { name, unit, count, price, stage in
                if let id = list.addCustom(name: name, unit: unit, count: count, price: price, stage: stage, barcode: code.flatMap(ShoppingBarcode.normalize)) {
                    if let code { list.link(code: code, to: id, memory: &memory); saveMemory() }
                    Haptics.success()
                }
            }
        case .edit(let id):
            if let item = list.item(id) {
                ShoppingItemEditor(item: item, reserve: list.reserve, origins: list.origins(of: item)) { edited in
                    list.update(edited)
                    if let price = edited.actualPrice ?? edited.plannedPrice, !edited.barcodes.isEmpty {
                        memory.updatePrice(price, codes: edited.barcodes)
                        saveMemory()
                    }
                } onDelete: {
                    remove(id)
                }
            }
        case .link(let code):
            ShoppingLinkSheet(code: code, items: list.items.filter { !$0.isBought }) { id in
                list.link(code: code, to: id, memory: &memory)
                saveMemory()
                Haptics.success()
                if let item = list.item(id) { show(String(format: "Запомнил код: «%@» — в корзине".tr, item.name.tr)) }
            } onNew: {
                pendingSheet = .add(code: code)
            }
        case .whereToBuy(let id):
            if let item = list.item(id) {
                ShoppingWhereToBuySheet(item: item) { edited in list.update(edited) }
            }
        case .storeRequest:
            StoreRequestSheet(list: list, demo: demo != nil) { storeName, ids in
                list.logRequest(store: storeName, itemIDs: ids)
                if demo == nil, !ids.isEmpty {
                    store.addDiary(String(format: "Заявка в «%@», позиций: %lld".tr, storeName.isEmpty ? "магазин".tr : storeName, ids.count))
                }
            }
        case .reminder:
            ShoppingReminderSheet(initial: list.reminder) { date in
                Task {
                    // Сначала лист закрывается, потом системный запрос разрешения или подсказка про Настройки.
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    await scheduleReminder(date)
                }
            }
        }
    }

    // MARK: Сканер

    private func handleScan(_ raw: String) {
        guard let result = list.applyScan(raw, memory: memory) else { return }
        switch result {
        case .matched(let id, let alreadyBought):
            guard let item = list.item(id) else { return }
            show(alreadyBought ? String(format: "«%@» уже куплено".tr, item.name.tr) : String(format: "«%@» — в корзине".tr, item.name.tr))
        case .known(let code, let entry):
            list.addKnown(entry, code: code)
            show(String(format: "«%@» — добавлено в корзину".tr, entry.name.tr))
        case .unknown(let code):
            // Откроется, когда сканер закроется (onDismiss), — без гонки двух презентаций.
            pendingSheet = .link(code: code)
        }
    }

    private func presentPending() {
        guard let next = pendingSheet else { return }
        pendingSheet = nil
        DispatchQueue.main.async { sheet = next }
    }

    // MARK: Подсказка

    private func show(_ text: String, action: (String, () -> Void)? = nil) {
        let next = ShoppingToast(text: text, actionTitle: action?.0, action: action?.1)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { toast = next }
        DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 2.6 : 4.5)) {
            if toast?.id == next.id { withAnimation(.easeOut(duration: 0.25)) { toast = nil } }
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                Text(verbatim: toast.text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let title = toast.actionTitle, let action = toast.action {
                    Button(title) { action(); self.toast = nil }.font(.subheadline.weight(.bold)).buttonStyle(.quiet)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .glassCard(radius: 20)
            .padding(.horizontal, 16).padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onTapGesture { self.toast = nil }
        }
    }

    static func palette(_ stage: ShoppingStage) -> IconPalette {
        switch stage {
        case .rough: return .amber
        case .finish: return .violet
        case .electrical: return .orange
        case .plumbing: return .blue
        case .tools: return .slate
        }
    }
}

// MARK: - Части экрана

private enum ShoppingSheet: Identifiable {
    case add(code: String?)
    case edit(UUID)
    case link(code: String)
    case reminder
    /// «Где купить»: поиск позиции на сайтах магазинов, магазины рядом, ссылка на товар.
    case whereToBuy(UUID)
    /// «Заявка в магазин»: нумерованный список с доставкой — продавцу или снабженцу.
    case storeRequest

    var id: String {
        switch self {
        case .add(let code): return "add-" + (code ?? "")
        case .edit(let id): return "edit-" + id.uuidString
        case .link(let code): return "link-" + code
        case .reminder: return "reminder"
        case .whereToBuy(let id): return "where-" + id.uuidString
        case .storeRequest: return "storeRequest"
        }
    }
}

// MARK: - Голос в списке покупок: добавить, убрать, отметить купленным, убрать купленное

extension ShoppingListView {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("shop.add", "Добавить позицию в список покупок («добавь пять мешков клея»)",
                      args: ["name": "string — что купить", "quantity": "number? — сколько, по умолчанию 1",
                             "unit": "string? — единица: шт, уп, м², м, кг, л, м³, компл, пара; по умолчанию шт"]),
        AssistantTool("shop.remove", "Убрать позицию из списка", args: ["name": "string — какую позицию"]),
        AssistantTool("shop.check", "Отметить позицию купленной или снять отметку",
                      args: ["name": "string — какую позицию", "done": "bool? — true купил (по умолчанию), false ещё не купил"]),
        AssistantTool("shop.clearDone", "Убрать из списка всё купленное (траты в бюджете остаются)"),
    ]

    /// Что видит помощник: итоги и позиции списка — что купить, что уже куплено.
    @MainActor var assistantDetails: String {
        let t = totals
        var lines = ["Список покупок «\(list.title.isEmpty ? "Закупка".tr : list.title)»: куплено \(t.bought) из \(t.items)."]
        if t.remaining > 0 { lines.append("Осталось купить примерно на \(CalculationEngine.money(t.remaining)).") }
        if t.spent > 0 { lines.append("Потрачено \(CalculationEngine.money(t.spent)).") }
        let open = list.items.filter { !$0.isBought }
        let bought = list.items.filter(\.isBought)
        if !open.isEmpty {
            lines.append("Нужно купить: " + open.prefix(60).map { item in
                item.name.tr + " — " + item.buyText(reserve: list.reserve) + (item.status == .inCart ? " (в корзине)" : "")
            }.joined(separator: "; ") + ".")
        }
        if !bought.isEmpty { lines.append("Куплено: " + bought.prefix(40).map { $0.name.tr }.joined(separator: ", ") + ".") }
        if list.items.isEmpty { lines.append("Список пуст.") }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    /// Позиция по названию (сначала среди некупленных — их чаще называют).
    @MainActor private func voiceItem(_ name: String, preferOpen: Bool = true) -> ShoppingItem? {
        let ordered = preferOpen ? list.items.filter { !$0.isBought } + list.items.filter(\.isBought) : list.items
        let index = AssistantScreenText.match(name, in: ordered.map { $0.name.tr }) ?? AssistantScreenText.match(name, in: ordered.map(\.name))
        return index.flatMap { ordered.indices.contains($0) ? ordered[$0] : nil }
    }

    /// Снимок списка для «Вернуть» после действия Ники: список живёт в этом экране, а не в AppStore.
    @MainActor func voiceSnapshot() -> Data? {
        guard demo == nil, loaded else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(list)
    }

    /// Вернуть список как был — только тот же (другой объект — не трогаем).
    @MainActor func voiceRestore(_ data: Data) -> Bool {
        guard demo == nil, loaded, let value = try? JSONDecoder().decode(ShoppingList.self, from: data),
              value.projectKey == list.projectKey else { return false }
        list = value
        return true
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        switch action.name {
        case "shop.add":
            let name = (action.string("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return AssistantScreenText.failed("Что добавить в список?".tr) }
            let count = action.number("quantity").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
            let unit = action.string("unit") ?? "шт"
            guard let id = list.addCustom(name: name, unit: unit, count: count), let item = list.item(id) else {
                return AssistantScreenText.failed("Не получилось добавить позицию".tr)
            }
            Haptics.success()
            return AssistantScreenText.done(String(format: "В списке: %@".tr, item.name.tr), detail: item.buyText(reserve: list.reserve))
        case "shop.remove":
            let name = action.string("name") ?? ""
            guard let item = voiceItem(name, preferOpen: false) else { return notFound(name) }
            remove(item.id)
            return AssistantScreenText.done(String(format: "Убрано из списка: %@".tr, item.name.tr), detail: "Вернуть — «Отменить» внизу экрана".tr)
        case "shop.check":
            let name = action.string("name") ?? ""
            let done = action.bool("done") ?? true
            guard let item = voiceItem(name, preferOpen: done) else { return notFound(name) }
            list.setStatus(done ? .bought : .needed, of: item.id)
            if done { Haptics.success() } else { Haptics.tap() }
            let priced = list.item(item.id)?.effectivePrice != nil
            return AssistantScreenText.done(String(format: (done ? "Куплено: %@" : "Снова нужно: %@").tr, item.name.tr),
                                            detail: done && !priced ? "Укажите цену — запишем в траты".tr : nil)
        case "shop.clearDone":
            let count = list.items.filter(\.isBought).count
            guard count > 0 else { return AssistantScreenText.done("Купленного в списке нет".tr) }
            list.removeBought()
            return AssistantScreenText.done(String(format: "Убрано купленное: %lld".tr, count), detail: "Траты в бюджете остались".tr)
        default:
            return nil
        }
    }

    private func notFound(_ name: String) -> AssistantOutcome {
        let open = list.items.filter { !$0.isBought }.prefix(12).map { $0.name.tr.lowercased() }
        return AssistantScreenText.failed(String(format: "В списке нет: %@".tr, name),
                                          detail: open.isEmpty ? nil : String(format: "Есть: %@".tr, open.joined(separator: ", ")))
    }
}

private struct ShoppingToast {
    let id = UUID()
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
}

private struct ShoppingHeroPill: View {
    let icon: String
    let text: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color.white.opacity(0.16), in: MaketPlate())
    }
}

private struct ShoppingItemRow: View {
    let item: ShoppingItem
    let reserve: Double
    let origins: [String]
    /// Последняя заявка в магазин с этой позицией: «запрошено: Бауцентр, 7 дек.».
    var request: StoreRequest? = nil
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                ZStack {
                    Circle().strokeBorder(item.isBought ? Theme.success : (item.status == .inCart ? Theme.sky : Theme.faint), lineWidth: 2)
                    if item.isBought {
                        Circle().fill(Theme.success)
                        Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.onStatus)
                    } else if item.status == .inCart {
                        Image(systemName: "cart.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sky)
                    }
                }
                .frame(width: 28, height: 28)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isBought ? "Отметить как не купленное" : "Отметить купленным")
            Button(action: open) {
                HStack(spacing: 12) {
                    GradientIconTile(item.symbol, palette: ShoppingListView.palette(item.stage), size: 44)
                        .opacity(item.isBought ? 0.45 : 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.name.tr)
                            .font(.cardTitleSmall).foregroundStyle(item.isBought ? Theme.muted : Theme.ink)
                            .strikethrough(item.isBought, color: Theme.muted)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text(verbatim: item.buyText(reserve: reserve))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(item.isBought ? Theme.muted : Theme.accent)
                        if let detail { Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 4) {
                        if let price {
                            Text(verbatim: CalculationEngine.money(price)).font(.subheadline.weight(.bold)).monospacedDigit()
                                .foregroundStyle(item.isBought ? Theme.muted : Theme.ink)
                        } else if !item.isBought {
                            Text("цена?").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        if let rest = item.topUpCount(reserve: reserve) {
                            StatusTag(String(format: "докупить %@".tr, item.countText(rest)), kind: .warning)
                        } else if item.status == .inCart {
                            StatusTag("в корзине", kind: .info)
                        } else if !item.barcodes.isEmpty && !item.isBought {
                            Image(systemName: "barcode").font(.caption).foregroundStyle(Theme.faint)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 8)
    }

    private var price: Double? {
        if item.isBought { return item.spent > 0 ? item.spent : nil }
        return item.plannedTotal(reserve: reserve)
    }

    private var detail: String? {
        var parts: [String] = []
        if let need = item.needText(reserve: reserve) { parts.append(need) }
        if let request, !item.isBought {
            parts.append(String(format: "Запрошено: %@, %@".tr, request.store, request.date.formatted(.dateTime.day().month(.abbreviated))))
        }
        if let shop = item.storeName?.trimmingCharacters(in: .whitespacesAndNewlines), !shop.isEmpty { parts.append(shop) }
        if !origins.isEmpty { parts.append(origins.joined(separator: ", ")) }
        if !item.note.isEmpty { parts.append(item.note) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Правка позиции

private struct ShoppingItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var item: ShoppingItem
    let reserve: Double
    let origins: [String]
    let onSave: (ShoppingItem) -> Void
    let onDelete: () -> Void
    @State private var count: String
    @State private var planned: String
    @State private var actual: String

    init(item: ShoppingItem, reserve: Double, origins: [String], onSave: @escaping (ShoppingItem) -> Void, onDelete: @escaping () -> Void) {
        _item = State(initialValue: item)
        self.reserve = reserve
        self.origins = origins
        self.onSave = onSave
        self.onDelete = onDelete
        _count = State(initialValue: item.manualCount.map { ShoppingText.number($0) } ?? "")
        _planned = State(initialValue: item.plannedPrice.map { ShoppingText.number($0) } ?? "")
        _actual = State(initialValue: item.actualPrice.map { ShoppingText.number($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Название", text: $item.name)
                    Picker("Этап", selection: $item.stage) {
                        ForEach(ShoppingStage.allCases) { Text($0.title.tr).tag($0) }
                    }
                    Picker("Статус", selection: Binding(get: { item.status }, set: { setStatus($0) })) {
                        ForEach(ShoppingStatus.allCases) { Text($0.title.tr).tag($0) }
                    }
                } footer: {
                    if !origins.isEmpty { Text(String(format: "Из сметы: %@".tr, origins.joined(separator: ", "))) }
                }
                Section {
                    HStack {
                        Text("Купить")
                        Spacer()
                        TextField(ShoppingText.number(autoCount), text: $count)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                        Text(verbatim: unitWord).foregroundStyle(Theme.muted)
                    }
                    if let need = item.needText(reserve: reserve) { LabeledContent("По расчёту", value: need) }
                    if let norm = item.norm, !norm.isEmpty { LabeledContent("Норма", value: norm) }
                } header: {
                    Text("Количество")
                } footer: {
                    Text(String(format: "Пусто — по расчёту: %@ (с запасом).".tr, item.countText(autoCount)))
                }
                Section {
                    priceField("План", text: $planned)
                    priceField("Факт", text: $actual)
                    if let total = previewTotal { LabeledContent("Итого", value: CalculationEngine.money(total)) }
                } header: {
                    Text(String(format: "Цена %@".tr, item.perUnitText))
                }
                whereToBuySection
                Section("Заметка") {
                    TextField("Цвет, размер, пожелания…", text: $item.note, axis: .vertical)
                }
                if !item.barcodes.isEmpty {
                    Section {
                        ForEach(item.barcodes, id: \.self) { code in
                            LabeledContent(ShoppingBarcode.kind(code).tr, value: code)
                        }
                        .onDelete { item.barcodes.remove(atOffsets: $0) }
                    } header: {
                        Text("Штрихкоды")
                    } footer: {
                        Text("Скан этого кода сам положит позицию в корзину.")
                    }
                }
                Section {
                    Button("Удалить позицию", role: .destructive) { onDelete(); dismiss() }
                }
            }
            .navigationTitle("Позиция")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { save() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.large])
    }

    /// «Где купить»: магазин, артикул и ссылка на товар (ссылка открывается в магазине или его приложении).
    private var whereToBuySection: some View {
        Section {
            TextField("Магазин", text: Binding(get: { item.storeName ?? "" }, set: { item.storeName = Self.clean($0) }))
            TextField("Артикул", text: Binding(get: { item.article ?? "" }, set: { item.article = Self.clean($0) }))
            TextField("Ссылка на товар", text: Binding(get: { item.productURL ?? "" }, set: { item.productURL = Self.clean($0) }))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            if let url = ShoppingWhereToBuySheet.webURL(item.productURL) {
                Link(destination: url) { Label("Открыть товар", systemImage: "arrow.up.right.square") }
            }
            // Поиск по сетям и маркетплейсам — и из карточки позиции, не только из меню строки (долгое нажатие).
            NavigationLink {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        StoreSearchLinksList(query: item.searchQuery, chosen: item.storeName) { link in
                            item.storeName = item.storeName == link.title ? nil : link.title
                        }
                        InfoNote(text: "Поиск откроется на сайте магазина — цены и наличие смотрите там")
                    }
                    .padding(20)
                }
                .screenBackground(mesh: false)
                .navigationTitle("Где купить")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("Найти в магазине", systemImage: "magnifyingglass")
            }
        } header: {
            Text("Где купить")
        }
    }

    private static func clean(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : text
    }

    private var autoCount: Double {
        var copy = item
        copy.manualCount = nil
        return copy.buyCount(reserve: reserve)
    }

    private var unitWord: String {
        if let package = item.package { return package.kind.title.tr }
        if item.fixedPacks != nil { return "уп".tr }
        return item.unit.tr
    }

    private var previewTotal: Double? {
        let price = CalculationEngine.parse(actual) ?? CalculationEngine.parse(planned)
        let n = CalculationEngine.parse(count) ?? autoCount
        guard let price, price > 0 else { return nil }
        return price * (item.isBought && item.boughtCount > 0 ? item.boughtCount : n)
    }

    private func priceField(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 140)
            Text(verbatim: "₽").foregroundStyle(Theme.muted)
        }
    }

    private func setStatus(_ status: ShoppingStatus) {
        if status == .bought && item.status != .bought {
            item.boughtCount = manualOrAuto
            item.boughtAt = Date()
        } else if status != .bought && item.status == .bought {
            item.boughtCount = 0
            item.boughtAt = nil
        }
        item.status = status
    }

    private var manualOrAuto: Double { CalculationEngine.parse(count).flatMap { $0 > 0 ? $0 : nil } ?? autoCount }

    private func save() {
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.name.isEmpty else { dismiss(); return }
        item.storeName = item.storeName.flatMap { Self.clean($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        item.article = item.article.flatMap { Self.clean($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        item.productURL = item.productURL.flatMap { Self.clean($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        item.manualCount = CalculationEngine.parse(count).flatMap { $0 >= 0 && $0 < 1e9 ? $0 : nil }
        item.plannedPrice = CalculationEngine.parse(planned).flatMap { $0 > 0 ? $0 : nil }
        item.actualPrice = CalculationEngine.parse(actual).flatMap { $0 > 0 ? $0 : nil }
        if item.isBought { item.boughtCount = manualOrAuto }
        onSave(item)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Новая позиция

private struct ShoppingAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    let code: String?
    let onAdd: (String, String, Double, Double?, ShoppingStage?) -> Void
    @State private var name = ""
    @State private var unit = "шт"
    @State private var count = "1"
    @State private var price = ""
    @State private var stage: ShoppingStage?
    @FocusState private var focused: Bool

    private static let units = ["шт", "уп", "м²", "м", "кг", "л", "м³", "компл", "пара"]

    var body: some View {
        NavigationStack {
            MaketForm {
                if let code {
                    Section {
                        Label {
                            Text(verbatim: "\(ShoppingBarcode.kind(code).tr) · \(code)")
                        } icon: {
                            Image(systemName: "barcode").foregroundStyle(Theme.accent)
                        }
                    } footer: {
                        Text("Запомним код — в следующий раз товар отметится сам.")
                    }
                }
                Section {
                    TextField("Например: Грунтовка 10 л", text: $name).focused($focused)
                    HStack {
                        TextField("1", text: $count).keyboardType(.decimalPad).frame(maxWidth: 90)
                        Picker("Единица", selection: $unit) {
                            ForEach(Self.units, id: \.self) { Text($0.tr).tag($0) }
                        }
                    }
                    HStack {
                        Text("Цена за единицу")
                        Spacer()
                        TextField("0", text: $price).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                        Text(verbatim: "₽").foregroundStyle(Theme.muted)
                    }
                    Picker("Этап", selection: $stage) {
                        Text("Определить сам").tag(ShoppingStage?.none)
                        ForEach(ShoppingStage.allCases) { Text($0.title.tr).tag(ShoppingStage?.some($0)) }
                    }
                }
            }
            .navigationTitle("Новая позиция")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        let n = CalculationEngine.parse(count).flatMap { $0 > 0 ? $0 : nil } ?? 1
                        onAdd(name, unit, n, CalculationEngine.parse(price), stage)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Новый штрихкод: что это?

private struct ShoppingLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    let code: String
    let items: [ShoppingItem]
    let onPick: (UUID) -> Void
    let onNew: () -> Void
    @State private var query = ""

    private var filtered: [ShoppingItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.lowercased().contains(q) || $0.name.tr.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            MaketList {
                Section {
                    Button { dismiss(); onNew() } label: {
                        Label("Новая позиция с этим кодом", systemImage: "plus.circle.fill").foregroundStyle(Theme.accent)
                    }
                } footer: {
                    Text(String(format: "Код %@ ещё не знаком. Выберите товар из списка — запомню, и следующий скан отметит его сам.".tr, code))
                }
                if !filtered.isEmpty {
                    Section("Из списка") {
                        ForEach(filtered) { item in
                            Button { onPick(item.id); dismiss() } label: {
                                HStack(spacing: 12) {
                                    GradientIconTile(item.symbol, palette: ShoppingListView.palette(item.stage), size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: item.name.tr).foregroundStyle(Theme.ink)
                                        Text(verbatim: item.buyText()).font(.footnote).foregroundStyle(Theme.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: Text("Найти в списке"))
            .navigationTitle("Что это за товар?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Напоминание

private struct ShoppingReminderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (Date) -> Void
    @State private var date: Date

    init(initial: Date?, onSave: @escaping (Date) -> Void) {
        self.onSave = onSave
        _date = State(initialValue: initial.flatMap { $0 > Date() ? $0 : nil } ?? Self.preset(daysAhead: 1, hour: 9))
    }

    /// Ближайший день через `daysAhead` дней в `hour`:00 (если сегодня уже поздно — завтра).
    static func preset(daysAhead: Int, hour: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: daysAhead, to: Date()) ?? Date()
        var result = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        if result <= Date() { result = calendar.date(byAdding: .day, value: 1, to: result) ?? result }
        return result
    }

    static func saturday() -> Date {
        let calendar = Calendar.current
        let next = calendar.nextDate(after: Date(), matching: DateComponents(hour: 10, minute: 0, weekday: 7), matchingPolicy: .nextTime)
        return next ?? preset(daysAhead: 2, hour: 10)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    quick("Сегодня вечером", Self.preset(daysAhead: 0, hour: 18))
                    quick("Завтра утром", Self.preset(daysAhead: 1, hour: 9))
                    quick("В субботу", Self.saturday())
                }
                DatePicker("Когда", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                    .tint(Theme.accent)
                    .padding(12)
                    .softCard(radius: 22)
                Spacer(minLength: 0)
                PrimaryButton(title: "Напомнить", icon: "bell.fill") { onSave(date); dismiss() }
            }
            .padding(20)
            .background(Theme.background)
            .navigationTitle("Напомнить купить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private func quick(_ title: String, _ value: Date) -> some View {
        GlassChip(title, selected: abs(date.timeIntervalSince(value)) < 60) { date = value }
    }
}

// MARK: - «Где купить»: поиск позиции на сайтах магазинов

/// Шаблоны поиска магазинов: встроенные (`StoreSearchLink.builtIn`), поверх — ответ сервера `/v1/market/stores` (владелец
/// чинит сломанную ссылку или добавляет региональную сеть без обновления приложения). Только ссылки поиска — без цен.
@MainActor final class StoreSearchCatalog: ObservableObject {
    static let shared = StoreSearchCatalog()
    private static let cacheKey = "storeSearch.server.v1"

    @Published private(set) var links: [StoreSearchLink]
    private var loadedCity: String?

    private init() {
        links = StoreSearchLink.merged(server: UserDefaults.standard.data(forKey: Self.cacheKey))
    }

    /// Один запрос за запуск на город; нет связи — остаётся сохранённый ответ или встроенный список.
    func refresh(city: String) async {
        let place = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loadedCity != place, let base = AIServerConfig.marketURL else { return }
        loadedCity = place
        var request = AIServerConfig.request(base, "v1/market/stores", timeout: 15)
        if !place.isEmpty, let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = [URLQueryItem(name: "city", value: place)]
            request.url = parts.url
        }
        guard let answer = try? await URLSession.shared.data(for: request),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200 else {
            loadedCity = nil
            return
        }
        UserDefaults.standard.set(answer.0, forKey: Self.cacheKey)
        links = StoreSearchLink.merged(server: answer.0)
    }
}

/// Кнопки поиска по магазинам для запроса: нажатие открывает поиск на сайте (Ozon и Wildberries — в своих приложениях).
/// `chosen` — магазин позиции («Купил здесь»), `onChoose` — отметить магазин; nil — без отметки (голосовой поиск).
struct StoreSearchLinksList: View {
    @ObservedObject private var catalog = StoreSearchCatalog.shared
    @Environment(\.openURL) private var openURL
    let query: String
    var chosen: String? = nil
    var onChoose: ((StoreSearchLink) -> Void)? = nil

    init(query: String, chosen: String? = nil, onChoose: ((StoreSearchLink) -> Void)? = nil) {
        self.query = query
        self.chosen = chosen
        self.onChoose = onChoose
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(catalog.links.enumerated()), id: \.element.id) { index, link in
                if index > 0 { Divider().padding(.leading, 16) }
                row(link)
            }
        }
        .padding(.vertical, 4)
        .softCard(radius: 20)
    }

    private func row(_ link: StoreSearchLink) -> some View {
        let isChosen = chosen.map { $0 == link.title } ?? false
        return HStack(spacing: 10) {
            Button {
                guard let url = link.url(for: query) else { return }
                Haptics.tap()
                openURL(url)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(link.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: link.domain).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: "Найти в магазине: %@".tr, link.title.tr)))
            if let onChoose {
                Button {
                    Haptics.selection()
                    onChoose(link)
                } label: {
                    Label("Купил здесь", systemImage: isChosen ? "checkmark.circle.fill" : "checkmark.circle")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(isChosen ? Theme.success : Theme.faint)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Купил здесь: %@".tr, link.title.tr)))
            }
        }
        .padding(.leading, 16).padding(.trailing, onChoose == nil ? 16 : 4).frame(minHeight: 52)
    }
}

/// «Где купить» для позиции вне списка покупок (материал сметы, строка расчёта): поиск того же на сайтах сетей и
/// маркетплейсов и магазины рядом на карте. Только ссылки поиска — цены и наличие человек смотрит на сайте магазина.
struct WhereToBuyButton: View {
    let query: String
    var mapQuery: String = "строительный магазин"
    @State private var open = false

    init(query: String, mapQuery: String = "строительный магазин") {
        self.query = query
        self.mapQuery = mapQuery
    }

    var body: some View {
        Button { open = true } label: {
            Label("Где купить", systemImage: "magnifyingglass").font(.footnote.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .tint(Theme.accent)
        .accessibilityLabel(Text(String(format: "Найти в магазине: «%@»".tr, query)))
        .sheet(isPresented: $open) { WhereToBuyQuerySheet(query: query, mapQuery: mapQuery) }
    }
}

private struct WhereToBuyQuerySheet: View {
    @Environment(\.dismiss) private var dismiss
    let query: String
    let mapQuery: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(String(format: "Найти в магазине: «%@»".tr, query))
                        .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    StoreSearchLinksList(query: query)
                    NearbyStoresButton(query: mapQuery, title: "Магазины рядом")
                    InfoNote(text: "Поиск откроется на сайте магазина — цены и наличие смотрите там")
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle("Где купить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// «Где купить» одной позиции: поиск на сайтах сетей и маркетплейсов, магазины рядом на карте, ссылка на товар.
private struct ShoppingWhereToBuySheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: ShoppingItem
    let onUpdate: (ShoppingItem) -> Void
    @State private var pasteFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    StoreSearchLinksList(query: item.searchQuery, chosen: item.storeName) { link in
                        var edited = item
                        edited.storeName = edited.storeName == link.title ? nil : link.title
                        onUpdate(edited)
                    }
                    NearbyStoresButton(query: Self.mapQuery(for: item), title: "Магазины рядом")
                    productLink
                    InfoNote(text: "Поиск откроется на сайте магазина — цены и наличие смотрите там")
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle("Где купить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.symbol, palette: ShoppingListView.palette(item.stage), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(2)
                Text(String(format: "Найти в магазине: «%@»".tr, item.searchQuery)).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var productLink: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = Self.webURL(item.productURL) {
                Link(destination: url) {
                    Label(url.host ?? url.absoluteString, systemImage: "link").font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                .accessibilityLabel(Text("Ссылка на товар"))
            }
            Button(action: paste) {
                Label("Вставить ссылку на товар", systemImage: "doc.on.clipboard").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.quiet)
            if pasteFailed {
                Text("В буфере обмена нет ссылки — скопируйте адрес товара на сайте магазина.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }

    /// Ссылка из буфера обмена (скопированная на сайте или в приложении магазина) → в позицию.
    private func paste() {
        let board = UIPasteboard.general
        let raw = board.url?.absoluteString ?? board.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.webURL(raw) else { pasteFailed = true; Haptics.warning(); return }
        pasteFailed = false
        var edited = item
        edited.productURL = url.absoluteString
        // «yandex.ru» (поиск DOM Ленты через Яндекс) — не магазин по ссылке; иначе market.yandex.ru находил бы его
        // раньше «Яндекс Маркета» (суффикс «.yandex.ru») и магазин не подставлялся.
        if edited.storeName == nil, let host = url.host?.lowercased(),
           let link = StoreSearchCatalog.shared.links.first(where: { $0.domain != "yandex.ru" && (host == $0.domain || host.hasSuffix("." + $0.domain)) }) {
            edited.storeName = link.title
        }
        onUpdate(edited)
        Haptics.success()
    }

    /// Только http(s): ссылка открывается в браузере или приложении магазина.
    static func webURL(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    /// Что искать на карте для позиции: отдел магазина, окна и двери — свои салоны.
    static func mapQuery(for item: ShoppingItem) -> String {
        let name = ShoppingClassifier.normalized(item.name)
        if name.contains("подоконн") || name.contains("окно") || name.contains("окна") || name.contains("стеклопакет") { return "пластиковые окна" }
        if name.contains("двер") { return "двери магазин" }
        switch item.section {
        case .tiles: return "керамическая плитка"
        case .plumbing: return "сантехника магазин"
        case .electrical: return "электротовары"
        case .paints: return "лакокрасочные материалы"
        case .flooring: return "напольные покрытия"
        case .roofing: return "кровельные материалы"
        case .tools, .fasteners, .building, .dryMixes, .other: return "строительный магазин"
        }
    }
}

// MARK: - «Заявка в магазин»

/// Список покупок продавцу или снабженцу: «Прошу выставить счёт и посчитать доставку», нумерованные позиции в упаковках,
/// доставка (адрес, дата, этаж и лифт), счёт на компанию, контакт; таблица CSV для Excel. Цен в заявке нет — их называет магазин.
private struct StoreRequestSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    let list: ShoppingList
    let demo: Bool
    /// Заявка ушла: кому (название магазина) и какие позиции.
    let onSent: (String, [UUID]) -> Void

    @State private var scopeKey = "open"
    @State private var deliver = true
    @State private var address = ""
    @State private var hasDate = false
    @State private var date = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var floorText = ""
    @State private var lift = true
    @State private var contact = ""
    @State private var analogs = true
    @State private var invoice = false
    @State private var company = ""
    @State private var inn = ""
    @State private var attachCSV = true
    @State private var recipient: StoreRecipient?
    @State private var storeName = ""
    @State private var shareItems: [Any] = []
    @State private var sharing = false
    @State private var note: String?
    @State private var prepared = false
    /// Уже записанная заявка (магазин и позиции): повторное нажатие другого способа отправки не дублирует запись.
    @State private var lastSent = ""

    private var isApartment: Bool { store.objectKind == .apartment }

    private var options: StoreRequestOptions {
        StoreRequestOptions(scope: scope, deliveryAddress: deliver ? address : "", desiredDate: hasDate ? date : nil,
                            floor: deliver && isApartment ? Int(floorText.trimmingCharacters(in: .whitespaces)) : nil, lift: lift,
                            contact: contact, analogsOK: analogs, invoiceCompany: invoice ? company : "", invoiceINN: invoice ? inn : "")
    }

    private var scope: StoreRequestOptions.Scope {
        if scopeKey.hasPrefix("stage."), let stage = ShoppingStage(rawValue: String(scopeKey.dropFirst(6))) { return .stage(stage) }
        if scopeKey.hasPrefix("section."), let section = ShoppingStoreSection(rawValue: String(scopeKey.dropFirst(8))) { return .section(section) }
        return .open
    }

    private var items: [ShoppingItem] { list.requestItems(options) }
    private var text: String { list.requestText(options: options) }

    /// Магазины и поставщики: «Мои мастера и магазины» и команда объекта.
    private var recipients: [StoreRecipient] {
        var out: [StoreRecipient] = []
        var seen = Set<String>()
        for c in book.contacts where c.role == .store || c.role == .supplier {
            let key = c.phoneKey ?? c.id.uuidString
            guard seen.insert(key).inserted else { continue }
            out.append(StoreRecipient(id: c.id.uuidString, name: c.name, phone: c.phone, telegram: c.telegram))
        }
        for m in store.projectTeam where m.role == ContactRole.store.rawValue || m.role == ContactRole.supplier.rawValue {
            let key = m.phone.flatMap(PhoneRU.normalize) ?? m.id.uuidString
            guard seen.insert(key).inserted else { continue }
            out.append(StoreRecipient(id: m.id.uuidString, name: m.name, phone: m.phone, telegram: m.telegram))
        }
        return out
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                whatSection
                deliverySection
                invoiceSection
                recipientSection
                previewSection
                sendSection
            }
            .navigationTitle("Заявка в магазин")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .sheet(isPresented: $sharing) { ActivityShareSheet(items: shareItems) }
            .onAppear(perform: prepare)
        }
        .presentationDetents([.large])
    }

    // MARK: Части формы

    private var whatSection: some View {
        Section {
            Picker("Что заказать", selection: $scopeKey) {
                Text("Только то, что нужно купить").tag("open")
                ForEach(ShoppingStage.allCases) { stage in
                    if list.requestItems(StoreRequestOptions(scope: .stage(stage))).count > 0 {
                        Text(stage.title.tr).tag("stage." + stage.rawValue)
                    }
                }
                ForEach(ShoppingStoreSection.allCases) { section in
                    if list.requestItems(StoreRequestOptions(scope: .section(section))).count > 0 {
                        Text(section.title.tr).tag("section." + section.rawValue)
                    }
                }
            }
            Toggle("Можно аналоги", isOn: $analogs)
        } footer: {
            Text(String(format: "Позиций в заявке: %lld. Цены не пишем — их называет магазин.".tr, items.count))
        }
    }

    private var deliverySection: some View {
        Section {
            Toggle("Нужна доставка", isOn: $deliver)
            if deliver {
                TextField("Адрес доставки", text: $address, axis: .vertical)
                if isApartment {
                    HStack {
                        Text("Этаж")
                        Spacer()
                        TextField("—", text: $floorText).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 80)
                    }
                    Toggle("Есть грузовой лифт", isOn: $lift)
                }
            }
            Toggle("Желательная дата", isOn: $hasDate)
            if hasDate {
                DatePicker("Дата", selection: $date, in: Date()..., displayedComponents: .date).tint(Theme.accent)
            }
            TextField("Контакт: имя и телефон", text: $contact)
        } header: {
            Text("Доставка и контакт")
        }
    }

    private var invoiceSection: some View {
        Section {
            Toggle("Счёт на компанию", isOn: $invoice)
            if invoice {
                TextField("ИП или ООО", text: $company)
                TextField("ИНН", text: $inn).keyboardType(.numberPad)
            }
        } footer: {
            Text("Реквизиты берутся из профиля коммерческого предложения.")
        }
    }

    private var recipientSection: some View {
        Section {
            if recipients.isEmpty {
                Text("В «Моих мастерах и магазинах» пока нет магазинов — найдите на карте или впишите название.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else {
                ForEach(recipients) { r in
                    Button {
                        recipient = recipient?.id == r.id ? nil : r
                        if recipient != nil { storeName = r.name }
                        Haptics.selection()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: r.name).foregroundStyle(Theme.ink)
                                if let phone = r.phone, let e164 = PhoneRU.normalize(phone) {
                                    Text(verbatim: PhoneRU.display(e164)).font(.footnote).foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer()
                            if recipient?.id == r.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }
                }
            }
            TextField("Магазин", text: $storeName)
            // Магазин на карте: «Отправить список» уйдёт ему SMS с текстом заявки.
            NearbyStoresButton(query: "строительный магазин", title: "Магазины рядом", shareText: items.isEmpty ? nil : text)
        } header: {
            Text("Кому отправить заявку")
        }
    }

    private var previewSection: some View {
        Section {
            Text(verbatim: text).font(.footnote).foregroundStyle(Theme.ink).textSelection(.enabled)
            Toggle("Приложить таблицу (CSV)", isOn: $attachCSV)
        } header: {
            Text("Текст заявки")
        } footer: {
            Text("Таблица откроется в Excel и Numbers. В SMS и Telegram уходит только текст.")
        }
    }

    @ViewBuilder private var sendSection: some View {
        Section {
            if let phone = recipient?.phone, let sms = PhoneRU.smsURL(phone, body: text) {
                Button { launch(sms) } label: { Label("SMS", systemImage: "message.fill") }
            }
            if let handle = recipient?.telegram, let tg = PhoneRU.telegramURL(handle) {
                Button {
                    UIPasteboard.general.string = text
                    note = "Текст скопирован — вставьте его в чат.".tr
                    launch(tg)
                } label: { Label("Telegram", systemImage: "paperplane.fill") }
            }
            Button(action: share) {
                Label((attachCSV ? "Отправить с таблицей" : "Отправить").tr, systemImage: "square.and.arrow.up")
            }
            if let phone = recipient?.phone, let wa = PhoneRU.whatsAppURL(phone, text: text) {
                Button { launch(wa) } label: { Label("WhatsApp", systemImage: "bubble.left.and.bubble.right") }
            }
            Button {
                UIPasteboard.general.string = text
                note = "Текст скопирован".tr
                markSent()
            } label: { Label("Скопировать текст", systemImage: "doc.on.doc") }
            if let note { Text(verbatim: note).font(.footnote).foregroundStyle(Theme.success) }
        } footer: {
            Text("WhatsApp в России работает с перебоями — надёжнее SMS, Telegram или «Отправить».")
        }
        .disabled(items.isEmpty)
    }

    // MARK: Действия

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        address = store.passport.address
        if let floor = store.passport.floor { floorText = String(floor) }
        let profile = ProposalProfileStore.shared.profile
        let name = profile.signerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = profile.phone.trimmingCharacters(in: .whitespacesAndNewlines)
        contact = [name, phone].filter { !$0.isEmpty }.joined(separator: ", ")
        company = profile.company.trimmingCharacters(in: .whitespacesAndNewlines)
        inn = profile.inn.trimmingCharacters(in: .whitespacesAndNewlines)
        invoice = !company.isEmpty
    }

    private func launch(_ url: URL) {
        markSent()
        UIApplication.shared.open(url)
    }

    /// Системный лист «Поделиться»: текст и, если нужно, таблица CSV (Почта, Telegram, Сообщения, WhatsApp, Файлы).
    private func share() {
        var payload: [Any] = [text]
        if attachCSV, let file = csvFile() { payload.append(file) }
        shareItems = payload
        markSent()
        sharing = true
    }

    private func csvFile() -> URL? {
        let title = list.title.isEmpty ? store.projectDisplayName : list.title
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(format: "Заявка — %@".tr, safe) + ".csv")
        do {
            try list.requestCSV(options: options).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func markSent() {
        Haptics.success()
        let name = storeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = items.map(\.id)
        let signature = name + "|" + ids.map(\.uuidString).joined(separator: ",")
        guard !ids.isEmpty, signature != lastSent else { return }
        lastSent = signature
        onSent(name, ids)
    }
}

/// Получатель заявки: магазин или поставщик из книги контактов или из команды объекта.
private struct StoreRecipient: Identifiable, Equatable {
    let id: String
    let name: String
    let phone: String?
    let telegram: String?
}
