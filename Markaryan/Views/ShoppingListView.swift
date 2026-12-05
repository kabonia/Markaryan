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
            guard let data = UserDefaults.standard.data(forKey: "roomWorks.\(plan.id.uuidString)"),
                  let works = try? JSONDecoder().decode(RoomWorks.self, from: data) else { continue }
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

    /// Пример (снимки экрана, витрина): не сохраняется и не трогает бюджет.
    private let demo: ShoppingList?
    private let incoming: ShoppingImportPayload?

    @State private var list = ShoppingList(projectKey: "", title: "")
    @State private var memory = ShoppingBarcodeMemory()
    @State private var loaded = false
    @State private var grouping: ShoppingGrouping = .stage
    @State private var stageFilter: ShoppingStage?
    @State private var hideBought = false
    @State private var sheet: ShoppingSheet?
    @State private var scanning = false
    @State private var toast: ShoppingToast?
    @State private var notificationsDenied = false
    @State private var confirmClear = false
    /// Лист, который откроется, когда закроется сканер или текущий лист (два листа сразу SwiftUI не показывает).
    @State private var pendingSheet: ShoppingSheet?

    private let io = ShoppingListStore()

    init(demo: ShoppingList? = nil, importing: ShoppingImportPayload? = nil) {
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
                    spendBanner
                    reminderCard
                    controls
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
        .featureIntro(.purchase)
        .toolbar { toolbar }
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
        .onChange(of: list) { _, newValue in save(newValue) }
    }

    // MARK: Загрузка и сохранение

    private func load() {
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
        guard !loaded else { return }
        defer { loaded = true }
        guard demo == nil else { return }
        memory = io.loadMemory()
        var current = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 5)
        current.title = store.projectDisplayName
        // Посчитанное в объекте подтягивается само: повторное добавление того же источника не задваивает.
        var added = 0
        for payload in ShoppingImportPayload.project(store: store) {
            added += current.merge(payload.lines, from: payload.source).added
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

    private func save(_ value: ShoppingList) {
        guard demo == nil, loaded, !value.projectKey.isEmpty else { return }
        try? io.save(value)
    }

    private func saveMemory() {
        guard demo == nil else { return }
        try? io.saveMemory(memory)
    }

    private func refreshFromProject() {
        var report = ShoppingMergeReport()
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
        list = ShoppingList(projectKey: list.projectKey, title: list.title, reservePercent: list.reservePercent)
        if demo == nil { io.delete(list.projectKey) }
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
                            .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button { recordSpend(lines) } label: {
                        Label(String(format: "Записать %@".tr, CalculationEngine.money(total)), systemImage: "checkmark")
                            .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button { list.markSpendRecorded(lines.flatMap(\.itemIDs)) } label: {
                        Text("Не нужно").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        if demo == nil {
            for line in lines { VoiceAction.spend(line.amount, item: line.title).apply(store: store) }
        }
        list.markSpendRecorded(lines.flatMap(\.itemIDs))
        Haptics.success()
        show(String(format: "В бюджет объекта: %@".tr, CalculationEngine.money(total)))
    }

    // MARK: Напоминание

    @ViewBuilder private var reminderCard: some View {
        let open = totals.items - totals.bought
        if let date = list.reminder, date > Date() {
            HStack(spacing: 12) {
                GradientIconTile("bell.badge.fill", palette: .amber, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Напомню купить").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                    Text(verbatim: date.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Изменить") { sheet = .reminder }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
                Button { cancelReminder() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Theme.faint)
                }
                .accessibilityLabel("Отменить напоминание")
            }
            .padding(14)
            .softCard(radius: 20)
        } else if open > 0 {
            Button { sheet = .reminder } label: {
                HStack(spacing: 12) {
                    GradientIconTile("bell.fill", palette: .amber, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Напомнить купить").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        Text("Пришлём уведомление со списком к нужному дню").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .padding(14)
                .softCard(radius: 20)
            }
            .buttonStyle(PremiumCardPressStyle())
        }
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
        content.sound = .default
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
                            .background(Theme.panel, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.hairline))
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
                    Text(verbatim: "\(group.bought)/\(group.items.count)").font(.caption.weight(.bold)).foregroundStyle(Theme.muted).monospacedDigit()
                    Spacer()
                    if group.planned > 0 {
                        Text(verbatim: CalculationEngine.money(group.planned)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                .padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 96) }
                        ShoppingItemRow(item: item, reserve: list.reserve, origins: list.sources.count > 1 ? list.origins(of: item) : [],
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
        Button { sheet = .edit(item.id) } label: { Label("Изменить", systemImage: "pencil") }
        Button(role: .destructive) { list.remove(item.id) } label: { Label("Удалить", systemImage: "trash") }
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
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            if list.reservePercent > 0 {
                Text(String(format: "Количество с запасом +%@ %% и округлено до упаковок.".tr, ShoppingText.number(list.reservePercent, digits: 0)))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            ShareLink(item: list.shareText(grouping: grouping, footer: Brand.shareFooter)) {
                SecondaryActionLabel(title: "Отправить список", icon: "square.and.arrow.up")
            }
            .buttonStyle(PremiumPressStyle())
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
            VStack(alignment: .leading, spacing: 12) {
                ShoppingHowRow(number: 1, text: "Комната → «Материалы, цены и визуализация» → «В список покупок»")
                ShoppingHowRow(number: 2, text: "Калькулятор или смета дома → «Список покупок»")
                ShoppingHowRow(number: 3, text: "В магазине сканируйте штрихкоды — позиция отметится сама")
            }
            .padding(16)
            .softCard(radius: 22)
            HStack(spacing: 10) {
                Button { store.tab = 2 } label: { SecondaryActionLabel(title: "Комнаты", icon: "square.split.bottomrightquarter") }
                Button { store.tab = 1 } label: { SecondaryActionLabel(title: "Смета", icon: "function") }
            }
            .buttonStyle(PremiumPressStyle())
            PrimaryButton(title: "Добавить вручную", icon: "plus") { sheet = .add(code: nil) }
            Button { scanning = true } label: {
                Label("Сканировать штрихкод", systemImage: "barcode.viewfinder").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .padding(.top, 2)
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
                        Text(verbatim: CalculationEngine.money(t.cart)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                Spacer()
                Button {
                    let ids = list.checkoutCart()
                    Haptics.success()
                    show(String(format: "Куплено позиций: %lld".tr, ids.count))
                } label: {
                    Label("Оплатил", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassCard(radius: 24)
            .padding(.horizontal, 16).padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Панель

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { scanning = true } label: { Image(systemName: "barcode.viewfinder") }
                .accessibilityLabel("Сканировать штрихкод")
            Menu {
                Button { sheet = .add(code: nil) } label: { Label("Добавить позицию", systemImage: "plus") }
                if demo == nil {
                    Button { refreshFromProject() } label: { Label("Обновить из сметы", systemImage: "arrow.triangle.2.circlepath") }
                }
                Picker(selection: Binding(get: { list.reservePercent }, set: { list.reservePercent = $0 })) {
                    ForEach([0.0, 5, 10, 15], id: \.self) { value in
                        Text(verbatim: "+\(Int(value)) %").tag(value)
                    }
                } label: {
                    Label("Запас", systemImage: "plus.forwardslash.minus")
                }
                .pickerStyle(.menu)
                Button { sheet = .reminder } label: { Label("Напомнить купить", systemImage: "bell") }
                if !list.isEmpty {
                    ShareLink(item: list.shareText(grouping: grouping, footer: Brand.shareFooter)) {
                        Label("Отправить список", systemImage: "square.and.arrow.up")
                    }
                }
                if totals.bought > 0 {
                    Button { list.removeBought() } label: { Label("Убрать купленное", systemImage: "checkmark.circle.badge.xmark") }
                }
                if !list.isEmpty {
                    Button(role: .destructive) { confirmClear = true } label: { Label("Очистить список", systemImage: "trash") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Действия")
        }
    }

    // MARK: Листы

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
                    list.remove(id)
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
                    Button(title) { action(); self.toast = nil }.font(.subheadline.weight(.bold)).tint(Theme.accent)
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

    var id: String {
        switch self {
        case .add(let code): return "add-" + (code ?? "")
        case .edit(let id): return "edit-" + id.uuidString
        case .link(let code): return "link-" + code
        case .reminder: return "reminder"
        }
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
            .font(.caption.weight(.semibold)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color.white.opacity(0.16), in: Capsule())
    }
}

private struct ShoppingHowRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28).background(Theme.accentTint, in: Circle())
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct ShoppingItemRow: View {
    let item: ShoppingItem
    let reserve: Double
    let origins: [String]
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                ZStack {
                    Circle().strokeBorder(item.isBought ? Theme.success : (item.status == .inCart ? Theme.sky : Theme.faint), lineWidth: 2)
                    if item.isBought {
                        Circle().fill(Theme.success)
                        Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(.white)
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
                        if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 4) {
                        if let price {
                            Text(verbatim: CalculationEngine.money(price)).font(.subheadline.weight(.bold)).monospacedDigit()
                                .foregroundStyle(item.isBought ? Theme.muted : Theme.ink)
                        } else if !item.isBought {
                            Text("цена?").font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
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
        if let need = item.needText { parts.append(need) }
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
            Form {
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
                    if let need = item.needText { LabeledContent("По расчёту", value: need) }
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
                Section("Заметка") {
                    TextField("Магазин, артикул, цвет…", text: $item.note, axis: .vertical)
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
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Позиция")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { save() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.large])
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
        item.manualCount = CalculationEngine.parse(count).flatMap { $0 >= 0 ? $0 : nil }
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
            Form {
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
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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
            List {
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
                                        Text(verbatim: item.buyText()).font(.caption).foregroundStyle(Theme.muted)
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
