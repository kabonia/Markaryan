import SwiftUI

// MARK: - «На что ушло»: сколько потрачено, статьи расходов и сами траты
// Сверху круг: сумма и самые большие статьи; под ним план, остаток и «Мой бюджет», ниже траты по дням и все статьи.
// Окна статьи, траты и бюджета — SpendSheets.swift, счёт — Core/MoneyLedger.swift.

struct SpendingView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var sheet: SpendSheet?
    @State private var showsAll = false
    @State private var naming = false
    @State private var newTitle = ""
    @State private var newPlan = ""
    @State private var file: SharedFile?
    @State private var fileFailed = false

    private static let short = 5

    var body: some View {
        let book = store.ledger
        MoneyPage("На что ушло", subtitle: store.projectDisplayName) { menu } content: {
            top(book)
            plan
            rooms(book)
            recent(book)
            articles(book)
            BudgetLiveActivityToggle()
            watchers
        }
        .maketPinned { PrimaryButton(title: "Записать трату", icon: "plus") { sheet = .new(article: nil) } }
        .sheet(item: $sheet) { SpendSheetView(sheet: $0) }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .alert("Новая статья", isPresented: $naming) {
            TextField("Например, кухня", text: $newTitle)
            TextField("План".tr + ", " + CalculationEngine.currencySymbol, text: $newPlan).keyboardType(.numberPad)
            Button("Добавить") { addArticle() }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Не удалось сохранить файл. Попробуйте ещё раз.", isPresented: $fileFailed) { Button("Понятно", role: .cancel) {} }
    }

    // MARK: Ещё

    @ViewBuilder private var menu: some View {
        ShareLink(item: store.spendReport) { Label("Отправить текстом", systemImage: "square.and.arrow.up") }
        Button { sendTable() } label: { Label("Отправить таблицей", systemImage: "tablecells") }
        Button { startArticle() } label: { Label("Добавить статью", systemImage: "folder.badge.plus") }
        Button { sheet = .limit } label: { Label("Мой бюджет", systemImage: "wallet.pass") }
    }

    private func sendTable() {
        let name = "На что ушло".tr + " — " + store.projectDisplayName
        if let url = SpendTableFile.write(store.spendTable, name: name) { file = SharedFile(url: url) } else { fileFailed = true }
    }

    /// Круг по статьям; трат ещё нет — просто «Потрачено 0».
    @ViewBuilder private func top(_ book: MoneyLedger) -> some View {
        let shares = book.shares(), gauge = store.moneyGauge
        if shares.isEmpty {
            MoneyGaugeCard(gauge: gauge)
        } else {
            MoneyDonut(spent: gauge.spent, shares: shares)
            if let text = store.moneyForecast.text ?? gauge.verdictText { Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(gauge.left < 0 || store.moneyForecast.isShort ? Theme.danger : Theme.accent) }
        }
    }

    /// Сколько куплено в каждую комнату: чеки раскладываются сами, и это видно без таблиц.
    @ViewBuilder private func rooms(_ book: MoneyLedger) -> some View {
        let sums = ReceiptSort.rooms(book.money.receipts.filter { book.recorded($0).amount != 0 })
        let known = store.floorPlans.compactMap { plan in sums[plan.id].map { (id: plan.id, name: plan.name, sum: $0) } }.sorted { $0.sum > $1.sum }
        if !known.isEmpty {
            SectionHeader("По комнатам").padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(known, id: \.id) { room in
                    PriceRow(room.name, detail: "", text: CalculationEngine.money(room.sum), separator: room.id != known.last?.id)
                }
            }
            .padding(.horizontal, 16).softCard()
        }
    }

    // MARK: План, остаток, бюджет

    private var plan: some View {
        let gauge = store.moneyGauge
        return VStack(spacing: 0) {
            row("План", gauge.planned > 0 ? CalculationEngine.money(gauge.planned) : "не указан".tr)
            if gauge.cap > 0 {
                row(gauge.left < 0 ? "Перерасход" : "Осталось", CalculationEngine.money(abs(gauge.left)), isBad: gauge.left < 0)
            }
            Button { Haptics.tap(); sheet = .limit } label: {
                limitRow(gauge.limit).frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(.horizontal, 16).padding(.vertical, 2)
        .softCard()
    }

    private func row(_ title: String, _ value: String, isBad: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            amount(value, isBad: isBad)
        }
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// Сумма и «Изменить» не помещаются рядом с названием (крупный шрифт, узкий экран) — встают под ним, а не рвутся.
    private func limitRow(_ limit: Double) -> some View {
        let name = Text("Мой бюджет").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        let link = Text(limit > 0 ? "Изменить" : "Указать").font(.subheadline.weight(.semibold)).maketWordLink().fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                Spacer(minLength: 8)
                if limit > 0 { amount(CalculationEngine.money(limit)) }
                link
            }
            VStack(alignment: .leading, spacing: 4) {
                name
                HStack(spacing: 8) {
                    if limit > 0 { amount(CalculationEngine.money(limit)) }
                    Spacer(minLength: 8)
                    link
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func amount(_ text: String, isBad: Bool = false) -> some View {
        Text(verbatim: text).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(isBad ? Theme.danger : Theme.ink)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    // MARK: Статьи

    @ViewBuilder private func articles(_ book: MoneyLedger) -> some View {
        let on = book.items.filter(\.included), off = book.items.filter { !$0.included }
        SectionHeader("Статьи расходов", actionTitle: "Добавить") { startArticle() }.padding(.top, 6)
        if book.items.isEmpty {
            MaketEmptyState(clip: "smeta", title: "Статей пока нет", text: "Статья — это «Плитка», «Электрика», «Мебель»: по ним видно, на что уходят деньги.",
                            button: nil)
        } else {
            VStack(spacing: 0) {
                ForEach(on) { articleRow($0) }
                ForEach(off) { offRow($0) }
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 2)
            .softCard()
        }
    }

    private func articleRow(_ item: ProjectBudgetItem) -> some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); openArticle(item) } label: { articleFace(item) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            if !item.isPayment {
                Button { Haptics.tap(); sheet = .new(article: item.id) } label: {
                    Label("Трата", systemImage: "plus").labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                        .padding(.horizontal, 12).frame(minHeight: 44).quietPlate()
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(verbatim: "Трата".tr + ", " + item.displayTitle))
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func articleFace(_ item: ProjectBudgetItem) -> some View {
        let over = item.overspent
        return VStack(alignment: .leading, spacing: 5) {
            Text(item.displayTitle).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(item.amountsText).font(.subheadline).monospacedDigit().foregroundStyle(over > 0 ? Theme.danger : Theme.muted)
            if item.planned > 0 { MaketRuler(progress: item.actual / item.planned, marks: 5, minor: 4, over: over > 0, height: 14).accessibilityHidden(true) }
            if over > 0 {
                Text(String(format: "Перерасход %@".tr, CalculationEngine.money(over))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
            }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Выключенная статья в сумму не входит — внизу и серым.
    private func offRow(_ item: ProjectBudgetItem) -> some View {
        Button { Haptics.tap(); openArticle(item) } label: {
            HStack(spacing: 8) {
                Text(item.displayTitle).font(.body.weight(.semibold))
                Spacer(minLength: 8)
                Text("не в расчёте").font(.subheadline)
            }
            .foregroundStyle(Theme.faint)
            .frame(minHeight: 48).padding(.trailing, 6).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func openArticle(_ item: ProjectBudgetItem) {
        if let stage = item.stageID, store.paymentStages.contains(where: { $0.id == stage }) { open(.payment(stage)) } else { sheet = .article(item.id) }
    }

    // MARK: Траты

    @ViewBuilder private func recent(_ book: MoneyLedger) -> some View {
        let rows = book.rows()
        if rows.isEmpty {
            SectionHeader("Последние траты").padding(.top, 6)
            MaketEmptyState(clip: "receipt", title: "Трат пока нет", text: "Запишите первую — или снимите чек, сумма запишется сама.", button: nil)
            MaketActionGroup { PlaceRow(.scanReceipt, "doc.text.viewfinder", "Снять чек", "с QR‑кодом — бесплатно", clip: "receipt", last: true) }
        } else {
            let shown = showsAll ? rows : Array(rows.prefix(Self.short))
            ForEach(MoneyLedger.days(shown)) { day in
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: title(day.date)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: CalculationEngine.money(day.total)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(day.rows) { row in
                            SpendRowButton(line: row.line, article: row.item.displayTitle, separator: row.id != day.rows.last?.id) { openSpend(row.line) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 2)
                    .softCard()
                }
                .padding(.top, 6)
            }
            if rows.count > shown.count {
                MaketLink(String(format: "Все траты: %lld".tr, rows.count)) { withAnimation(.snappy) { showsAll = true } }.frame(maxWidth: .infinity, minHeight: 48)
            }
        }
    }

    /// «Сегодня», «Вчера», «22 декабря».
    private func title(_ day: Date?) -> String {
        guard let day else { return "Без даты".tr }
        if Calendar.current.isDateInToday(day) { return "Сегодня".tr }
        if Calendar.current.isDateInYesterday(day) { return "Вчера".tr }
        return day.formatted(.dateTime.day().month(.wide))
    }

    private func openSpend(_ line: SpendLine) {
        if let stage = store.openStage(of: line) { open(.payment(stage)) } else { sheet = .spend(line) }
    }

    // MARK: Кто видит суммы

    @ViewBuilder private var watchers: some View {
        if let id = store.activeProjectID, ObjectSync.code(id) != nil {
            MaketActionGroup { WhoSeesRow(object: id) { open(.whoSees) } }
            Text("Суммы видят все, кто открыл объект по коду.").captionStyle()
        } else {
            Text("Суммы хранятся на этом iPhone.").captionStyle()
        }
    }

    // MARK: Новая статья

    private func startArticle() {
        newTitle = ""
        newPlan = ""
        naming = true
    }

    private func addArticle() {
        let title = newTitle, plan = MoneyText.input(newPlan) ?? 0
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.changeMoney(undo: "Статья добавлена") { $0.addItem(title, planned: plan) }
        Haptics.success()
    }
}

extension AppStore {
    /// Платёж по договору, частью которого стала трата: сумму меняют в нём. nil — обычная трата или графика уже нет.
    func openStage(of line: SpendLine) -> UUID? {
        guard let id = line.record.stageID, paymentStages.contains(where: { $0.id == id }) else { return nil }
        return id
    }
}

/// Строка траты: на что, «22 дек. · Леруа · чек», справа — сумма.
struct SpendRowButton: View {
    let line: SpendLine
    /// Статья — в общем списке; внутри статьи её не повторяем.
    var article = ""
    var separator = true
    let action: () -> Void

    var body: some View {
        let detail = [line.subtitle, article].filter { !$0.isEmpty }.joined(separator: " · ")
        Button { Haptics.tap(); action() } label: {
            PriceRow(line.title, detail: detail, text: CalculationEngine.money(line.record.amount), chevron: true, separator: separator)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Таблица трат файлом: точка с запятой и метка кодировки — Excel и Numbers открывают сразу колонками.
enum SpendTableFile {
    static func write(_ rows: [[String]], name: String) -> URL? {
        let text = rows.map { row in row.map(field).joined(separator: ";") }.joined(separator: "\r\n")
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe + ".csv")
        guard (try? ("\u{FEFF}" + text).write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url
    }

    /// Кавычки и знаки в начале, которые Excel принял бы за формулу.
    private static func field(_ text: String) -> String {
        let isNumber = Double(text.replacingOccurrences(of: ",", with: ".")) != nil
        let clean = !isNumber && ["=", "+", "-", "@"].contains(text.prefix(1)) ? "'" + text : text
        guard clean.contains(where: { ";\"\n\r".contains($0) }) else { return clean }
        return "\"" + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
