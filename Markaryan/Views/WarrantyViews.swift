import SwiftUI

// MARK: - «Гарантии»: сколько осталось и что делать, если сломалось

struct WarrantiesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var editing: Warranty?
    @State private var broken: Warranty?

    var body: some View {
        let list = Warranty.sorted(store.objectWorks.warranties)
        MoneyPage("Гарантии", subtitle: store.projectDisplayName) {
            if list.isEmpty {
                MaketEmptyState(clip: "archive", title: "Гарантий пока нет",
                                text: "Запишите технику, сантехнику и работу мастера: напомним срок, а чек будет под рукой.", button: "Добавить вещь", icon: "plus") { editing = fresh }
            } else {
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        row(item)
                        if item.id != list.last?.id { MWDivider() }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4).softCard()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сломалось?").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Нажмите на вещь — соберём письмо магазину с датой покупки и чеком").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .modifier(PinnedBar(shown: !list.isEmpty) { PrimaryButton(title: "Добавить вещь", icon: "plus") { editing = fresh } })
        .sheet(item: $editing) { WarrantyForm(item: $0) }
        .sheet(item: $broken) { WarrantySheet(item: $0) { item in later { editing = item } } }
    }

    private var fresh: Warranty { Warranty(title: "", start: Date(), months: 24) }

    private func later(_ action: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            action()
        }
    }

    private func row(_ item: Warranty) -> some View {
        let tint: Color = item.daysLeft() < 0 ? Theme.muted : item.isSoon() ? Theme.danger : Theme.accent
        return Button { Haptics.tap(); broken = item } label: {
            HStack(spacing: 14) {
                Circle().stroke(Theme.track, lineWidth: 4)
                    .overlay { Circle().trim(from: 0, to: item.share()).stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)) }
                    .frame(width: 26, height: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: [WarrantyWords.left(item), item.seller].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(item.isSoon() ? Theme.danger : Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
            .frame(minHeight: 64).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
    }
}

enum WarrantyWords {
    /// «ещё 2 года», «ещё 3 месяца», «кончилась 5 мая».
    static func left(_ item: Warranty) -> String {
        switch item.left() {
        case .years(let n): return form(n, "ещё %lld год", "ещё %lld года", "ещё %lld лет")
        case .months(let n): return form(n, "ещё %lld месяц", "ещё %lld месяца", "ещё %lld месяцев")
        case .days(let n): return n == 0 ? "последний день".tr : form(n, "ещё %lld день", "ещё %lld дня", "ещё %lld дней")
        case .over: return String(format: "кончилась %@".tr, item.end().moneyDay)
        }
    }

    static func term(_ months: Int) -> String {
        months % 12 == 0 ? form(months / 12, "%lld год", "%lld года", "%lld лет") : form(months, "%lld месяц", "%lld месяца", "%lld месяцев")
    }

    private static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        String(format: AppLanguage.isRussian ? AmountWords.plural(n, one, few, many) : (n == 1 ? one : many).tr, n)
    }

    /// Письмо продавцу: что, когда и по какому чеку купили. Что случилось, допишет человек.
    static func claim(_ item: Warranty, receipt: ReceiptRecord?) -> String {
        let day = item.start.formatted(date: .long, time: .omitted)
        var lines = ["Здравствуйте!".tr, String(format: "%@ — %@. Гарантия до %@.".tr, item.title, day, item.end().formatted(date: .long, time: .omitted))]
        if let receipt {
            var number = String(format: "Чек на %@".tr, CalculationEngine.money(receipt.total))
            if !receipt.fd.isEmpty { number += ", " + "ФД".tr + " " + receipt.fd }
            lines.append(number + ".")
        }
        lines.append("Не работает: ".tr)
        lines.append("Подскажите, как передать вещь на ремонт или замену по гарантии.".tr)
        return lines.joined(separator: "\n")
    }
}

/// Вещь: срок, чек и письмо магазину.
private struct WarrantySheet: View {
    let item: Warranty
    let edit: (Warranty) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open

    var body: some View {
        let receipt = item.receiptID.flatMap { store.ledger.receipt($0) }
        MaketFitSheet(guess: 420) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: item.title, note: WarrantyWords.left(item), lines: 2)
                if let receipt {
                    ProjectPhotoByID(id: receipt.photoID, maxPixel: 900).frame(height: 190).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).accessibilityLabel(Text("Чек"))
                }
                MaketActionGroup {
                    ShareLink(item: WarrantyWords.claim(item, receipt: receipt)) {
                        MaketActionRowLabel(symbol: "envelope", title: "Сломалось — написать", detail: item.seller.isEmpty ? "письмо с датой и чеком".tr : item.seller, separator: true)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    MaketActionRow(symbol: "pencil", title: "Изменить", detail: "до \(item.end().formatted(date: .abbreviated, time: .omitted))", separator: true) { dismiss(); edit(item) }
                    MaketActionRow(symbol: "trash", title: "Удалить", destructive: true, chevron: false) { remove() }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func remove() {
        let store = self.store, item = self.item, object = store.activeProjectID
        store.updateWorks { $0.warranties.removeAll { $0.id == item.id } }
        dismiss()
        UndoCenter.shared.offer("Гарантия удалена".tr) {
            guard store.activeProjectID == object else { return }
            store.updateWorks { book in if !book.warranties.contains(where: { $0.id == item.id }) { book.warranties.append(item) } }
        }
    }
}

/// Новая вещь или правка: название, продавец, день покупки, срок и чек.
private struct WarrantyForm: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var item: Warranty
    private let start: Warranty

    init(item: Warranty) {
        _item = State(initialValue: item)
        start = item
    }

    private var isNew: Bool { !store.objectWorks.warranties.contains { $0.id == item.id } }
    private var clean: String { item.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Например, смеситель", text: $item.title).font(.headline)
                    TextField("Магазин или мастер", text: $item.seller)
                }
                Section("Срок") {
                    DatePicker("Купили", selection: $item.start, in: ...Date(), displayedComponents: .date)
                    Stepper(value: $item.months, in: 1...300, step: item.months >= 12 ? 12 : 1) {
                        LabeledContent("Гарантия") { Text(verbatim: WarrantyWords.term(item.months)).monospacedDigit() }
                    }
                    MWChips(selection: $item.months, items: [6, 12, 24, 36, 60].map { ($0, WarrantyWords.term($0)) })
                }
                if !store.receiptRows.isEmpty {
                    Section {
                        Picker("Чек", selection: $item.receiptID) {
                            Text("Без чека").tag(UUID?.none)
                            ForEach(store.receiptRows) { row in Text(verbatim: row.title + " · " + CalculationEngine.money(row.receipt.total)).tag(UUID?.some(row.id)) }
                        }
                    } footer: {
                        Text("Чек покажете на кассе прямо с телефона.")
                    }
                }
            }
            .maketPinned { MoneySaveBar(reason: clean.isEmpty ? "Напишите, на что гарантия" : nil) { save() } }
            .pageTitle(isNew ? "Новая гарантия" : "Гарантия")
            .windowBar("Отмена") { dismiss() }
        }
        .interactiveDismissDisabled(item != start)
        .onChange(of: item.receiptID) { _, id in
            // Чек знает магазин и день — вписывать их второй раз не нужно.
            guard let receipt = id.flatMap({ store.ledger.receipt($0) }) else { return }
            if item.seller.isEmpty { item.seller = receipt.storeName }
            if let day = receipt.date { item.start = day }
        }
    }

    private func save() {
        var next = item
        next.title = clean
        next.seller = item.seller.trimmingCharacters(in: .whitespacesAndNewlines)
        store.updateWorks { book in
            if let index = book.warranties.firstIndex(where: { $0.id == next.id }) { book.warranties[index] = next } else { book.warranties.append(next) }
        }
        Haptics.success()
        dismiss()
    }
}

// MARK: - «Вернуть лишнее»

struct LeftoversSheet: View {
    let list: [Leftover]
    /// «Вернул» и «Оставлю себе»; nil — только посмотреть.
    var giveBack: ((Leftover) -> Void)? = nil
    var keep: ((Leftover) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// Уже вернули или оставили — из окна уходят сразу.
    @State private var gone: Set<UUID> = []

    var body: some View {
        let list = self.list.filter { !gone.contains($0.id) }
        let total = Leftover.total(list)
        MaketFitSheet(guess: 460) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Вернуть лишнее")
                if total > 0 {
                    VStack(spacing: 2) {
                        Text(verbatim: CalculationEngine.money(total)).maketFont(46, .light, relativeTo: .largeTitle, digits: true).tracking(-2).foregroundStyle(Theme.ink)
                        Text("вернут магазины, если успеть").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.name.tr + ", " + item.text).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text(verbatim: note(item)).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let money = item.money { Text(verbatim: CalculationEngine.money(money)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.success) }
                        }
                        .padding(.top, 12).padding(.bottom, giveBack == nil ? 12 : 6)
                        .accessibilityElement(children: .combine)
                        if let giveBack, let keep {
                            MaketButtonRow {
                                MaketButton(title: "Вернул", icon: "arrow.uturn.backward") { giveBack(item); leave(item, list) }
                                MaketButton(title: "Оставлю себе", primary: false) { keep(item); leave(item, list) }
                            }
                            .padding(.bottom, 12)
                        }
                        if item.id != list.last?.id { MWDivider() }
                    }
                }
                .padding(.horizontal, 14).softCard()
                MWNote(text: "Купили больше, чем вышло по расчёту. Возвращают целые упаковки с чеком: обычно 14 дней, в крупных магазинах дольше. Правила спросите в магазине. Напомним за три дня до срока.")
                PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func leave(_ item: Leftover, _ list: [Leftover]) {
        if list.count <= 1 { dismiss() } else { withAnimation(.snappy) { _ = gone.insert(item.id) } }
    }

    private func note(_ item: Leftover) -> String {
        [item.until.map { String(format: "до %@".tr, $0.moneyDay) } ?? "", item.store].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
