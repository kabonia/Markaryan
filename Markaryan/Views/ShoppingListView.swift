import SwiftUI
import UIKit

// MARK: - «Закупка»: список покупок объекта
//
// Список собирается сам: материалы комнат, калькуляторы и сметы («В закупку»), остальное добавляют руками, голосом или
// сканером. Сверху — одна строка «Куплено 4 из 15 · осталось ≈ …» и сразу товары; кружок слева — куплено, тележка справа — в корзину.
// «Оплатил» → «Записать покупку» (ShoppingSheets.swift). Логика — Core/ShoppingList.swift (проверяется на Linux).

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

    /// Всё, что уже посчитано в объекте: комнаты, смета дома или по документам и калькуляторы, добавленные в объект.
    @MainActor static func project(store: AppStore) -> [ShoppingImportPayload] {
        var out = store.purchaseRooms().map { room($0.plan, groups: RoomMaterials.calculate($0.plan, works: $0.works)) }
        // Комнаты уже посчитаны — те же материалы из сметы не прибавляем второй раз.
        if out.isEmpty, let id = store.ownEstimateID, let saved = DocEstimateCenter.shared.chosenResult(id) {
            out.append(estimate(key: "estimate-" + id, title: saved.title.tr, lines: saved.purchaseLines))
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

extension AppStore {
    /// Сохранённая смета объекта со своими материалами: дом, навес, по документам. У быстрого расчёта комнат материалы — в комнатах.
    var ownEstimateID: String? {
        guard case .saved(let id, _) = smetaEntry, OwnEstimate(id: id) != .repair else { return nil }
        return id
    }

    /// Комнаты для закупки: с выбранными работами, а когда смета уже посчитана — и остальные, с теми же работами, что в смете.
    func purchaseRooms() -> [(plan: FloorPlan, works: RoomWorks)] {
        guard !floorPlans.isEmpty else { return [] }
        let path = MaketPath.active(self)
        let counted = path.isDone(.smeta) && !path.isMarked(.smeta) && ownEstimateID == nil
        return floorPlans.compactMap { plan in
            // Работы комнаты — из объекта (с правками соавтора); старое место в UserDefaults читает сам AppStore.
            if let works = roomWorks(for: plan.id) { return (plan, works) }
            guard counted else { return nil }
            let design = plan.chosenProposal
            return (plan, RoomWorks.suggested(for: RoomKind.detect(plan: plan, proposal: design), design: design))
        }
    }
}

extension DocEstimateResult {
    /// Материалы сметы строками закупки: количество и цена — уже со своими ценами и без убранного.
    var purchaseLines: [ShoppingSourceLine] {
        // Нормы сметы уже с запасом на отходы («Как считали»): общий запас списка к ним не прибавляется.
        materials.compactMap { item in
            var line = ShoppingImport.estimateLine(title: item.name, section: "", quantity: item.quantity, unit: item.unit, materialPrice: item.price?.typical ?? 0)
            line?.reserveIncluded = true
            return line
        }
    }
}

/// В каком порядке показывать список; запоминается между открытиями.
enum ShoppingOrder: String, CaseIterable, Identifiable {
    case queue, shop, room, stage, section
    var id: String { rawValue }

    var title: String {
        switch self {
        case .queue: return "По очереди"
        case .shop: return ShoppingGrouping.shop.title
        case .room: return ShoppingGrouping.room.title
        case .stage: return ShoppingGrouping.stage.title
        case .section: return ShoppingGrouping.section.title
        }
    }

    /// Для «Отправить список»: очереди в тексте нет, там — виды работ.
    var grouping: ShoppingGrouping {
        switch self {
        case .queue, .stage: return .stage
        case .section: return .section
        case .shop: return .shop
        case .room: return .room
        }
    }
}

struct ShoppingListView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.scenePhase) private var phase

    /// Пример (снимки экрана, витрина): не сохраняется и не трогает бюджет.
    private let demo: ShoppingList?
    private let incoming: ShoppingImportPayload?
    /// «Штрихкод» из поиска: список открывается сразу со сканером.
    private let scansAtOnce: Bool

    @State private var list = ShoppingList(projectKey: "", title: "")
    @State private var memory = ShoppingBarcodeMemory()
    @State private var loaded = false
    /// Отметки подряд пишутся в файл разом; уходят с экрана — сразу.
    @State private var unsaved: Task<Void, Never>?
    @AppStorage("shopping.order") private var order: ShoppingOrder = .queue
    @AppStorage("shopping.hideBought") private var hideBought = false
    @State private var stageFilter: ShoppingStage?
    /// «Куплено» свёрнуто до трёх строк: главное — что ещё купить.
    @State private var showsBought = false
    /// «Позже» свёрнуто в одну строку: в магазине нужно то, что на этой неделе.
    @State private var showsLater = false
    @State private var sheet: ShoppingSheet?
    @State private var scanning = false
    @State private var scannedAtOnce = false
    @State private var confirmClear = false
    /// Знакомый товар не из списка: ждёт «Всё равно взять».
    @State private var stranger: (code: String, entry: ShoppingBarcodeMemory.Entry)?
    /// «Всё равно взять» у неподходящего: второй раз его не отговариваем.
    @State private var insisted: Set<UUID> = []
    /// «Убрать купленное», а часть ещё не записана в «Потрачено»: сначала спросить.
    @State private var confirmUnrecorded = false
    /// «Не куплено» у товара, который уже в «Потрачено»: спросить, убрать ли и сумму.
    @State private var returning: ShoppingItem?
    /// Пока ответ iPhone не пришёл, считаем, что можно: иначе на миг мелькает «Разрешите уведомления».
    @State private var allowed: Bool? = true

    private let io = ShoppingListStore()

    init(demo: ShoppingList? = nil, importing: ShoppingImportPayload? = nil, scansAtOnce: Bool = false, asksStore: Bool = false) {
        self.scansAtOnce = scansAtOnce
        self.demo = demo
        self.incoming = importing
        if let demo { _list = State(initialValue: demo) }
        if asksStore { _sheet = State(initialValue: .storeRequest) }
    }

    /// Совпадает с ключом шага «Закупка» на экране объекта (`ShoppingListStore().progress(object.uuidString)`).
    private var projectKey: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }
    private var totals: ShoppingTotals { list.totals() }
    /// Купленное, которого ещё нет в «Потрачено».
    private var unrecorded: PurchaseDraft? { demo == nil ? store.purchaseDraft(list) : nil }

    var body: some View {
        // ZStack: вид страницы меняется (пусто — список), а окна, камера и `.task` держатся за неизменный корень — иначе закрылись бы.
        ZStack { page }
            .assistantScreen("shopping", title: "Закупка".tr, tools: Self.assistantTools,
                             details: { assistantDetails }, snapshot: { voiceSnapshot() }, restore: { voiceRestore($0) },
                             handle: { action in voiceHandle(action) })
            .featureIntro(.purchase)
            .sheet(item: $sheet) { sheetView($0) }
            .fullScreenCover(isPresented: $scanning) { scanner }
            .confirmationDialog("Очистить список?", isPresented: $confirmClear, titleVisibility: .visible) {
                if let draft = unrecorded { Button(String(format: "Записать · %@".tr, CalculationEngine.money(draft.total))) { sheet = .record(draft) } }
                Button("Очистить", role: .destructive) { clearAll() }
            } message: {
                Text(unrecorded == nil ? "Записанное в «Потрачено» останется." : "Купленное ещё не записано в «Потрачено»")
            }
            .confirmationDialog("Купленное ещё не записано в «Потрачено»", isPresented: $confirmUnrecorded, titleVisibility: .visible, presenting: store.purchaseDraft(list)) { draft in
                Button(String(format: "Записать · %@".tr, CalculationEngine.money(draft.total))) { sheet = .record(draft) }
                Button("Убрать без записи", role: .destructive) { removeBought(asks: false) }
            } message: { _ in
                Text("Уберёте сейчас — эта сумма не попадёт в «Потрачено».")
            }
            .confirmationDialog("Этот товар уже в «Потрачено». Убрать и его сумму?", isPresented: Binding(get: { returning != nil }, set: { if !$0 { returning = nil } }),
                                titleVisibility: .visible, presenting: returning) { item in
                Button("Убрать и сумму") { store.takeBack(item.id, list: $list) }
                Button("Оставить сумму") { list.setStatus(.needed, of: item.id) }
            }
            .tracksReminders($allowed)
            .onAppear(perform: appear)
            .onDisappear(perform: flush)
            .onChange(of: phase) { _, now in if now != .active { flush() } }
            .task { await openScanner() }
            .onChange(of: list) { _, newValue in
                save(newValue)
                // Последняя позиция этого вида работ ушла: чипов нет, и вернуть «Все» было бы нечем.
                if let stage = stageFilter, newValue.count(stage: stage) == 0 { stageFilter = nil }
            }
            .onChange(of: store.activeProjectID) { _, _ in changeObject() }
            .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.received)) { reload($0) }
            .task { await StoreSearchCatalog.shared.refresh(city: store.projectCityOrNil ?? "") }
            .task(id: list.projectKey + (store.activeProjectID.flatMap { ObjectSync.code($0) } ?? "")) { await together() }
    }

    /// Общий список открыт у двоих в разных магазинах: пока экран открыт, спрашиваем правки второго раз в десять секунд. Весь объект
    /// уходит один раз, при открытии.
    private func together() async {
        ShoppingBuyer.name = MemberName.answer ?? ""
        guard demo == nil, let object = store.activeProjectID, ObjectSync.code(object) != nil else { return }
        await ObjectSync.refresh(store, object: object, force: true)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { await ObjectSync.look(store, object: object) }
        }
    }

    private var week: ShoppingWeek { store.shoppingWeek }

    @ViewBuilder private var page: some View {
        if list.isEmpty {
            MoneyPage("Закупка", subtitle: store.projectDisplayName) {
                if loaded || demo != nil { emptyState } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
            }
        } else {
            MoneyPage("Закупка", subtitle: list.title) { menu } content: { content }
                .maketPinned { bar }
        }
    }

    // MARK: Загрузка и сохранение

    /// Первый показ — собрать список; вернулись сверху — показать правки, сделанные мимо этого экрана.
    private func appear() {
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
        guard loaded else { return load(incoming) }
        flush()
        if demo == nil, let fresh = io.newer(than: list) { list = fresh }
    }

    /// Открыли другой объект, а страница осталась: список — его, окна прежнего закрываются.
    private func changeObject() {
        guard demo == nil, loaded else { return }
        flush()
        sheet = nil
        scanning = false
        stranger = nil
        returning = nil
        confirmClear = false
        confirmUnrecorded = false
        stageFilter = nil
        showsBought = false
        showsLater = false
        load(nil)
    }

    private func load(_ incoming: ShoppingImportPayload?) {
        defer { loaded = true }
        guard demo == nil else { return }
        memory = io.loadMemory()
        // Отметки «куплено» из прежнего экрана закупки — один раз, до чтения списка.
        ObjectPurchase.migrateLegacyBought(store: store)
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
        if !Task.isCancelled { scanning = true }
    }

    private func save(_ value: ShoppingList) {
        guard demo == nil, loaded, !value.projectKey.isEmpty else { return }
        unsaved?.cancel()
        unsaved = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { flush() }
        }
    }

    private func flush() {
        guard unsaved != nil else { return }
        unsaved?.cancel()
        unsaved = nil
        write(list)
    }

    private func write(_ value: ShoppingList) {
        do { try io.save(value) } catch { store.storageError = "Список не сохранился: на iPhone нет места.".tr }
    }

    /// Соавтор отметил купленное или поправил список — показать его правки.
    private func reload(_ note: Notification) {
        guard demo == nil, loaded, note.object as? String == list.projectKey else { return }
        flush()
        guard let fresh = io.load(list.projectKey) else { return }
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

    /// Пустой список при готовой смете: вернуть убранное, а нет в смете материалов — выбрать их в комнате.
    private func collect() {
        guard ShoppingImportPayload.project(store: store).isEmpty else { return refreshFromProject() }
        open(store.floorPlans.isEmpty ? .estimate : .roomMaterials)
    }

    private func clearAll() {
        let old = list
        // Очищенное не возвращается при следующем открытии; «Обновить из сметы» вернёт.
        list.clear()
        list.reminder = nil
        syncReminder(asks: false)
        offerBack("Список очищен", old)
    }

    /// «Отменить» возвращает список целиком — и в файл, если экран уже закрыт.
    private func offerBack(_ message: String, _ old: ShoppingList) {
        let io = self.io, state = $list, persist = demo == nil && loaded
        UndoCenter.shared.offer(message.tr) {
            if state.wrappedValue.projectKey == old.projectKey { withAnimation(.snappy) { state.wrappedValue = old } }
            if persist { try? io.save(old) }
        }
    }

    // MARK: Ещё

    @ViewBuilder private var menu: some View {
        Picker("Порядок", selection: $order) { ForEach(ShoppingOrder.allCases) { Text($0.title.tr).tag($0) } }
        Button { withAnimation(.snappy) { hideBought.toggle() } } label: {
            Label(hideBought ? "Показать купленное" : "Скрыть купленное", systemImage: hideBought ? "eye" : "eye.slash")
        }
        Divider()
        ShareLink(item: shareText) { Label("Отправить список", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) { confirmClear = true } label: { Label("Очистить список", systemImage: "trash") }
    }

    private var shareText: String { list.shareText(grouping: order.grouping, footer: Brand.shareFooter) }

    // MARK: Страница

    @ViewBuilder private var content: some View {
        summary
        if demo == nil, totals.items > totals.bought { ShoppingStoreCard(project: list.projectKey, isOpen: list.items.contains { $0.status == .needed }) }
        MaketSegments(selection: $order.animation(.snappy), items: [ShoppingOrder.queue, .shop, .room].map { ($0, $0.title, nil) }, fill: true)
        leftoverCard
        missed
        reminderLine
        if order != .shop, order != .room { stageChips }
        groupsList
        suggestions
        numbers
        actions
        if let id = store.activeProjectID, demo == nil, ObjectSync.code(id) != nil {
            Text("Список общий: кто что взял, видно всем, кто открыл объект по коду.").captionStyle()
        }
    }

    /// «78 708 ₽ — осталось купить, куплено 4 из 15»: сколько ещё везти денег в магазин.
    private var summary: some View {
        let t = totals, soon = nowSum
        return VStack(alignment: .leading, spacing: 10) {
            if let soon {
                MoneyBigSum(sum: CalculationEngine.money(soon.sum), note: (soon.isWeek ? "купить на этой неделе" : "купить сейчас").tr + " · " + String(format: "куплено %lld из %lld".tr, t.bought, t.items))
            } else if t.remaining > 0 {
                MoneyBigSum(sum: CalculationEngine.money(t.remaining), note: String(format: "осталось купить · куплено %lld из %lld".tr, t.bought, t.items))
            } else {
                Text(verbatim: String(format: "Куплено %lld из %lld".tr, t.bought, t.items)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            MaketRuler(progress: t.progress, height: 14).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Сколько везти в магазин сейчас; nil — всё нужно сразу или цен нет.
    private var nowSum: (sum: Double, isWeek: Bool)? {
        guard order == .queue, stageFilter == nil else { return nil }
        let week = week, soon = list.nowStages(week)
        let open = list.items.filter { !$0.isBought }
        guard open.contains(where: { $0.status == .needed && !soon.contains($0.stage) }) else { return nil }
        let sum = open.filter { $0.status == .inCart || soon.contains($0.stage) }.reduce(0) { $0 + ($1.effectivePrice ?? 0) * $1.remainingCount(reserve: list.reserve) }
        return sum > 0 ? (sum, list.isThisWeek(week)) : nil
    }

    private var leftovers: [Leftover] { Leftover.list(list.items, reserve: list.reservePercent / 100) }

    /// Купили больше, чем нужно, и срок возврата ещё идёт.
    @ViewBuilder private var leftoverCard: some View {
        let extra = leftovers
        if let first = extra.first {
            let total = Leftover.total(extra)
            Button { Haptics.tap(); sheet = .leftovers } label: {
                HStack(spacing: 12) {
                    if total > 0 {
                        Text(verbatim: CalculationEngine.money(total)).maketFont(20, .semibold, relativeTo: .title3, digits: true).foregroundStyle(Theme.success).lineLimit(1)
                    }
                    Text(verbatim: "можно вернуть за лишнее".tr + (first.until.map { ", " + String(format: "до %@".tr, $0.moneyDay) } ?? ""))
                        .font(.subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }
                .padding(14)
                .background(Theme.successTint, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
        }
    }

    /// Купили, а в «Потрачено» не записали: закрыли окно или отмечали кружком.
    @ViewBuilder private var missed: some View {
        if let draft = store.purchaseDraft(list) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Куплено, но не записано").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(verbatim: draft.total > 0 ? CalculationEngine.money(draft.total) : AppStore.purchaseText(draft.names))
                        .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                MaketButton(title: "Записать", primary: false) { sheet = .record(draft) }
            }
            .padding(14).softCard()
            .transition(.opacity)
        }
    }

    @ViewBuilder private var reminderLine: some View {
        let state = MoneyReminders.purchaseState(list, allowed: allowed)
        if let text = state.text {
            HStack(spacing: 10) {
                Image(systemName: "bell").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                ReminderLine(text: text, fix: state.fix) { allowed = $0 }
                Button("Изменить") { sheet = .reminder }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8).softCard()
        }
    }

    /// Виды работ — только когда их в списке больше одного.
    @ViewBuilder private var stageChips: some View {
        let stages = ShoppingStage.allCases.filter { list.count(stage: $0) > 0 }
        if stages.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GlassChip("Все", selected: stageFilter == nil) { stageFilter = nil }
                    ForEach(stages) { stage in
                        GlassChip(stage.shortTitle.tr, selected: stageFilter == stage) { stageFilter = stageFilter == stage ? nil : stage }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 2)
            }
            .padding(.horizontal, -20)
        }
    }

    // MARK: Список

    private var groups: [ShoppingGroup] {
        order == .queue ? list.queue(stage: stageFilter, hideBought: hideBought, week: week)
            : list.groups(by: order.grouping, stage: order == .shop || order == .room ? nil : stageFilter, hideBought: hideBought)
    }

    @ViewBuilder private var groupsList: some View {
        let groups = groups
        if groups.isEmpty {
            MaketEmptyState(symbol: "checkmark", title: hideBought ? "Всё куплено" : "Здесь покупок нет", text: hideBought ? "Купленное скрыто — показать его можно в «Ещё»." : "")
        }
        ForEach(groups) { item in if item.id == "later", !showsLater { laterRow(item) } else { group(item) } }
    }

    /// «Позже · 12 позиций, с 14 января» — ждёт своего дня и не путает.
    private func laterRow(_ group: ShoppingGroup) -> some View {
        let day = list.laterDate(week).map { String(format: "понадобится с %@".tr, $0.formatted(.dateTime.day().month(.wide))) }
        let note = [ShopWords.items(group.items.count), day ?? "", group.planned > 0 ? "≈ " + CalculationEngine.money(group.planned) : ""].filter { !$0.isEmpty }
        return Button { Haptics.tap(); withAnimation(.snappy) { showsLater = true } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Позже").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: note.joined(separator: " · ")).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).softCard().contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityHint(Text("Показать"))
    }

    private static let shortBought = 3

    private func group(_ group: ShoppingGroup) -> some View {
        let isShort = group.id == "bought" && !showsBought && group.items.count > Self.shortBought + 1
        let shown = isShort ? Array(group.items.prefix(Self.shortBought)) : group.items
        return VStack(alignment: .leading, spacing: 10) {
            groupHeader(group)
            LazyVStack(spacing: 0) {
                ForEach(shown) { item in
                    ShoppingItemRow(item: item, reserve: list.reserve, origins: list.sources.count > 1 ? list.origins(of: item) : [],
                                    request: list.lastRequest(for: item.id), separator: isShort || item.id != shown.last?.id,
                                    me: ShoppingBuyer.name, toggle: { toggleBought(item) }, cart: { list.toggleCart(item.id); Haptics.tap() }, open: { sheet = .edit(item.id) })
                        .equatable()
                        .contextMenu { rowMenu(item) }
                }
                if isShort {
                    MaketLink(String(format: "Всё купленное · %lld".tr, group.items.count)) { withAnimation(.snappy) { showsBought = true } }
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
            }
            .softCard()
        }
    }

    private func groupHeader(_ group: ShoppingGroup) -> some View {
        // «Сейчас · Электрика»: к чему готовиться, видно без фильтра. Видов работ несколько — не перечисляем.
        let stages = Set(group.items.map(\.stage)).subtracting([.tools])
        let stage = group.id == "now" && stageFilter == nil && stages.count == 1 ? stages.first.map { " · " + $0.shortTitle.tr } ?? "" : ""
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: group.title.tr + stage).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if group.planned > 0, group.id != "bought" {
                Text(verbatim: "≈ " + CalculationEngine.money(group.planned)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .padding(.top, 4)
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
        if !item.isBought { Button { sheet = .swap(item.id) } label: { Label("Нет в магазине — заменить", systemImage: "arrow.left.arrow.right") } }
        Button { sheet = .whereToBuy(item.id) } label: { Label("Где купить", systemImage: "magnifyingglass") }
        Button { sheet = .edit(item.id) } label: { Label("Изменить", systemImage: "pencil") }
        Button(role: .destructive) { remove(item.id) } label: { Label("Удалить", systemImage: "trash") }
    }

    /// Удалить позицию; «Отменить» возвращает её на своё место (и в файл списка, если экран уже закрыт).
    private func remove(_ id: UUID) {
        guard let index = list.items.firstIndex(where: { $0.id == id }) else { return }
        let item = list.items[index]
        let sources = list.sources.filter { item.contributions[$0.key] != nil }
        let key = list.projectKey
        let persist = demo == nil && loaded && !key.isEmpty
        let io = self.io
        let state = $list
        withAnimation(.snappy) { list.remove(id) }
        Haptics.warning()
        UndoCenter.shared.deleted("Позиция удалена".tr) {
            if persist, var saved = io.load(key) {
                saved.restore(item, at: index, sources: sources)
                try? io.save(saved)
            }
            guard state.wrappedValue.projectKey == key, state.wrappedValue.item(item.id) == nil else { return }
            withAnimation(.snappy) { state.wrappedValue.restore(item, at: index, sources: sources) }
        }
    }

    private func toggleBought(_ item: ShoppingItem) {
        // Уже записан в «Потрачено»: снять отметку молча — сумма осталась бы там без товара.
        if item.isBought, list.item(item.id)?.purchaseID != nil, demo == nil { returning = item; return }
        withAnimation(.snappy) { list.toggleBought(item.id) }
        guard let updated = list.item(item.id) else { return }
        if updated.isBought {
            Haptics.success()
            if updated.effectivePrice == nil {
                show(String(format: "«%@» куплено. Укажите цену — запишем в траты".tr, updated.name.tr), action: ("Цена", { sheet = .edit(updated.id) }))
            }
        } else {
            Haptics.tap()
        }
    }

    // MARK: Часто забывают

    @ViewBuilder private var suggestions: some View {
        let forgotten = ShoppingSuggestions.forgotten(in: list).filter { !list.dismissedSuggestions.contains($0.name) }
        if !forgotten.isEmpty {
            SectionHeader("Часто забывают").padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(forgotten.prefix(5)) { tip in
                    HStack(spacing: 8) {
                        Text(verbatim: tip.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            withAnimation(.snappy) { _ = list.addCustom(name: tip.name.tr, unit: tip.unit, count: tip.count, stage: .tools) }
                            Haptics.tap()
                        } label: {
                            Label("Добавить", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 12).frame(minHeight: 44).quietPlate()
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(verbatim: "Добавить".tr + ", " + tip.name.tr))
                        Button { withAnimation(.snappy) { list.dismissedSuggestions.append(tip.name) } } label: {
                            Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .accessibilityLabel(Text("Скрыть подсказку"))
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.leading, 16).padding(.trailing, 6).softCard()
        }
    }

    // MARK: Итоги

    @ViewBuilder private var numbers: some View {
        let t = totals
        if t.planned > 0 || t.spent > 0 {
            SectionHeader("Итоги").padding(.top, 8)
            VStack(spacing: 0) {
                number("План", t.planned)
                number("Куплено на", t.spent)
                number("Осталось купить", t.remaining)
                if t.savings > 0.5 { number("Экономия", t.savings) }
                if t.unpriced > 0 {
                    PriceRow("Без цены", detail: "в суммы не вошли", text: "\(t.unpriced)", separator: false)
                }
            }
            .padding(.horizontal, 16).softCard()
        }
        VStack(alignment: .leading, spacing: 6) {
            if !list.sources.isEmpty { Text(verbatim: String(format: "Из сметы: %@".tr, list.sources.map(\.title).joined(separator: ", "))) }
            if list.reservePercent > 0 {
                Text(verbatim: String(format: "Общий запас +%@ %% — у плитки, смесей, кабеля и другого на подрезку. Вещи — ровно сколько нужно.".tr, ShoppingText.number(list.reservePercent, digits: 0)))
            } else if list.items.contains(where: { $0.reserveIncluded == true }) {
                Text("Запас уже учтён в расчёте, количество округлено до упаковок.")
            }
        }
        .captionStyle()
    }

    private func number(_ title: String, _ value: Double) -> some View { PriceRow(title, text: CalculationEngine.money(value)) }

    // MARK: Действия

    private var actions: some View {
        let t = totals, isOpen = t.items > t.bought
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Действия со списком")
            MaketActionGroup {
                if isOpen {
                    PlaceRow(.compareShops, "bag", "Сравнить магазины", "сравним магазины по этому списку", clip: "bag")
                    MaketActionRow(symbol: "paperplane", title: "Заявка в магазин", detail: "отправим магазину список — пришлют счёт", separator: true, clip: "send") { sheet = .storeRequest }
                }
                ShareLink(item: shareText) {
                    MaketActionRowLabel(symbol: "square.and.arrow.up", title: "Отправить список", detail: "текстом — мастеру, водителю или себе", separator: true, clip: "docs")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                if isOpen, !isReminded {
                    MaketActionRow(symbol: "bell", title: "Напомнить купить", detail: "пришлём уведомление к нужному дню", separator: true) { sheet = .reminder }
                }
                PlaceRow(.stores, "mappin.and.ellipse", "Магазины рядом", "на карте, с дорогой и телефоном")
                if let id = store.activeProjectID, demo == nil, ObjectSync.code(id) == nil {
                    MaketActionRow(symbol: "person.2", title: "Покупать вдвоём", detail: "второй увидит, что вы уже взяли", separator: true) { sheet = .together }
                }
                if demo == nil {
                    MaketActionRow(symbol: "arrow.triangle.2.circlepath", title: "Обновить из сметы",
                                   detail: "добавим новое из расчётов, купленное не тронем", chevron: false, separator: true) { refreshFromProject() }
                }
                reserveMenu
                if t.bought > 0 {
                    MaketActionRow(symbol: "checkmark.circle", title: "Убрать купленное", detail: "записанное в «Потрачено» останется", chevron: false, separator: true) { removeBought() }
                }
                MaketActionRow(symbol: "trash", title: "Очистить список", detail: "спросим ещё раз", destructive: true, chevron: false) { confirmClear = true }
            }
        }
        .padding(.top, 8)
    }

    private var isReminded: Bool { list.reminder.map { $0 > Date() } ?? false }

    private var reserveMenu: some View {
        Menu {
            Picker(selection: Binding(get: { list.reservePercent }, set: { list.reservePercent = $0 })) {
                ForEach([0.0, 5, 10, 15], id: \.self) { value in Text(verbatim: "+\(Int(value)) %").tag(value) }
            } label: {
                Text("Общий запас")
            }
            .pickerStyle(.inline)
        } label: {
            MaketActionRowLabel(symbol: "plus.forwardslash.minus", title: "Общий запас", detail: "на бой и подрезку — если в расчёте не учтён",
                                value: "+" + ShoppingText.number(list.reservePercent, digits: 0) + " %", valueKind: .accent, separator: true)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func removeBought(asks: Bool = true) {
        if asks, demo == nil, store.purchaseDraft(list) != nil { confirmUnrecorded = true; return }
        let old = list
        withAnimation(.snappy) { list.removeBought() }
        offerBack("Купленное убрано из списка", old)
    }

    /// Дата сохраняется и без разрешения: включат уведомления — напоминание встанет само.
    private func setReminder(_ date: Date?) {
        withAnimation(.snappy) { list.reminder = date }
        syncReminder(asks: date != nil)
        if date != nil { Haptics.success() }
    }

    private func syncReminder(asks: Bool) {
        guard demo == nil else { return }
        let current = list
        Task {
            await MoneyReminders.syncPurchase(current, asks: asks)
            allowed = await MoneyReminders.allowed()
        }
    }

    // MARK: Пусто

    @ViewBuilder private var emptyState: some View {
        let path = MaketPath.active(store), counted = demo == nil && path.isDone(.smeta) && !path.isMarked(.smeta)
        if counted {
            MaketEmptyState(clip: "cart", title: "Закупка пуста", text: "Смета посчитана — соберём из неё, что купить.", button: "Собрать из сметы", icon: "arrow.right") { collect() }
        } else {
            MaketEmptyState(clip: "cart", title: "Закупка пуста",
                            text: "Посчитайте ремонт — материалы соберутся сюда сами: сложены, округлены до мешков и коробок, с запасом.",
                            button: "Посчитать ремонт", icon: "arrow.right") { open(.price) }
        }
        MaketActionGroup {
            MaketActionRow(symbol: "plus", title: "Добавить вручную", detail: "название, сколько и почём", separator: true) { sheet = .add(code: nil) }
            MaketActionRow(symbol: "barcode.viewfinder", title: "Сканировать штрихкод", detail: "в магазине — товар добавится сам", separator: true) { scanning = true }
            // Материалы комнаты: «Сколько купить» → «В закупку».
            PlaceRow(.roomMaterials, "square.split.bottomrightquarter", "Собрать из комнаты", "сколько купить на пол, стены и потолок", clip: "roller", last: true)
        }
    }

    // MARK: Низ экрана

    @ViewBuilder private var bar: some View {
        if !list.myCart.isEmpty {
            let sum = list.myCartSum
            HStack(spacing: 8) {
                PrimaryButton(title: sum > 0 ? "Оплатил".tr + " · " + CalculationEngine.money(sum) : "Оплатил", icon: "checkmark") { checkout() }
                CircleGlassButton("barcode.viewfinder", label: "Сканировать", size: 52) { scanning = true }
                CircleGlassButton("plus", label: "Добавить", size: 52) { sheet = .add(code: nil) }
            }
        } else {
            MaketButtonRow {
                MaketButton(title: "Сканировать", icon: "barcode.viewfinder") { scanning = true }
                MaketButton(title: "Добавить", icon: "plus", primary: false) { sheet = .add(code: nil) }
            }
        }
    }

    /// «Оплатил»: своя корзина куплена — и сразу «Записать покупку».
    private func checkout() {
        let ids = withAnimation(.snappy) { list.checkoutCart() }
        guard !ids.isEmpty else { return }
        Haptics.success()
        if let draft = store.purchaseDraft(list, ids: ids) {
            sheet = .record(draft)
        } else {
            show(String(format: "Куплено позиций: %lld".tr, ids.count))
        }
    }

    @ViewBuilder private func sheetView(_ sheet: ShoppingSheet) -> some View {
        switch sheet {
        case .add(let code): ShoppingAddSheet(code: code) { add($0, code: code) }
        case .edit(let id):
            if let item = list.item(id) {
                ShoppingItemEditor(item: item, reserve: list.reserve, origins: list.origins(of: item), swap: item.isBought ? nil : { swapLater(id) }) { update($0, was: $1) } onDelete: { remove(id) }
            } else {
                MaketEmptyState(symbol: "trash", title: "Товар убран из списка", page: true)
            }
        case .record(let draft): PurchaseSheet(draft: draft, list: $list, isDemo: demo != nil)
        case .whereToBuy(let id):
            if let item = list.item(id) { ShoppingWhereToBuySheet(item: item) { list.update($0, was: item) } }
        case .leftovers: LeftoversSheet(list: leftovers, giveBack: giveBack, keep: keep)
        case .swap(let id):
            if let item = list.item(id) {
                let wet = list.isWet(item)
                let prices = ShopTable.trusted(item, in: list, city: store.projectCityOrNil)
                ShoppingSwapSheet(item: item, wet: wet, swaps: MaterialFit.swaps(for: item, wet: wet, prices: prices)) { swap(id, to: $0) } compare: { open(.compareShops) }
            }
        case .together: if let id = store.activeProjectID { ObjectInviteSheet(object: id) }
        case .storeRequest:
            StoreRequestSheet(list: list, demo: demo != nil) { storeName, ids in
                list.logRequest(store: storeName, itemIDs: ids)
                if demo == nil, !ids.isEmpty {
                    store.addDiary(String(format: "Заявка в «%@», позиций: %lld".tr, storeName.isEmpty ? "магазин".tr : storeName, ids.count))
                }
            }
        case .reminder: ShoppingReminderSheet(initial: list.reminder) { setReminder($0) }
        }
    }

    // MARK: Замена и лишнее

    /// Из карточки товара: окно замены — когда карточка закроется.
    private func swapLater(_ id: UUID) {
        sheet = nil
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            sheet = .swap(id)
        }
    }

    private func swap(_ id: UUID, to next: MaterialFit.Swap) {
        let old = list
        withAnimation(.snappy) { list.swap(id, to: next) }
        offerBack("Замена в списке", old)
    }

    /// «Вернул»: товара стало меньше, деньги ушли из «Потрачено».
    private func giveBack(_ item: Leftover) {
        let old = list, before = store.ledger
        let back = list.giveBack(item.id, count: item.count)
        if demo == nil, !back.isEmpty { store.changeMoney { $0.apply(back) } }
        let undo = MoneyUndo(object: store.activeProjectID, before: before, after: store.ledger), state = $list, io = self.io, persist = demo == nil && loaded
        Haptics.success()
        UndoCenter.shared.offer("Вернули в магазин".tr) {
            guard !persist || back.isEmpty || store.undoMoney(undo) else { return }
            if state.wrappedValue.projectKey == old.projectKey { withAnimation(.snappy) { state.wrappedValue = old } }
            if persist { try? io.save(old) }
        }
    }

    private func keep(_ item: Leftover) { withAnimation(.snappy) { list.setLeftover(0, of: item.id) } }

    @discardableResult
    private func add(_ new: ShoppingNewItem, code: String?) -> UUID? {
        guard let id = list.addCustom(name: new.name, unit: new.unit, count: new.count, price: new.price, stage: new.stage,
                                      barcode: code.flatMap(ShoppingBarcode.normalize)) else { return nil }
        if let code {
            list.link(code: code, to: id, memory: &memory)
            saveMemory()
        }
        Haptics.success()
        return id
    }

    /// Карточку сохранили: меняется только то, что в ней поправили; записанное по ценам списка меняется следом.
    private func update(_ edited: ShoppingItem, was: ShoppingItem) {
        // «Не куплено» у записанного: сначала остальное, потом вопрос про сумму.
        let isReturned = was.isBought && !edited.isBought && list.item(was.id)?.purchaseID != nil && demo == nil
        var next = edited
        if isReturned {
            next.status = was.status
            next.boughtCount = was.boughtCount
            next.boughtAt = was.boughtAt
        }
        list.update(next, was: was)
        if demo == nil {
            // Купили меньше, чем отметили: разница уходит из «Потрачено».
            let book = store.ledger, less = list.trimRecorded(was.id, isPlanned: book.isPlanned)
            if !less.isEmpty { store.changeMoney { $0.apply(less) } }
            store.followPrices($list)
        }
        if let price = next.actualPrice ?? next.plannedPrice, !next.barcodes.isEmpty {
            memory.updatePrice(price, codes: next.barcodes)
            saveMemory()
        }
        guard isReturned, let item = list.item(was.id) else { return }
        Task {
            // Вопрос — когда карточка закроется.
            try? await Task.sleep(for: .milliseconds(450))
            returning = item
        }
    }

    // MARK: Сканер

    private var scanner: some View {
        let open = list.items.filter { !$0.isBought }.map { BarcodeSession.Item(id: $0.id, name: $0.name.tr, hasCode: !$0.barcodes.isEmpty) }
        return BarcodeScannerView(items: open) { code, run in
            scanned(code, run)
        } onLink: { code, id, run in
            let who = list.item(id).flatMap { list.takenByOther($0) }
            list.link(code: code, to: id, memory: &memory)
            saveMemory()
            if let who { tell(taken: who, run) } else { answer(id, already: false, run) }
        } onNew: { code, new, run in
            guard let id = add(new, code: code) else { return }
            run.mark(list.item(id)?.name.tr ?? new.name)
        } onTake: { run in
            if let stranger {
                list.addKnown(stranger.entry, code: stranger.code)
                run.mark(stranger.entry.name.tr)
            } else if let item = run.answer?.item.flatMap({ list.item($0) }) {
                insisted.insert(item.id)
                list.setStatus(.inCart, of: item.id)
                run.mark(item.name.tr)
            }
            stranger = nil
            run.clear()
        } guess: { texts in
            BarcodeAnswer.guess(texts, list)
        }
    }

    /// Ответ о товаре списка. Не подойдёт — из корзины его убираем и ищем на полке нужный.
    private func answer(_ id: UUID, already: Bool, _ run: BarcodeRun) {
        guard let item = list.item(id) else { return }
        stranger = nil
        let best = ShopTable.trusted(item, in: list, city: store.projectCityOrNil).first { !$0.analog }
        let answer = BarcodeAnswer.about(item, list, best: best, texts: insisted.contains(id) ? [] : run.texts, tag: BarcodeAnswer.tag(run.texts), already: already)
        if case .wrong = answer.kind {
            if !already { list.setStatus(.needed, of: id) }
            look(for: item, run)
            run.say(answer, counts: false)
        } else {
            run.isRight = nil
            run.say(answer, counts: !already)
        }
    }

    /// Уже в корзине у второго: говорим, у кого, и второй раз не берём.
    private func tell(taken who: String, _ run: BarcodeRun) {
        run.skip()
        run.tell(String(format: "%@: уже в корзине".tr, who))
    }

    private func look(for item: ShoppingItem, _ run: BarcodeRun) {
        let wet = list.isWet(item)
        run.isRight = { BarcodeAnswer.isRight($0, for: item, wet: wet) }
    }

    private func scanned(_ raw: String, _ run: BarcodeRun) {
        switch list.applyScan(raw, memory: memory) {
        case .matched(let id, let alreadyBought): answer(id, already: alreadyBought, run)
        case .taken(_, let who): tell(taken: who, run)
        case .known(let code, let entry):
            // Знаком, но в списке его нет: сами в корзину не кладём — вдруг взяли не то.
            stranger = (code, entry)
            let answer = BarcodeAnswer.stranger(([entry.name] + run.texts).joined(separator: " "), list)
            if case .wrong = answer.kind, let item = answer.item.flatMap({ list.item($0) }) { look(for: item, run) }
            run.say(answer.kind == .notYours ? BarcodeAnswer(kind: .notYours, name: entry.name) : answer, counts: false)
        case .unknown(let code): run.ask(code)
        case nil: run.tell("Это не код товара. Наведите на полоски или введите цифры под ними.".tr)
        }
    }

    // MARK: Подсказка

    /// Общая плашка внизу. `text` — уже переведён, название кнопки — русский ключ.
    private func show(_ text: String, action: (String, () -> Void)? = nil) {
        UndoCenter.shared.saved(text, button: action?.0 ?? "Открыть", action: action?.1)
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
    /// «Записать покупку»: после «Оплатил» или пропущенное.
    case record(PurchaseDraft)
    case reminder
    /// «Где купить»: поиск позиции на сайтах магазинов, магазины рядом, ссылка на товар.
    case whereToBuy(UUID)
    /// «Заявка в магазин»: нумерованный список с доставкой — продавцу или снабженцу.
    case storeRequest
    case leftovers
    /// «Нет в магазине»: чем заменить.
    case swap(UUID)
    /// Позвать второго в общий объект.
    case together

    var id: String {
        switch self {
        case .add(let code): return "add-" + (code ?? "")
        case .edit(let id): return "edit-" + id.uuidString
        case .record(let draft): return "record-" + draft.id.uuidString
        case .reminder: return "reminder"
        case .whereToBuy(let id): return "where-" + id.uuidString
        case .storeRequest: return "storeRequest"
        case .leftovers: return "leftovers"
        case .swap(let id): return "swap-" + id.uuidString
        case .together: return "together"
        }
    }
}

/// Кружок — куплено, строка — карточка товара, тележка — в корзину. Всё не меньше 44: список держат в магазине одной рукой.
private struct ShoppingItemRow: View, Equatable {
    let item: ShoppingItem
    let reserve: Double
    let origins: [String]
    /// Последняя заявка в магазин с этой позицией: «запрошено: Бауцентр, 7 дек.».
    var request: StoreRequest? = nil
    var separator = true
    /// Своё имя: про себя «взял» не пишем.
    var me = ""
    let toggle: () -> Void
    let cart: () -> Void
    let open: () -> Void

    private var isInCart: Bool { item.status == .inCart }

    /// Действия у строки всегда одни и те же — сравнивается только то, что видно.
    static func == (a: Self, b: Self) -> Bool {
        a.item == b.item && a.reserve == b.reserve && a.origins == b.origins && a.request == b.request && a.separator == b.separator && a.me == b.me
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) { circle }.buttonStyle(PressScaleStyle(scale: 0.9))
                .accessibilityLabel(Text(verbatim: (item.isBought ? "Не куплено" : "Куплено").tr + ", " + item.name.tr))
            Button { Haptics.tap(); open() } label: { words }.buttonStyle(PressScaleStyle(scale: 0.98))
            if !item.isBought {
                Button(action: cart) { cartFace }.buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityLabel(Text(verbatim: (isInCart ? "Убрать из корзины" : "В корзину").tr + ", " + item.name.tr))
            }
        }
        .padding(.leading, 6).padding(.trailing, 10).padding(.vertical, 6)
        .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 58) } }
    }

    private var circle: some View {
        ZStack {
            Circle().strokeBorder(item.isBought ? Theme.fill : Theme.faint, lineWidth: 2)
            if item.isBought {
                Circle().fill(Theme.fill)
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
            }
        }
        .frame(width: 32, height: 32)
        .frame(width: 48, height: 52)
        .contentShape(Rectangle())
    }

    private var cartFace: some View {
        Image(systemName: isInCart ? "cart.fill" : "cart.badge.plus").font(.body.weight(.semibold))
            .foregroundStyle(isInCart ? Theme.onAccent : Theme.accent)
            .frame(width: 50, height: 44)
            .background(isInCart ? Theme.fill : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isInCart ? Color.clear : Theme.stroke))
            .contentShape(Rectangle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.name.tr).font(.body.weight(.semibold)).foregroundStyle(item.isBought ? Theme.muted : Theme.ink)
                .strikethrough(item.isBought, color: Theme.muted)
            Text(verbatim: amount).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(item.isBought ? Theme.muted : Theme.inkSecondary)
            if let rest = item.topUpCount(reserve: reserve) {
                Text(String(format: "докупить %@".tr, item.countText(rest))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
            }
            if let who { Text(verbatim: who).font(.footnote.weight(.bold)).foregroundStyle(Theme.success) }
            if let detail { Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2) }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// «4 мешка · 1 800 ₽»; цены нет — «цена не указана».
    private var amount: String {
        let price = item.isBought ? (item.spent > 0 ? item.spent : nil) : item.plannedTotal(reserve: reserve)
        let money = price.map { CalculationEngine.money($0) } ?? (item.isBought ? "" : "цена не указана".tr)
        return [item.buyText(reserve: reserve), money].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// «Лена: уже в корзине» — второй раз не брать.
    private var who: String? {
        guard let name = item.takenBy, !name.isEmpty, name != me, item.status != .needed else { return nil }
        return String(format: (item.isBought ? "%@: куплено" : "%@: уже в корзине").tr, name)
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

// MARK: - Голос в списке покупок: добавить, убрать, отметить купленным, убрать купленное

extension ShoppingListView {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("shop.add", "Добавить позицию в список покупок («добавь пять мешков клея»)",
                      args: ["name": "string — что купить", "quantity": "number? — сколько, по умолчанию 1",
                             "unit": "string? — единица: шт, уп, м², м, кг, л, м³, компл, пара; по умолчанию шт"]),
        AssistantTool("shop.remove", "Убрать позицию из списка", args: ["name": "string — какую позицию"]),
        AssistantTool("shop.check", "Отметить позицию купленной или снять отметку",
                      args: ["name": "string — какую позицию", "done": "bool? — true купил (по умолчанию), false ещё не купил"]),
        AssistantTool("shop.clearDone", "Убрать из списка всё купленное (записанное в «Потрачено» остаётся)"),
    ]

    /// Что видит помощник: итоги и позиции списка — что купить, что уже куплено.
    @MainActor var assistantDetails: String {
        let t = totals
        var lines = ["Закупка «\(list.title.isEmpty ? "Закупка".tr : list.title)»: куплено \(t.bought) из \(t.items)."]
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
            let isRecorded = !done && item.purchaseID != nil
            list.setStatus(done ? .bought : .needed, of: item.id)
            if done { Haptics.success() } else { Haptics.tap() }
            let priced = list.item(item.id)?.effectivePrice != nil
            return AssistantScreenText.done(String(format: (done ? "Куплено: %@" : "Снова нужно: %@").tr, item.name.tr),
                                            detail: isRecorded ? "Сумма в «Потрачено» осталась".tr : done && !priced ? "Укажите цену — запишем в траты".tr : nil)
        case "shop.clearDone":
            let count = list.items.filter(\.isBought).count
            guard count > 0 else { return AssistantScreenText.done("Купленного в списке нет".tr) }
            if let draft = store.purchaseDraft(list) {
                return AssistantScreenText.failed("Купленное ещё не записано в «Потрачено»".tr, detail: CalculationEngine.money(draft.total) + " — " + "сначала запишите покупку".tr)
            }
            list.removeBought()
            return AssistantScreenText.done(String(format: "Убрано купленное: %lld".tr, count), detail: "Записанное в «Потрачено» осталось".tr)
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
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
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

/// «Где купить» одной позиции: поиск на сайтах сетей и маркетплейсов, магазины рядом на карте, ссылка на товар.
struct ShoppingWhereToBuySheet: View {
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
            .pageTitle("Где купить")
            .windowBar { dismiss() }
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

/// Заявка, какой её увидит продавец: список с количеством и строка о доставке. Меняется вместе с анкетой под ней.
private struct StoreRequestPaper: View {
    let list: ShoppingList
    let options: StoreRequestOptions
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var all = false
    private static let short = 8

    var body: some View {
        let items = list.requestItems(options), shown = all ? items : Array(items.prefix(Self.short))
        PaperCard {
            Text(verbatim: list.title.isEmpty ? "Заявка".tr : "Заявка".tr + ", " + list.title.tr).maketFont(19, .bold, relativeTo: .title3).tracking(-0.3).foregroundStyle(PaperTone.ink)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            ForEach(shown) { item in
                PaperLine()
                // Количество — главное в заявке: целиком. На крупном шрифте — под названием.
                let layout = typeSize.isBig ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text(verbatim: item.name.tr).foregroundStyle(PaperTone.ink).frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: item.countText(item.remainingCount(reserve: list.reserve)).held).fontWeight(.bold).foregroundStyle(PaperTone.ink)
                        .multilineTextAlignment(typeSize.isBig ? .leading : .trailing)
                }
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
            }
            PaperLine()
            if shown.count < items.count {
                Button { Haptics.selection(); withAnimation(.snappy) { all = true } } label: {
                    Text(verbatim: String(format: "Показать все строки: %lld".tr, items.count)).font(.subheadline.weight(.semibold)).foregroundStyle(PaperTone.ink).underline()
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !terms.isEmpty {
                Text(verbatim: terms).font(.footnote).foregroundStyle(PaperTone.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
    }

    /// Всё, что в письме после списка: доставка, аналоги, счёт, контакт.
    private var terms: String {
        let parts = list.requestText(options: options).components(separatedBy: "\n\n")
        return parts.count > 1 ? parts.dropFirst().joined(separator: "\n") : ""
    }
}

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
                Section { StoreRequestPaper(list: list, options: options).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                whatSection
                deliverySection
                invoiceSection
                recipientSection
                sendSection
            }
            .pageTitle("Заявка в магазин")
            .windowBar { dismiss() }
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

    @ViewBuilder private var sendSection: some View {
        Section {
            Toggle("Приложить таблицу (CSV)", isOn: $attachCSV)
        } footer: {
            Text("Таблица откроется в Excel и Numbers. В SMS и Telegram уходит только текст.")
        }
        Section {
            if let phone = recipient?.phone, PhoneRU.smsURL(phone, body: text) != nil {
                Button { ContactActions.send(text: text, to: phone) { if $0 { markSent() } } } label: { Label("SMS", systemImage: "message.fill") }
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

    /// Системный лист «Поделиться»: текст и, если нужно, таблица CSV (Почта, Telegram, Сообщения, WhatsApp, Файлы). «Запрошено» —
    /// когда отправили, а не когда открыли лист.
    private func share() {
        var payload: [Any] = [text]
        if attachCSV, let file = csvFile() { payload.append(file) }
        ContactActions.share(payload) { if $0 { markSent() } }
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
