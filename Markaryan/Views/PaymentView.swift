import SwiftUI

// MARK: - Один платёж: сколько отдать, кому, по какому акту — и отметка «оплачено»
// Деньги переводит банк человека: приложение копирует номер и запоминает, что и за что заплачено. Счёт — Core/MoneyLedger.swift.

struct PaymentView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    let id: UUID
    @State private var sheet: Window?
    /// Пока ответ iPhone не пришёл, считаем, что можно: иначе на миг мелькает «Разрешите уведомления».
    @State private var allowed: Bool? = true
    @State private var copied = false
    @State private var receipt = false
    /// «Составить акт» нажали отсюда: какие акты были. Появился новый — он к этому платежу.
    @State private var actsBefore: Set<UUID>?

    private enum Window: String, Identifiable {
        case pay, correct, when, day, acts, items, plan
        var id: String { rawValue }
    }

    var body: some View {
        if let line = store.paymentLines.first(where: { $0.id == id }) {
            page(line)
                .sheet(item: $sheet) { window($0, line) }
                .navigationDestination(isPresented: $receipt) { ReceiptScreen(payment: line.stage) }
                .tracksReminders($allowed)
                .onAppear { for act in store.paymentActs(line.stage) where !act.signedByBoth { store.refreshAct(act.id) } }
                .onChange(of: store.objectWorks.acts.map(\.id)) { _, now in attach(now) }
        } else {
            MoneyPage("Платёж") { MaketEmptyState(symbol: "trash", title: "Платёж удалён", text: "Этого этапа в графике больше нет.", button: "Все платежи") { open(.payments) } }
        }
    }

    private func page(_ line: PaymentLine) -> some View {
        MoneyPage(String(format: "Платёж %lld".tr, line.number), subtitle: line.stage.title.tr) {
            amount(line)
            if line.isOpen, let fair = store.fairPay(line) { FairPayCard(fair: fair, line: line, photos: store.workPhotos(line)) }
            if line.isPaid { PaidRows(line: line, correct: { sheet = .correct }) }
            when(line)
            papers(line)
            if !line.isPaid { hold(line) }
            if let contract = store.contractLabel(ofPayment: line.id) { Text(verbatim: contract).captionStyle() }
        }
        .modifier(PinnedWhen(on: line.isOpen) { bar(line) })
    }

    // MARK: Сумма

    private func member(_ line: PaymentLine) -> ObjectTeamMember? { line.stage.payeeID.flatMap { id in store.projectTeam.first { $0.id == id } } }

    private func phone(_ line: PaymentLine) -> String? { member(line)?.phone.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }

    private func amount(_ line: PaymentLine) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.tap(); sheet = .when } label: { payee(line) }.buttonStyle(PressScaleStyle(scale: 0.98))
            Rectangle().fill(Theme.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 4) {
                sum(line)
                if line.isOpen { Text("Деньги переводит ваш банк, приложение их не трогает").captionStyle() }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func payee(_ line: PaymentLine) -> some View {
        let name = line.stage.payee
        let role = member(line).flatMap { ContactRole(rawValue: $0.role)?.title.tr }
        return HStack(spacing: 12) {
            if !name.isEmpty { MWAvatar(name: name, size: 44) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name.isEmpty ? "Кому платим?".tr : name).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: name.isEmpty ? "выбрать из команды или вписать".tr : role ?? "получатель".tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func sum(_ line: PaymentLine) -> some View {
        let late = line.stage.penalty ?? 0
        // Удержали весь платёж: сейчас отдавать нечего, а сумма известна.
        let kept: (title: String, sum: Double)? = line.isPaid || line.now >= 1 ? nil : line.held > 0 ? ("Удержано до исправления", line.held) : late > 0 ? ("Удержано за опоздание", late) : nil
        let big = kept?.sum ?? (line.isOpen ? line.now : line.paid)
        let title = kept?.title ?? (!line.isOpen ? "Оплачено" : line.isPaid ? "Остаток к оплате" : "К оплате сейчас")
        HStack(spacing: 8) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(line.isOpen ? Theme.muted : Theme.success)
            if line.isOverdue() { StatusTag("Просрочен", kind: .danger) }
        }
        Text(verbatim: big > 0 ? CalculationEngine.money(big) : "сумма не указана".tr)
            .maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4).foregroundStyle(Theme.ink)
            .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: big))
        if line.isPaid, line.isOpen {
            Text(verbatim: String(format: "Оплачено %@ из %@".tr, CalculationEngine.money(line.paid), CalculationEngine.money(line.full))).font(.body).foregroundStyle(Theme.muted)
        } else if line.held > 0, kept == nil {
            Text(verbatim: String(format: "из %@ за этап".tr, CalculationEngine.money(line.full))).font(.body).foregroundStyle(Theme.muted)
        }
        if late > 0, line.full > 0 {
            Text(verbatim: String(format: "Неустойка за опоздание: −%@".tr, CalculationEngine.money(late))).font(.body).foregroundStyle(Theme.muted)
        }
        if big <= 0 { MaketLink("Указать сумму договора") { sheet = .plan } }
    }

    // MARK: Когда и напоминание

    private func when(_ line: PaymentLine) -> some View {
        let stage = line.stage
        let day = stage.due.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        let state = PaymentMoments.state(due: stage.due, remind: stage.remind, allowed: allowed, isKindOn: NotifyPrefs.isOn(.payments))
        return VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.tap(); sheet = .when } label: {
                PriceRow("Когда платить", detail: stage.termsText, text: day ?? "указать".tr, chevron: true, separator: line.isOpen, stacked: day != nil)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if !line.isPaid {
                Toggle(isOn: Binding(get: { stage.remind }, set: { remind($0, stage) })) {
                    Text("Напомнить").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                }
                .frame(minHeight: 52)
                if stage.remind { ReminderLine(text: state.text, fix: state.fix) { allowed = $0 }.padding(.bottom, 12) }
            }
        }
        .padding(.horizontal, 16).softCard()
    }

    /// Напоминать не о чем, пока нет даты: сразу спрашиваем её.
    private func remind(_ on: Bool, _ stage: PaymentStage) {
        withAnimation(.snappy) { store.updatePayment(id) { $0.remind = on } }
        if on, stage.due == nil { sheet = .day }
        Task {
            // Разрешение спросили при записи — перечитываем, что ответили.
            try? await Task.sleep(for: .milliseconds(600))
            allowed = await MoneyReminders.allowed()
        }
    }

    // MARK: Акт, за что, квитанция

    private func papers(_ line: PaymentLine) -> some View {
        let state = store.paymentActState(line.stage)
        let names = (line.stage.itemIDs ?? []).compactMap { store.ledger.item($0)?.displayTitle }
        let receipts = store.paymentReceipts(line.stage)
        return VStack(alignment: .leading, spacing: 10) {
            MaketActionGroup {
                if let text = state.text {
                    MaketActionRow(symbol: "checkmark.shield", title: "Акты к этому платежу", detail: text, value: state.isSigned ? "подписан" : nil, valueKind: .success,
                                   separator: true, clip: "shield") { sheet = .acts }
                }
                if line.stage.itemIDs != nil || line.isPaid {
                    MaketActionRow(symbol: "folder", title: "За что платим", detail: names.isEmpty ? "отдельной статьёй".tr : names.joined(separator: ", "), separator: true) { sheet = .items }
                }
                MaketActionRow(symbol: "doc.text.viewfinder", title: "Приложить квитанцию", detail: line.isPaid ? "сумма не изменится" : "сумма станет оплатой этапа", clip: "receipt") { receipt = true }
            }
            if !receipts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(receipts) { item in
                        NavigationLink { ReceiptPage(id: item.id) } label: {
                            PriceRow("Квитанция", detail: (item.date ?? item.createdAt).moneyDay, text: CalculationEngine.money(item.total), chevron: true, separator: item.id != receipts.last?.id)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .padding(.horizontal, 16).softCard()
            }
        }
    }

    private func attach(_ now: [UUID]) {
        guard let before = actsBefore, let new = now.first(where: { !before.contains($0) }) else { return }
        actsBefore = nil
        store.attachAct(new, to: id)
        UndoCenter.shared.saved("Акт приложен к платежу")
    }

    // MARK: Удержание

    private func hold(_ line: PaymentLine) -> some View {
        let isOn = Binding(get: { line.stage.hold > 0 }, set: { on in withAnimation(.snappy) { store.updatePayment(id) { $0.hold = on ? 10 : 0; $0.agreedHold = nil } } })
        return Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: "Оставить %lld %% до исправления".tr, Int((line.stage.hold > 0 ? line.stage.hold : 10).rounded()))).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: line.held > 0 ? String(format: "%@ отдадите, когда исправят замечания".tr, CalculationEngine.money(line.held)) : "если по акту остались замечания".tr).captionStyle()
            }
        }
        .padding(16).softCard()
    }

    // MARK: Низ экрана

    @ViewBuilder private func bar(_ line: PaymentLine) -> some View {
        let mark = line.isPaid ? "Отметить оплату остатка" : "Отметить: оплачено"
        if let phone = phone(line) {
            if copied {
                // Номер уже в буфере: дальше — банк, а потом отметка.
                Text("Номер скопирован — вставьте его в приложении банка").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PrimaryButton(title: mark, icon: "checkmark") { sheet = .pay }
                second("Скопировать ещё раз", "doc.on.doc") { copy(phone) }
            } else {
                PrimaryButton(title: "Скопировать номер", icon: "doc.on.doc") { copy(phone) }
                second(mark, "checkmark") { sheet = .pay }
            }
        } else {
            PrimaryButton(title: mark, icon: "checkmark") { sheet = .pay }
            if line.stage.payeeID != nil { MaketLink("Добавить телефон получателя") { open(.team) } }
        }
    }

    private func second(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { SecondaryActionLabel(title: title, icon: icon) }.buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func copy(_ phone: String) {
        ContactActions.copy(phone)
        Haptics.success()
        withAnimation(.snappy) { copied = true }
        UIAccessibility.post(notification: .announcement, argument: "Номер скопирован — вставьте его в приложении банка".tr)
    }

    @ViewBuilder private func window(_ window: Window, _ line: PaymentLine) -> some View {
        switch window {
        case .pay: PayPaymentSheet(line: line, fair: store.fairPay(line)?.due)
        case .correct: CorrectPaymentSheet(line: line)
        case .when: PaymentWhenSheet(stage: line.stage)
        case .day: PaymentWhenSheet(stage: line.stage, asksDate: true)
        case .plan: PaymentPlanSheet(current: store.paymentStages, contractSum: store.paymentContractSum, estimate: store.budgetPlanned)
        case .acts:
            PaymentActsSheet(stage: line.stage) {
                actsBefore = Set(store.objectWorks.acts.map(\.id))
                open(.acceptance)
            }
        case .items: PaymentItemsSheet(stage: line.stage)
        }
    }
}

/// «Сделано 60 % — честно сейчас 31 000 ₽»: по работам и задачам этого человека, рядом — его последние снимки. Приложение только
/// подсказывает: сумму в окне оплаты можно вписать любую.
private struct FairPayCard: View {
    let fair: FairPay
    let line: PaymentLine
    let photos: [UUID]
    @EnvironmentObject private var store: AppStore
    @State private var shown: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Theme.track, lineWidth: 7)
                    Circle().trim(from: 0, to: max(0.01, fair.share)).stroke(Theme.fill, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(verbatim: "\(Int((fair.share * 100).rounded())) %").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink).minimumScaleFactor(0.6).padding(9)
                }
                .frame(width: 62, height: 62).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: about).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photos, id: \.self) { id in
                            Button { shown = id } label: {
                                ProjectPhotoByID(id: id, maxPixel: 300).frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                            .disabled(!store.projectPhotos.contains { $0.id == id })
                            .accessibilityLabel(Text("Фото работы"))
                        }
                    }
                }
            } else {
                Text("Фото этой работы ещё нет — посмотрите на месте.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .fullScreenCover(item: Binding(get: { shown.map(ShownPhoto.init) }, set: { shown = $0?.id })) { MaketPhotoViewer(photoID: $0.id) }
    }

    private struct ShownPhoto: Identifiable { let id: UUID }

    private var title: String {
        fair.due > 0 ? String(format: "За сделанное — %@".tr, CalculationEngine.money(fair.due)) : "За сделанное уже заплатили".tr
    }

    private var about: String {
        let done = String(format: "закончено дел: %lld из %lld".tr, fair.done, fair.jobs)
        let money = fair.paid > 0 ? String(format: "отдали %@ из %@".tr, CalculationEngine.money(fair.paid), CalculationEngine.money(fair.full)) : String(format: "всего %@".tr, CalculationEngine.money(fair.full))
        return done + ", " + money
    }
}

/// Уже оплаченный: поправить сумму или снять отметку. Обе — с «Отменить».
private struct PaidRows: View {
    @EnvironmentObject private var store: AppStore
    let line: PaymentLine
    let correct: () -> Void

    var body: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "pencil", title: "Изменить сумму", detail: String(format: "записано %@".tr, CalculationEngine.money(line.paid)), separator: true, action: correct)
            MaketActionRow(symbol: "arrow.uturn.backward", title: "Снять отметку", detail: "сумма уйдёт из «Потрачено»", destructive: true, chevron: false) {
                withAnimation(.snappy) { store.unpayPayment(line.stage) }
            }
        }
    }
}

// MARK: - «Отметить: оплачено»

/// Сколько, когда и за что. Статьи спрашиваем один раз: выбрали раньше — их не показываем.
private struct PayPaymentSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let line: PaymentLine
    @State private var sum: String
    @State private var date = Date()
    @State private var items: Set<String> = []
    @State private var loaded = false

    /// Заплатили меньше, чем за весь этап: остальное не пропадает из графика.
    @State private var keepsRest = true

    /// `fair` — сколько честно за сделанное; больше самого платежа не подставляем.
    init(line: PaymentLine, fair: Double? = nil) {
        self.line = line
        _sum = State(initialValue: MoneyText.field(fair.map { $0 > 0 ? min($0, line.now) : line.now } ?? line.now))
    }

    private var isPart: Bool { !line.isPaid && (amount ?? line.now) < line.now - 0.5 }

    private var amount: Double? { MoneyText.input(sum).flatMap { $0 >= 1 ? $0 : nil } }
    private var asksItems: Bool { line.stage.itemIDs == nil }

    var body: some View {
        MaketFitSheet(guess: 560) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: line.isPaid ? "Оплата остатка" : "Сколько заплатили")
                VStack(alignment: .leading, spacing: 0) {
                    MoneySumField(text: $sum)
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    DatePicker("Когда", selection: $date, in: ...Date(), displayedComponents: .date).font(.body.weight(.semibold)).frame(minHeight: 56)
                }
                .padding(.horizontal, 16).softCard()
                if isPart, let amount { PaymentRestToggle(left: line.now - amount, keeps: $keepsRest) }
                if asksItems {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("За что платим").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        PaymentItemChips(selected: $items)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                MoneySaveBar(title: "Отметить: оплачено", reason: amount == nil ? "Впишите сумму" : nil) { pay() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            items = Set(line.stage.suggestedItems(store.budgetItems))
        }
    }

    private func pay() {
        guard let amount else { return }
        let chosen = store.budgetItems.map(\.id).filter { items.contains($0) }
        // Пока окно было открыто, платёж уже отметили — второй раз он не запишется.
        if store.payPayment(line, amount: amount, keepsRest: isPart && keepsRest, items: asksItems ? chosen : nil, date: date) { Haptics.success() }
        Task { await PurchaseFacts.shared.refresh(store) }
        dismiss()
    }
}

/// Заплатили меньше: «Остальные 60 000 ₽ — позже» — остаток остаётся в графике.
struct PaymentRestToggle: View {
    let left: Double
    @Binding var keeps: Bool

    var body: some View {
        Toggle(isOn: $keeps) {
            Text(verbatim: String(format: "Остальные %@ — позже".tr, CalculationEngine.money(left))).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 16).frame(minHeight: 56).softCard()
    }
}

/// Статьи галочками; ни одной — платёж станет своей статьёй.
private struct PaymentItemChips: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selected: Set<String>

    var body: some View {
        let open = store.budgetItems.filter { $0.included && !$0.isPayment }
        VStack(alignment: .leading, spacing: 10) {
            ContractFlow {
                ForEach(open) { item in
                    ContractChip(item.displayTitle, icon: selected.contains(item.id) ? "checkmark" : nil, selected: selected.contains(item.id)) { toggle(item.id) }
                }
                ContractChip("Отдельной статьёй", selected: selected.isEmpty) { selected = [] }
            }
            Text(selected.isEmpty ? "Платёж станет своей статьёй расходов." : selected.count > 1 ? "Сумма разделится между статьями." : "Сумма ляжет в эту статью.").captionStyle()
        }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

private struct CorrectPaymentSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let line: PaymentLine
    @State private var sum: String

    init(line: PaymentLine) {
        self.line = line
        _sum = State(initialValue: MoneyText.field(line.paid))
    }

    private var amount: Double? { MoneyText.input(sum).flatMap { $0 >= 1 ? $0 : nil } }

    var body: some View {
        MaketFitSheet(guess: 320) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Изменить сумму")
                MoneySumField(text: $sum).padding(.horizontal, 16).padding(.vertical, 4).softCard()
                Text("Сколько всего заплатили за этот этап.").captionStyle()
                MoneySaveBar(reason: amount == nil ? "Впишите сумму" : nil) {
                    guard let amount else { return }
                    if abs(amount - line.paid) >= 0.01 { store.correctPayment(line, total: amount) }
                    Haptics.success()
                    dismiss()
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }
}

private struct PaymentItemsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let stage: PaymentStage
    @State private var items: Set<String>

    init(stage: PaymentStage) {
        self.stage = stage
        _items = State(initialValue: Set(stage.itemIDs ?? []))
    }

    var body: some View {
        MaketFitSheet(guess: 460) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "За что платим")
                PaymentItemChips(selected: $items).padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                MoneySaveBar {
                    store.setPaymentItems(store.budgetItems.map(\.id).filter { items.contains($0) }, for: stage.id)
                    Haptics.success()
                    dismiss()
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }
}

// MARK: - Когда, кому и напомнить

/// Этап оплаты: когда платить, кому, и напомнить ли (накануне и в день оплаты).
struct PaymentWhenSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private let id: UUID
    private let title: String
    @State private var due: Date
    @State private var hasDate: Bool
    @State private var payee: String
    @State private var payeeID: UUID?
    @State private var remind: Bool

    /// Даты у этапа нет — она не появляется сама, когда выбирают только «Кому»; `asksDate` — за датой и пришли («Напомнить»).
    init(stage: PaymentStage, asksDate: Bool = false) {
        id = stage.id
        title = stage.title
        _due = State(initialValue: stage.due ?? Date())
        _hasDate = State(initialValue: stage.due != nil || asksDate)
        _payee = State(initialValue: stage.payee)
        _payeeID = State(initialValue: stage.payeeID)
        _remind = State(initialValue: stage.remind)
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    Toggle("Дата оплаты", isOn: $hasDate.animation(.snappy))
                    if hasDate {
                        DatePicker("Когда", selection: $due, displayedComponents: .date)
                        Toggle("Напомнить накануне и в день оплаты", isOn: $remind)
                    }
                }
                Section {
                    Picker("Кому", selection: $payeeID) {
                        Text("Вписать имя").tag(UUID?.none)
                        ForEach(store.projectTeam) { member in Text(verbatim: member.name).tag(Optional(member.id)) }
                    }
                    if payeeID == nil { TextField("Имя или компания", text: $payee).submitLabel(.done) }
                } footer: {
                    if store.projectTeam.isEmpty { Text("Добавьте мастера в «Команду» — будет его телефон, и номер скопируется одним касанием.") }
                }
            }
            .maketPinned { MoneySaveBar { save() } }
            .pageTitle(title.tr)
            .windowBar("Отмена") { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let member = payeeID.flatMap { id in store.projectTeam.first { $0.id == id } }
        let name = member?.name ?? payee.trimmingCharacters(in: .whitespacesAndNewlines)
        store.updatePayment(id) { stage in
            stage.due = hasDate ? due : nil
            stage.remind = hasDate && remind
            stage.payeeID = member?.id
            stage.payee = name
        }
        Haptics.success()
        dismiss()
    }
}

// MARK: - Акты к платежу

/// Только те акты, что человек сам отметил: раньше у суммы горело «Акт подписан обоими», хотя подписан был акт другой комнаты.
private struct PaymentActsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let stage: PaymentStage
    /// «Составить акт»: окно закроется, откроется «Приёмка».
    let compose: () -> Void
    @State private var chosen: Set<UUID>

    init(stage: PaymentStage, compose: @escaping () -> Void) {
        self.stage = stage
        self.compose = compose
        _chosen = State(initialValue: Set(stage.actIDs ?? []))
    }

    private var acts: [RoomAcceptanceAct] { store.objectWorks.acts.filter { !$0.isDraft || chosen.contains($0.id) }.sorted { $0.date > $1.date } }

    var body: some View {
        let acts = acts
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if acts.isEmpty {
                        MaketEmptyState(clip: "shield", title: "Актов пока нет", text: "Акт — это «работу приняли»: проверьте работу по пунктам и подпишите вместе с мастером.",
                                        button: "Составить акт", icon: "checkmark.shield") { compose() }
                    } else {
                        VStack(spacing: 0) { ForEach(acts) { row($0, last: $0.id == acts.last?.id) } }.padding(.horizontal, 16).softCard()
                        MaketActionGroup { MaketActionRow(symbol: "plus", title: "Составить новый акт", detail: "он сразу приложится к этому платежу") { compose() } }
                    }
                }
                .padding(20).readableWidth()
            }
            .screenBackground()
            .modifier(PinnedWhen(on: !acts.isEmpty) {
                MoneySaveBar {
                    store.setPaymentActs(acts.map(\.id).filter { chosen.contains($0) }, for: stage.id)
                    Haptics.success()
                    dismiss()
                }
            })
            .pageTitle("Акты к этому платежу")
            .windowBar("Отмена") { dismiss() }
        }
        .presentationDragIndicator(.visible)
    }

    private func row(_ act: RoomAcceptanceAct, last: Bool) -> some View {
        let isOn = chosen.contains(act.id)
        return Button {
            Haptics.selection()
            if isOn { chosen.remove(act.id) } else { chosen.insert(act.id) }
        } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: isOn)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: act.room.isEmpty ? "Весь объект".tr : act.room).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: act.date.moneyDay + " · " + (act.signedByBoth ? "подписан обоими" : "ещё не подписан").tr)
                        .font(.subheadline).foregroundStyle(act.signedByBoth ? Theme.success : Theme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10).frame(minHeight: 60)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
