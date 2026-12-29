import SwiftUI
import UIKit

// MARK: - Окна «Закупки»: записать покупку, новый товар, товар, напоминание
// У каждого внизу одна жёлтая кнопка, причина — над ней. Список и счёт — Core/ShoppingList.swift, запись в «Потрачено» — `store.recordPurchase`.

// MARK: Записать покупку

/// После «Оплатил» и у купленного без записи: чек даёт точную сумму, без чека — по ценам списка. Чек этой покупки уже сняли из
/// «Чеков» — сначала спрашиваем, та же ли это покупка: иначе она посчиталась бы дважды.
struct PurchaseSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let draft: PurchaseDraft
    @Binding var list: ShoppingList
    /// Пример на снимках: в «Потрачено» не пишем.
    var isDemo = false
    @State private var sum: String
    @State private var editsSum: Bool
    @State private var isOther = false
    @State private var scanning = false

    init(draft: PurchaseDraft, list: Binding<ShoppingList>, isDemo: Bool = false) {
        self.draft = draft
        _list = list
        self.isDemo = isDemo
        _sum = State(initialValue: MoneyText.field(draft.total))
        // Цен в списке нет — сумму впишут сами.
        _editsSum = State(initialValue: draft.total <= 0)
    }

    private var amount: Double? { MoneyText.input(sum).flatMap { $0 >= 1 ? $0 : nil } }
    private var twin: SpendPurchase? { isDemo || isOther ? nil : store.savedReceipt(for: draft) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    WindowHeader(title: "Записать покупку")
                    bought
                    if let twin { same(twin) } else { ways }
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $scanning) {
                ReceiptScreen(purchase: draft, list: $list) { dismiss() }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // Чек записан, а вернулись стрелкой, а не «Готово»: предлагать ту же покупку ещё раз незачем.
        .onChange(of: scanning) { _, now in if !now, isRecorded { dismiss() } }
    }

    private var isRecorded: Bool { store.purchaseDraft(list, ids: draft.itemIDs) == nil }

    private var bought: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: AppStore.purchaseText(draft.names)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if editsSum {
                MoneySumField(text: $sum, label: "Сколько заплатили")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: CalculationEngine.money(draft.total)).maketFont(36, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.3).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    Button("Другая сумма") { withAnimation(.snappy) { editsSum = true } }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            Text(draft.total > 0 ? "по ценам списка" : "Цен в списке нет — впишите сумму или снимите чек").captionStyle()
            if draft.unpriced > 0, draft.total > 0 {
                Text(String(format: "Без цены: %lld — в сумму не вошли, точную даст чек".tr, draft.unpriced))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var ways: some View {
        VStack(spacing: 10) {
            PrimaryButton(title: "Снять чек — точная сумма", icon: "camera") { scanning = true }
            Button { record() } label: {
                SecondaryActionLabel(title: amount.map { String(format: "Записать без чека · %@".tr, CalculationEngine.money($0)) } ?? "Записать без чека", icon: "square.and.pencil")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(amount == nil)
            if amount == nil { MaketDisabledReason("Впишите сумму") }
            Button { skip() } label: {
                Text("Не записывать").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func same(_ twin: SpendPurchase) -> some View {
        let words = [twin.date?.moneyDay ?? "", twin.payee.isEmpty ? twin.what : twin.payee, CalculationEngine.money(twin.total)].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 12) {
            Text(twin.receiptID == nil ? "Эта покупка уже записана?" : "Чек этой покупки уже записан?").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
            Text(verbatim: words).font(.body).foregroundStyle(Theme.muted)
            PrimaryButton(title: "Да, та же покупка", icon: "checkmark") {
                store.claimReceipt(twin, for: draft, list: $list)
                finish()
            }
            Button { withAnimation(.snappy) { isOther = true } } label: { SecondaryActionLabel(title: "Нет, другая", icon: "plus") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func record() {
        guard let amount else { return }
        if isDemo {
            list.markSpendRecorded(draft.itemIDs, purchase: draft.id)
        } else {
            // Сумму не трогали — nil: у товаров останутся свои цены.
            store.recordPurchase(draft, total: abs(amount - draft.total) < 0.5 ? nil : amount, list: $list)
        }
        finish()
    }

    private func skip() {
        if isDemo { list.markSpendRecorded(draft.itemIDs) } else { store.skipPurchase(draft, list: $list) }
        dismiss()
    }

    private func finish() {
        Haptics.success()
        Task { await PurchaseFacts.shared.refresh(store) }
        dismiss()
    }
}

/// То же окно там, где списка на экране нет, — с вкладки «Деньги»: берёт список из файла и пишет его обратно.
struct SavedListPurchaseSheet: View {
    let draft: PurchaseDraft
    @EnvironmentObject private var store: AppStore
    @State private var list = ShoppingList(projectKey: "", title: "")

    var body: some View {
        PurchaseSheet(draft: draft, list: $list)
            .onAppear {
                guard list.projectKey.isEmpty else { return }
                if let saved = ShoppingListStore().load((store.activeProjectID ?? AppStore.looseWorkID).uuidString) { list = saved }
            }
            .onChange(of: list) { _, now in if !now.projectKey.isEmpty { try? ShoppingListStore().save(now) } }
    }
}

// MARK: - Новый товар

struct ShoppingNewItem {
    var name: String
    var unit: String
    var count: Double
    var price: Double?
    var stage: ShoppingStage?
}

/// Название — и готово: количество, цена и вид работ — по желанию.
struct ShoppingAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    let code: String?
    let onAdd: (ShoppingNewItem) -> Void
    @State private var name = ""
    @State private var unit = "шт"
    @State private var count = "1"
    @State private var price = ""
    @State private var stage: ShoppingStage?
    @FocusState private var focused: Bool

    private static let units = ["шт", "уп", "м²", "м", "кг", "л", "м³", "компл", "пара"]

    private var amount: Double? { CalculationEngine.parse(count).flatMap { $0 > 0 && $0 < 1e9 ? $0 : nil } }
    private var reason: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Напишите, что купить" }
        return amount == nil ? "Укажите количество" : nil
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Например: Грунтовка 10 л", text: $name).focused($focused).submitLabel(.done)
                    HStack(spacing: 8) {
                        Text("Сколько")
                        Spacer(minLength: 8)
                        TextField("1", text: $count).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                        Picker("Единица", selection: $unit) { ForEach(Self.units, id: \.self) { Text($0.tr).tag($0) } }.labelsHidden()
                    }
                    HStack {
                        Text("Цена за единицу")
                        Spacer(minLength: 8)
                        TextField("не знаю", text: $price).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                        Text(verbatim: CalculationEngine.currencySymbol).foregroundStyle(Theme.muted)
                    }
                    Picker("Для каких работ", selection: $stage) {
                        Text("Определить сам").tag(ShoppingStage?.none)
                        ForEach(ShoppingStage.allCases) { Text($0.title.tr).tag(ShoppingStage?.some($0)) }
                    }
                } footer: {
                    if let code { Text(verbatim: ShoppingBarcode.kind(code).tr + " · " + code + "\n" + "Запомним код — в следующий раз товар отметится сам.".tr) }
                }
            }
            .maketPinned { MoneySaveBar(title: code == nil ? "Добавить в список" : "Положить в корзину", icon: code == nil ? "plus" : "cart", reason: reason) { save() } }
            .pageTitle("Новый товар")
            .windowBar("Отмена") { dismiss() }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard reason == nil, let amount else { return }
        onAdd(ShoppingNewItem(name: name, unit: unit, count: amount, price: MoneyText.input(price).flatMap { $0 > 0 ? $0 : nil }, stage: stage))
        dismiss()
    }
}

// MARK: - Товар списка

/// Карточка товара: сколько, почём, где купить. Сохраняется только то, что поправили: пока карточка открыта, второй человек мог
/// отметить «куплено».
struct ShoppingItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    private let opened: ShoppingItem
    @State private var item: ShoppingItem
    let reserve: Double
    let origins: [String]
    /// «Нет в магазине — чем заменить»; nil — уже куплено.
    let swap: (() -> Void)?
    /// Правленый товар и каким он был, когда карточку открыли.
    let onSave: (ShoppingItem, ShoppingItem) -> Void
    let onDelete: () -> Void
    @State private var count: String
    @State private var planned: String
    @State private var actual: String

    init(item: ShoppingItem, reserve: Double, origins: [String], swap: (() -> Void)? = nil, onSave: @escaping (ShoppingItem, ShoppingItem) -> Void, onDelete: @escaping () -> Void) {
        opened = item
        _item = State(initialValue: item)
        self.reserve = reserve
        self.origins = origins
        self.swap = swap
        self.onSave = onSave
        self.onDelete = onDelete
        _count = State(initialValue: item.manualCount.map { ShoppingText.number($0) } ?? "")
        _planned = State(initialValue: MoneyText.field(item.plannedPrice ?? 0))
        _actual = State(initialValue: MoneyText.field(item.actualPrice ?? 0))
    }

    private var hasName: Bool { !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            MaketForm {
                main
                amounts
                prices
                shop
                Section("Заметка") { TextField("Цвет, размер, пожелания…", text: $item.note, axis: .vertical) }
                codes
                Section {
                    Button(role: .destructive) { onDelete(); dismiss() } label: { Label("Удалить из списка", systemImage: "trash").frame(minHeight: 44) }
                        .tint(Theme.danger)
                }
            }
            .maketPinned { MoneySaveBar(reason: hasName ? nil : "Впишите название") { save() } }
            .pageTitle("Товар")
            .windowBar("Отмена") { dismiss() }
        }
        .presentationDetents([.large])
    }

    private var main: some View {
        Section {
            TextField("Название", text: $item.name, axis: .vertical).font(.body.weight(.semibold))
            Picker("Состояние", selection: Binding(get: { item.status }, set: { setStatus($0) })) {
                ForEach(ShoppingStatus.allCases) { Text($0.title.tr).tag($0) }
            }
            Picker("Для каких работ", selection: $item.stage) {
                ForEach(ShoppingStage.allCases) { Text($0.title.tr).tag($0) }
            }
            if let swap { Button { swap() } label: { Label("Нет в магазине — чем заменить", systemImage: "arrow.left.arrow.right").frame(minHeight: 44) } }
            if opened.isBought {
                Stepper(value: Binding(get: { extra }, set: { item.leftover = Double($0) }), in: 0...max(0, Int(min(opened.boughtCount, ShoppingItem.countLimit)))) {
                    LabeledContent("Осталось лишних", value: "\(extra)")
                }
            }
        } footer: {
            if !origins.isEmpty { Text(String(format: "Из сметы: %@".tr, origins.joined(separator: ", "))) }
        }
    }

    private var amounts: some View {
        Section {
            HStack {
                Text("Купить")
                Spacer(minLength: 8)
                TextField(ShoppingText.number(autoCount), text: $count).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                Text(verbatim: unitWord).foregroundStyle(Theme.muted)
            }
            if let need = item.needText(reserve: reserve) { LabeledContent("По расчёту", value: need) }
            if let norm = item.norm, !norm.isEmpty { LabeledContent("Расход", value: norm) }
        } header: {
            Text("Количество")
        } footer: {
            // Вещи запаса не берут — и не пишем, что он есть.
            let reserved = item.reserveIncluded == true ? ShoppingClassifier.takesReserve(name: item.name, unit: item.unit) : reserve > 0 && item.takesListReserve
            Text(String(format: (reserved ? "Пусто — по расчёту: %@ (с запасом)." : "Пусто — по расчёту: %@.").tr, item.countText(autoCount)))
        }
    }

    private var prices: some View {
        Section {
            priceField("По смете", text: $planned)
            priceField("Сколько заплатили", text: $actual)
            if let total = previewTotal { LabeledContent("Итого", value: CalculationEngine.money(total)) }
        } header: {
            Text(String(format: "Цена %@".tr, item.perUnitText))
        } footer: {
            if let recorded = opened.lastRecordedAmount { Text(String(format: "Уже в «Потрачено»: %@".tr, CalculationEngine.money(recorded))) }
        }
    }

    /// «Где купить» и «Ссылка на товар» — двумя строками; магазин и артикул можно вписать.
    private var shop: some View {
        Section {
            NavigationLink { shops } label: {
                LabeledContent { Text(verbatim: item.storeName ?? "выбрать".tr).lineLimit(1) } label: { Label("Где купить", systemImage: "magnifyingglass") }
            }
            .frame(minHeight: 44)
            HStack(spacing: 8) {
                Label("Ссылка на товар", systemImage: "link").labelStyle(.titleAndIcon)
                TextField("вставьте", text: Binding(get: { item.productURL ?? "" }, set: { item.productURL = Self.clean($0) }))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 44)
            if let url = ShoppingWhereToBuySheet.webURL(item.productURL) {
                Link(destination: url) { Label("Открыть товар", systemImage: "arrow.up.right.square").frame(minHeight: 44) }
            }
            TextField("Магазин", text: Binding(get: { item.storeName ?? "" }, set: { item.storeName = Self.clean($0) }))
            TextField("Артикул", text: Binding(get: { item.article ?? "" }, set: { item.article = Self.clean($0) }))
        } header: {
            Text("Магазин")
        }
    }

    private var shops: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StoreSearchLinksList(query: item.searchQuery, chosen: item.storeName) { link in
                    item.storeName = item.storeName == link.title ? nil : link.title
                }
                Text("Поиск откроется на сайте магазина — цены и наличие смотрите там").captionStyle()
            }
            .padding(20).readableWidth()
        }
        .screenBackground()
        .pageTitle("Где купить")
    }

    @ViewBuilder private var codes: some View {
        if !item.barcodes.isEmpty {
            Section {
                ForEach(item.barcodes, id: \.self) { code in
                    HStack {
                        Text(verbatim: code).monospacedDigit()
                        Spacer(minLength: 8)
                        Button { item.barcodes.removeAll { $0 == code } } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Забыть код"))
                    }
                }
            } header: {
                Text("Штрихкоды")
            } footer: {
                Text("Скан этого кода сам положит товар в корзину.")
            }
        }
    }

    private static func clean(_ text: String) -> String? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    private static func trimmed(_ text: String?) -> String? {
        let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.isEmpty ? nil : clean
    }

    /// Сколько лишних: вписал человек, а нет — то же, что список предлагает вернуть.
    private var extra: Int { Int(min(item.leftover ?? Leftover.list([opened], reserve: reserve).first?.count ?? 0, ShoppingItem.countLimit)) }

    private var autoCount: Double {
        var copy = item
        copy.manualCount = nil
        return copy.buyCount(reserve: reserve)
    }

    private var unitWord: String {
        if let package = item.package { return package.kind.title.trUnit(manualOrAuto) }
        return item.fixedPacks != nil ? "уп".tr : item.unit.trUnit(manualOrAuto)
    }

    private var previewTotal: Double? {
        guard let price = MoneyText.input(actual) ?? MoneyText.input(planned), price > 0 else { return nil }
        let count = item.isBought && item.boughtCount > 0 ? item.boughtCount : manualOrAuto
        return price * count
    }

    private func priceField(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title.tr)
            Spacer(minLength: 8)
            TextField("не указана", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 140)
            Text(verbatim: CalculationEngine.currencySymbol).foregroundStyle(Theme.muted)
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

    private var manualOrAuto: Double { CalculationEngine.parse(count).flatMap { $0 > 0 && $0 < ShoppingItem.countLimit ? $0 : nil } ?? autoCount }

    private func save() {
        guard hasName else { return }
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.storeName = Self.trimmed(item.storeName)
        item.article = Self.trimmed(item.article)
        item.productURL = Self.trimmed(item.productURL)
        let typed = CalculationEngine.parse(count).flatMap { $0 >= 0 && $0 < ShoppingItem.countLimit ? $0 : nil }
        let recount = typed != opened.manualCount
        item.manualCount = typed
        item.plannedPrice = price(planned, was: opened.plannedPrice)
        item.actualPrice = price(actual, was: opened.actualPrice)
        // Купленное количество меняется вместе с вписанным; его не трогали — остаётся тем, что купили.
        if item.isBought, recount || item.boughtCount <= 0 { item.boughtCount = manualOrAuto }
        onSave(item, opened)
        Haptics.success()
        dismiss()
    }

    /// Поле не трогали — цена та же, до последней копейки; нечитаемое не стирает то, что было.
    private func price(_ text: String, was: Double?) -> Double? {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        if text == MoneyText.field(was ?? 0) { return was }
        return MoneyText.input(text).flatMap { $0 > 0 ? $0 : nil } ?? was
    }
}

private extension ShoppingItem {
    /// Сколько этого товара уже записано в «Потрачено».
    var lastRecordedAmount: Double? {
        let sum = allRecorded.reduce(0) { $0 + $1.amount }
        return sum >= 1 ? sum : nil
    }
}

// MARK: - Напоминание

/// «Напомнить купить»: готовые дни и свой. Стоит напоминание — здесь же его убирают.
struct ShoppingReminderSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let isSet: Bool
    /// nil — убрать напоминание.
    let onSave: (Date?) -> Void
    @State private var date: Date

    init(initial: Date?, onSave: @escaping (Date?) -> Void) {
        self.onSave = onSave
        let ahead = initial.flatMap { $0 > Date() ? $0 : nil }
        isSet = ahead != nil
        _date = State(initialValue: ahead ?? Self.preset(daysAhead: 1, hour: 9))
    }

    /// Ближайший день через `daysAhead` дней в `hour`:00 (сегодня уже поздно — завтра).
    static func preset(daysAhead: Int, hour: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: daysAhead, to: Date()) ?? Date()
        let result = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return result > Date() ? result : calendar.date(byAdding: .day, value: 1, to: result) ?? result
    }

    static func saturday() -> Date {
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 10, minute: 0, weekday: 7), matchingPolicy: .nextTime)
        return next ?? preset(daysAhead: 2, hour: 10)
    }

    var body: some View {
        MaketFitSheet(guess: 620) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Напомнить купить")
                ContractFlow {
                    if Calendar.current.isDateInToday(Self.preset(daysAhead: 0, hour: 18)) { quick("Сегодня вечером", Self.preset(daysAhead: 0, hour: 18)) }
                    quick("Завтра утром", Self.preset(daysAhead: 1, hour: 9))
                    quick("В субботу", Self.saturday())
                }
                DatePicker("Когда", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                    .padding(12)
                    .softCard()
                PrimaryButton(title: "Напомнить", icon: "bell") { onSave(date); dismiss() }
                if isSet {
                    Button { onSave(nil); dismiss() } label: {
                        Text("Убрать напоминание").font(.body.weight(.semibold)).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func quick(_ title: String, _ value: Date) -> some View {
        ContractChip(title, selected: abs(date.timeIntervalSince(value)) < 60) { date = value }
    }
}
