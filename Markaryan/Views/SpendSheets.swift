import SwiftUI

// MARK: - Окна «На что ушло»: статья, трата, «Мой бюджет»
// Одна жёлтая кнопка внизу, причина — над ней; удалить видно сразу, а не за свайпом.

enum SpendSheet: Identifiable {
    /// Новая трата; `article` — нажали «Трата» у этой статьи.
    case new(article: String?)
    case spend(SpendLine)
    case article(String)
    case limit

    var id: String {
        switch self {
        case .new(let article): return "new-" + (article ?? "")
        case .spend(let line): return "spend-" + line.record.itemID + line.id
        case .article(let id): return "article-" + id
        case .limit: return "limit"
        }
    }
}

struct SpendSheetView: View {
    let sheet: SpendSheet

    var body: some View {
        if case .limit = sheet {
            BudgetLimitSheet()
        } else {
            NavigationStack { content }.presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .new(let article): SpendForm(line: nil, article: article)
        case .spend(let line): SpendForm(line: line, article: line.record.itemID)
        case .article(let id): ArticleForm(id: id)
        case .limit: EmptyView()
        }
    }
}

// MARK: - Трата

/// Одно окно на запись и правку: сумма крупно, на что, кому, когда и статья кнопками. Строку «внесено раньше одной суммой»
/// не правят — из неё выделяют трату: сумма статьи при этом прежняя.
struct SpendForm: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    /// nil — новая трата.
    private let line: SpendLine?
    /// Окно закроет само себя; внутри окна статьи — вернётся к ней.
    @State private var sum: String
    @State private var what: String
    @State private var payee: String
    @State private var payer: String
    @State private var date: Date?
    @State private var article: String?
    @State private var asksDelete = false
    @State private var attaching = false
    @FocusState private var focus: Field?

    private enum Field { case what, payee }

    /// `payee` — кому, когда это уже известно: «Заплатить» в карточке мастера.
    init(line: SpendLine?, article: String?, payee: String = "") {
        self.line = line
        let record = line?.record
        let isRest = line?.origin == .rest
        _sum = State(initialValue: isRest ? "" : MoneyText.field(abs(record?.amount ?? 0)))
        _what = State(initialValue: record?.what ?? "")
        _payee = State(initialValue: record?.payee ?? payee)
        _payer = State(initialValue: record.map { $0.payer == MemberName.answer ? "" : $0.payer } ?? "")
        _date = State(initialValue: line == nil || isRest ? Date() : record?.date)
        _article = State(initialValue: article)
    }

    private var isRest: Bool { line?.origin == .rest }
    /// Сумму статьи поправили после записей: выделять из минуса нечего — только убрать.
    private var isFix: Bool { isRest && (line?.record.amount ?? 0) < 0 }
    private var isRefund: Bool { !isRest && (line?.record.amount ?? 0) < 0 }

    private var title: String {
        if isFix { return "Поправка суммы" }
        if isRest { return "Выделить трату" }
        return line == nil ? "Записать трату" : "Изменить трату"
    }

    private var amount: Double? { MoneyText.input(sum).flatMap { $0 >= 1 ? $0 : nil } }
    private var reason: String? {
        if amount == nil { return "Впишите сумму" }
        return article == nil ? "Выберите статью" : nil
    }
    /// Начали вписывать новую трату: просьба голосом или уведомление окно не закроет.
    private var isDirty: Bool { line == nil && (!sum.isEmpty || !what.isEmpty || !payee.isEmpty) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isFix { fixNote } else { fields }
                if line != nil { receipt }
                if line != nil { deleteRow }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 30)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(PinnedWhen(on: !isFix) { MoneySaveBar(title: isRest ? "Выделить трату" : "Сохранить", reason: reason) { save() } })
        .screenBackground()
        .pageTitle(title.tr)
        .windowBar("Отмена") { dismiss() }
        .navigationBarBackButtonHidden()
        .holdsScreen(isDirty)
        .interactiveDismissDisabled(isDirty)
        .confirmationDialog("Удалить трату?", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Удалить трату", role: .destructive) { delete() }
        } message: {
            Text("Её сумма уйдёт из «Потрачено».")
        }
        .fullScreenCover(isPresented: $attaching, onDismiss: attached) {
            if let line { NavigationStack { ReceiptScreen(attach: line.record.purchaseID) } }
        }
    }

    // MARK: Поля

    @ViewBuilder private var fields: some View {
        if isRest {
            Text("Эта сумма внесена раньше без дат. Выделите из неё трату — общая сумма не изменится.").captionStyle()
            if let line { Text(verbatim: "Внесено раньше одной суммой".tr + ": " + CalculationEngine.money(line.record.amount)).font(.headline).foregroundStyle(Theme.ink) }
        }
        VStack(alignment: .leading, spacing: 0) {
            MoneySumField(text: $sum, isRefund: isRefund)
            if isRefund { Text("Возврат: сумма вычитается из статьи.").captionStyle().frame(maxWidth: .infinity).padding(.bottom, 8) }
            if line == nil, let amount, let twin = store.similarSpend(amount, date: date) {
                let name = [twin.what, twin.payee].first { !$0.isEmpty } ?? CalculationEngine.money(twin.total)
                Text(verbatim: String(format: "Такая сумма за этот день уже записана: %@. Другая покупка — записывайте.".tr, name))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            textRow("На что", "Например, плитка в ванную", $what, .what)
            textRow("Кому или магазин", "Например, Леруа Мерлен", $payee, .payee)
            dayRow.overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            PayerRow(payer: $payer)
        }
        .padding(.horizontal, 16).softCard()
        VStack(alignment: .leading, spacing: 10) {
            Text("Статья расходов").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            ArticleChips(selected: $article, suggested: suggested)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        if line == nil {
            MaketActionGroup {
                MaketActionRow(symbol: "doc.text.viewfinder", title: "Есть чек?", detail: "снимите его — сумму вписывать не придётся", clip: "receipt") {
                    dismiss()
                    open(.scanReceipt)
                }
            }
        }
    }

    /// Статья по словам «на что»: стоит первой, но не выбрана — решает человек.
    private var suggested: String? { store.ledger.article(for: what.isEmpty ? payee : what) }

    private func textRow(_ title: String, _ prompt: String, _ text: Binding<String>, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
            TextField(prompt.tr, text: text).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .focused($focus, equals: field).submitLabel(.done).onSubmit { focus = nil }
                .accessibilityLabel(Text(title.tr))
        }
        .padding(.vertical, 10).frame(minHeight: 64, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { focus = field }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    @ViewBuilder private var dayRow: some View {
        if let day = date {
            DatePicker("Когда", selection: Binding(get: { day }, set: { date = $0 }), in: ...Date(), displayedComponents: .date)
                .font(.body.weight(.semibold)).frame(minHeight: 56)
        } else {
            HStack {
                Text("Когда").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text("Без даты").font(.subheadline).foregroundStyle(Theme.muted)
                Button("Указать") { date = Date() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            .frame(minHeight: 56)
        }
    }

    private var fixNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: CalculationEngine.money(line?.record.amount ?? 0)).maketFont(34, .semibold, relativeTo: .largeTitle, digits: true).foregroundStyle(Theme.ink)
            Text("Сумму статьи уменьшили после записи трат. Удалите поправку — в «Потрачено» останется сумма самих трат.").captionStyle()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Чек

    /// Запись, как она лежит сейчас: чек могли приложить или удалить, пока окно открыто.
    private var stillThere: SpendRecord? { line.flatMap { line in line.origin == .record ? store.ledger.spend(line.record.id) : line.record } }

    /// Приложили чек: сумма, день и магазин теперь с него — «Сохранить» не должно вернуть прежние.
    private func attached() {
        guard let old = line?.record, let now = stillThere else { return dismiss() }
        guard now.receiptID != old.receiptID else { return }
        sum = MoneyText.field(abs(now.amount))
        date = now.date
        if what == old.what { what = now.what }
        if payee == old.payee { payee = now.payee }
    }

    @ViewBuilder private var receipt: some View {
        if let id = stillThere?.receiptID, let found = store.ledger.receipt(id) {
            NavigationLink { ReceiptPage(id: id) } label: {
                HStack(spacing: 12) {
                    ProjectPhotoByID(id: found.photoID, maxPixel: 300).frame(width: 52, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
                    Text("Чек").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: CalculationEngine.money(found.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                .padding(12).softCard()
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        } else if line?.origin == .record, !isRefund {
            MaketActionGroup {
                MaketActionRow(symbol: "doc.text.viewfinder", title: "Приложить чек", detail: "сумма станет точной, второй раз не запишется", clip: "receipt") { attaching = true }
            }
        }
    }

    private var deleteRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "trash", title: isRest ? "Удалить эту сумму" : "Удалить трату", detail: "сумма уйдёт из «Потрачено»", destructive: true, chevron: false) { asksDelete = true }
        }
    }

    // MARK: Действия

    private func save() {
        guard let amount, let article else { return }
        let text = what.trimmingCharacters(in: .whitespacesAndNewlines), who = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line, !isRest {
            var record = stillThere ?? line.record
            let was = record.amount
            record.itemID = article
            record.amount = isRefund ? -amount : amount
            record.what = text
            record.payee = who
            record.payer = store.payerName(payer)
            record.date = date
            // Сумму вписали руками: цены в списке закупки её больше не двигают.
            if abs(record.amount - was) >= 0.01, record.source == .shopping { record.source = .manual }
            store.changeMoney(undo: "Трата изменена") { $0.save(line, as: record) }
        } else {
            var record = SpendRecord(itemID: article, amount: amount, date: date, what: text, payee: who)
            record.payer = payer
            store.changeMoney(undo: "Трата записана") { book in
                if isRest { _ = book.carve(record) } else { _ = book.add(record) }
            }
        }
        Haptics.success()
        dismiss()
    }

    private func delete() {
        guard let line else { return }
        store.changeMoney(undo: "Трата удалена") { $0.delete(line) }
        dismiss()
    }
}

// MARK: - Статья

/// Название, план и «в расчёте»; под ними — её траты. План и факт больше не правят двумя полями рядом: потраченное складывается
/// из записей.
struct ArticleForm: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var title = ""
    @State private var plan = ""
    @State private var included = true
    @State private var loaded = false
    @State private var asksDelete = false
    @State private var moving = false
    @State private var editing: SpendLine?
    @State private var adding = false

    var body: some View {
        if let item = store.ledger.item(id) {
            form(item)
        } else {
            MaketEmptyState(symbol: "trash", title: "Статья удалена", page: true)
        }
    }

    private func form(_ item: ProjectBudgetItem) -> some View {
        let lines = store.ledger.lines(id)
        return MaketForm {
            Section {
                LabeledContent("Название") { TextField("Например, кухня", text: $title).multilineTextAlignment(.trailing) }
                LabeledContent("План") {
                    HStack(spacing: 4) {
                        TextField("не указан", text: $plan).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                        Text(verbatim: CalculationEngine.currencySymbol).foregroundStyle(Theme.muted)
                    }
                }
                Toggle("Учитывать в расчёте", isOn: $included)
            } footer: {
                if !included { Text("Статья не войдёт ни в план, ни в «Потрачено».") }
            }
            Section {
                ForEach(lines) { line in
                    SpendRowButton(line: line, separator: false) { editing = line }
                }
                Button { adding = true } label: { Label("Записать трату", systemImage: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44) }
            } header: {
                Text(verbatim: "Потрачено".tr + " " + CalculationEngine.money(item.actual))
            }
            Section {
                Button(role: .destructive) { lines.isEmpty ? remove(to: nil) : (asksDelete = true) } label: {
                    Label("Удалить статью", systemImage: "trash").frame(minHeight: 44)
                }
                .tint(Theme.danger)
            }
        }
        .maketPinned { MoneySaveBar(reason: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Впишите название" : nil) { save() } }
        .pageTitle(item.displayTitle)
        .windowBar("Отмена") { dismiss() }
        .onAppear { load(item) }
        .navigationDestination(item: $editing) { SpendForm(line: $0, article: $0.record.itemID) }
        .navigationDestination(isPresented: $adding) { SpendForm(line: nil, article: id) }
        .navigationDestination(isPresented: $moving) { targets }
        .confirmationDialog("Удалить статью?", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Перенести траты в другую статью") { moving = true }
            Button("Удалить вместе с тратами", role: .destructive) { remove(to: nil) }
        } message: {
            Text(verbatim: "Потрачено".tr + ": " + CalculationEngine.money(item.actual))
        }
    }

    private var targets: some View {
        MaketList {
            Section {
                ForEach(store.budgetItems.filter { $0.id != id && !$0.isPayment }) { item in
                    Button { remove(to: item.id) } label: {
                        PriceRow(item.displayTitle, text: CalculationEngine.money(item.actual), separator: false)
                    }
                }
            } footer: {
                Text("Статья удалится, а её траты перейдут в выбранную.")
            }
        }
        .pageTitle("Куда перенести")
    }

    private func load(_ item: ProjectBudgetItem) {
        guard !loaded else { return }
        loaded = true
        title = item.displayTitle
        plan = MoneyText.field(item.planned)
        included = item.included
    }

    private func save() {
        guard let item = store.ledger.item(id) else { return dismiss() }
        // Готовую статью показываем переводом: не тронули — в объекте остаётся её русское имя.
        let name = title == item.displayTitle ? nil : title
        let typed = plan.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : MoneyText.input(plan)
        store.changeMoney(undo: "Статья изменена") { $0.updateItem(id, title: name, planned: typed, included: included) }
        Haptics.success()
        dismiss()
    }

    private func remove(to target: String?) {
        store.changeMoney(undo: "Статья удалена") { $0.removeItem(id, moveTo: target) }
        dismiss()
        if target != nil { moving = false }
    }
}

// MARK: - «Мой бюджет»

struct BudgetLimitSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var typing: Bool

    private var limit: Double { store.budgetLimit(for: store.activeProjectID) }
    private var value: Double? { MoneyText.input(text).flatMap { $0 >= 1 ? $0 : nil } }

    var body: some View {
        MaketFitSheet(guess: 380) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Мой бюджет")
                MoneySumField(text: $text, label: "Мой бюджет").focused($typing)
                if planned > 0 { slider }
                Text(verbatim: verdict).font(.subheadline).foregroundStyle(isShort ? Theme.danger : Theme.muted).fixedSize(horizontal: false, vertical: true)
                MoneySaveBar(reason: value == nil ? "Впишите сумму" : nil) { save(value ?? 0) }
                if limit > 0 {
                    Button { save(0) } label: {
                        Text("Убрать бюджет").font(.body.weight(.semibold)).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        // Смета есть — сначала ползунок, а не клавиатура.
        .onAppear { text = MoneyText.field(limit > 0 ? limit : planned); typing = planned <= 0 }
    }

    /// Смета известна — бюджет можно вести пальцем: от половины сметы до двух.
    private var planned: Double { store.moneyGauge.planned }
    private var isShort: Bool { planned > 0 && (value ?? planned) < planned }

    private var slider: some View {
        Slider(value: Binding(get: { min(max(value ?? planned, planned * 0.5), planned * 2) }, set: { text = MoneyText.field(($0 / 10_000).rounded() * 10_000); typing = false }),
               in: planned * 0.5...planned * 2)
            .tint(Theme.fill).accessibilityLabel(Text("Мой бюджет"))
    }

    /// Хватит ли против сметы; сметы нет — зачем бюджет.
    private var verdict: String {
        guard planned > 0, let value else { return "Сравним с ним траты и смету. Сумму можно менять когда угодно.".tr }
        let left = value - planned
        if abs(left) < 1 { return "Ровно по смете: запаса нет.".tr }
        return String(format: (left > 0 ? "Хватит: запас %@ сверх сметы." : "Не хватит %@: смета дороже.").tr, MoneyText.short(abs(left)))
    }

    private func save(_ sum: Double) {
        let object = store.activeProjectID, before = limit
        withAnimation(.snappy) { store.setBudgetLimit(sum, for: object) }
        Haptics.success()
        dismiss()
        if sum <= 0 { UndoCenter.shared.deleted("Бюджет убран".tr) { store.setBudgetLimit(before, for: object) } }
    }
}
