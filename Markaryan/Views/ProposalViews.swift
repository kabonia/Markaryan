import SwiftUI
import PhotosUI

/// «Имя и реквизиты»: как к вам обращаться и чьё имя стоит в шапке предложений, договоров и актов.
struct ProposalProfileView: View {
    @ObservedObject private var store = ProposalProfileStore.shared
    @State private var logoItem: PhotosPickerItem?
    /// Имя — одно на приложение: приветствие, плитка в шапке, Ника.
    @AppStorage(MaketUserName.key) private var ownName = ""

    var body: some View {
        MaketForm {
            Section {
                TextField("Имя", text: $ownName).textContentType(.givenName).submitLabel(.done).font(.headline)
                    .onSubmit { ownName = UserName.clean(ownName) }
            } header: {
                Text("Как к вам обращаться?")
            } footer: {
                Text("Видно только на этом iPhone. Ниже — данные для документов, их можно не заполнять.")
            }

            Section {
                HStack(spacing: 14) {
                    Group {
                        if let logo = store.logo {
                            Image(uiImage: logo).resizable().scaledToFit().padding(6)
                        } else {
                            GradientIconTile("building.2.fill", palette: .slate, size: 56)
                        }
                    }
                    .frame(width: 56, height: 56)
                    // Логотип показываем на белом, как он ляжет на лист КП.
                    .background(store.profile.hasLogo ? Theme.paper : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(store.profile.hasLogo ? Theme.stroke : Color.clear, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 6) {
                        PhotosPicker(selection: $logoItem, matching: .images) {
                            Text(store.logo == nil ? "Добавить логотип" : "Заменить логотип")
                        }
                        if store.logo != nil {
                            Button("Убрать логотип", role: .destructive) { store.setLogo(nil) }.font(.subheadline).buttonStyle(.borderless)
                        }
                    }
                }
                field("Название: ООО «…» или ИП …", \.company)
                field("ИНН", \.inn, keyboard: .numberPad)
                field("КПП (для ООО)", \.kpp, keyboard: .numberPad)
                field("ОГРН / ОГРНИП", \.ogrn, keyboard: .numberPad)
                field("Адрес", \.address)
            } header: {
                Text("Компания")
            } footer: {
                Text("Пока название пустое, предложения выходят под «\(Brand.name)». Оформление документа не меняется — меняются только данные в шапке и подписи.")
            }

            Section("Контакты") {
                field("Телефон", \.phone, keyboard: .phonePad)
                field("Эл. почта", \.email, keyboard: .emailAddress)
                field("Сайт", \.website, keyboard: .URL)
            }

            Section("Подписант") {
                field("ФИО, например Иванов И. И.", \.signerName)
                field("Должность", \.signerPosition)
            }

            Section {
                field("Банк", \.bankName)
                field("Расчётный счёт", \.account, keyboard: .numberPad)
                field("Корр. счёт", \.corrAccount, keyboard: .numberPad)
                field("БИК", \.bik, keyboard: .numberPad)
            } header: {
                Text("Банковские реквизиты")
            } footer: {
                Text("Необязательно. Если указан расчётный счёт — реквизиты попадут в раздел «Условия».")
            }

            Section("Условия по умолчанию") {
                TextField("Порядок оплаты", text: $store.profile.paymentTerms, axis: .vertical).lineLimit(2...4)
                NavigationLink {
                    PaymentStagesEditor(stages: $store.profile.paymentStages)
                } label: {
                    LabeledContent("Этапы оплаты", value: store.profile.paymentStages.isEmpty ? "Нет".tr : PaymentStagesEditor.summary(store.profile.paymentStages))
                }
                TextField("Гарантия", text: $store.profile.warranty, axis: .vertical).lineLimit(2...4)
                Stepper("Срок действия предложения: \(store.profile.validityDays) дн.", value: $store.profile.validityDays, in: 1...90)
            }

            Section {
                Picker("Налоговый режим", selection: $store.profile.taxMode) {
                    ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
                }
                if !store.profile.taxMode.hasVAT {
                    TextField("Основание (необязательно)", text: $store.profile.taxNote, axis: .vertical).lineLimit(1...3)
                }
            } header: {
                Text("Налоги")
            } footer: {
                Text("Режим — по умолчанию для новых смет и строка «Налоги» в КП. Основание для «без НДС» — своими словами, например «Применяем УСН, НДС не облагается»; пусто — «НДС не облагается».")
            }

            Section {
                Text("Реквизиты и логотип хранятся только на этом iPhone.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .tint(Theme.accent)
        .navigationTitle(Text("Имя и реквизиты"))
        .helperScreen("Имя и реквизиты")
        .onDisappear { ownName = UserName.clean(ownName) }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: logoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await MainActor.run { store.setLogo(image) }
                }
                await MainActor.run { logoItem = nil }
            }
        }
    }

    private func field(_ title: String, _ key: WritableKeyPath<ProposalProfile, String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(title, text: Binding(get: { store.profile[keyPath: key] }, set: { store.profile[keyPath: key] = $0 }))
            .keyboardType(keyboard)
            .textInputAutocapitalization(keyboard == .emailAddress || keyboard == .URL ? .never : .sentences)
            .autocorrectionDisabled(keyboard != .default)
    }
}

/// Asked right before the PDF: who the proposal is for, the address, the term, prices, taxes, payment stages and schedule —
/// then the document is made and shared.
struct ProposalExportSheet: View {
    let result: DocEstimateResult
    @ObservedObject private var store = ProposalProfileStore.shared
    @ObservedObject private var history = ProposalHistoryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var details: ProposalDetails
    /// Правки позиций, наценка и налоговый режим — только для этого КП.
    @State private var edits = ProposalEdits()
    @State private var shareFile: SharedFile?
    @State private var failed = false
    @State private var generating = false

    init(result: DocEstimateResult) {
        self.result = result
        var details = ProposalDetails(number: ProposalDetails.defaultNumber(for: result))
        let profile = ProposalProfileStore.shared.profile
        details.paymentStages = profile.paymentStages
        // Смета посчитана «без НДС» без уточнений — подпись налога из реквизитов («самозанятый», «в т.ч. НДС»), если она подходит к итогу.
        if result.tax == .noVAT, profile.taxMode != .noVAT, TaxMode.printChoices(for: result).contains(profile.taxMode) { details.taxMode = profile.taxMode }
        // Повторное КП по той же смете — заказчик из прошлого КП.
        if let customer = ProposalHistoryStore.shared.customer(forEstimate: result.title) { details.customer = customer }
        _details = State(initialValue: details)
    }

    /// Смета с правками: из неё КП, таблица, этапы оплаты и график.
    private var current: DocEstimateResult { edits.applied(to: result) }
    private var tax: TaxMode { TaxMode.printable(details.taxMode, for: current) }
    private var stagesOK: Bool { details.paymentStages.isEmpty || PaymentStage.isComplete(details.paymentStages) }
    private var canExport: Bool { !generating && !details.number.trimmingCharacters(in: .whitespaces).isEmpty && stagesOK }

    var body: some View {
        NavigationStack {
            MaketForm {
                headerSection
                Section {
                    LabeledContent("Номер") { TextField("Номер", text: $details.number).multilineTextAlignment(.trailing) }
                    TextField("Срок работ, например «45 рабочих дней»", text: $details.term)
                } header: {
                    Text("Предложение")
                } footer: {
                    Text("Номер — следующий по порядку за год; можно вписать свой.")
                }
                customerSection
                Section {
                    Toggle("Материалы построчно", isOn: $details.detailed)
                    Toggle("Примечания сметчика", isOn: $details.includeNotes)
                } footer: {
                    Text("«Материалы построчно» выключено — в смете-приложении только работы, материалы одной суммой по разделу. «Примечания сметчика» — допущения расчёта в конце документа.")
                }
                pricesSection
                taxSection
                paymentsSection
                scheduleSection
                executorSection
                historySection
                actionSection
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background { MeshBackground() }
            .tint(Theme.accent)
            .navigationTitle("Коммерческое предложение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        }
    }

    private var headerSection: some View {
        Section {
            HStack(spacing: 14) {
                GradientIconTile("doc.richtext.fill", palette: .blue, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.title.tr).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(CalculationEngine.money(current.totals.typical.total)).font(.system(.title3, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    if abs(current.totals.typical.total - result.totals.typical.total) > 0.5 {
                        Text(String(format: "В смете: %@".tr, CalculationEngine.money(result.totals.typical.total)))
                            .font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(.vertical, 4)
        } footer: {
            // Что делать на этом длинном экране: обязательное — одно, остальное по желанию; кнопка — внизу.
            Text("КП формируется бесплатно. Нужны только номер КП и этапы оплаты, в сумме 100 % — остальное можно оставить как есть. Кнопка «Сформировать PDF» — в самом низу.")
        }
    }

    /// Заказчик: запоминается в журнале КП, прошлого заказчика можно подставить.
    private var customerSection: some View {
        Section {
            TextField("Заказчик: ФИО или компания", text: $details.client)
            TextField("Телефон заказчика", text: $details.clientPhone)
                .keyboardType(.phonePad)
            TextField("Эл. почта заказчика", text: $details.clientEmail)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Адрес объекта", text: $details.address)
            let recent = history.recentCustomers
            if !recent.isEmpty {
                Menu {
                    ForEach(recent, id: \.self) { customer in
                        Button(customer.summary) { details.customer = customer; Haptics.selection() }
                    }
                } label: {
                    Label("Заказчик из прошлых КП", systemImage: "clock.arrow.circlepath")
                }
            }
        } header: {
            Text("Заказчик")
        } footer: {
            Text("Заказчик сохраняется вместе с КП на этом iPhone — в следующий раз его не нужно вводить заново.")
        }
    }

    /// Правка позиций, своих цен и наценки перед КП: смета не меняется, меняется только это КП.
    private var pricesSection: some View {
        Section {
            NavigationLink {
                ProposalItemsEditor(result: result, edits: $edits)
            } label: {
                LabeledContent("Позиции и цены", value: edits.items.isEmpty ? "Как в смете".tr : String(format: "Исправлено: %lld".tr, edits.editedCount))
            }
            LabeledContent("Наценка, %") {
                TextField("0", value: $edits.markup, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).monospacedDigit()
            }
            let unpriced = current.proposalUnpricedCount
            if unpriced > 0 {
                Label(String(format: "Без цены: %lld — в КП «—» и пометка «цена не указана — уточняется»".tr, unpriced), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if edits != ProposalEdits() {
                Button("Сбросить правки", role: .destructive) { edits = ProposalEdits() }
            }
        } header: {
            Text("Цены")
        } footer: {
            Text("Правки — только для этого КП, смета не меняется. Наценка — на все цены, кроме введённых вручную; со знаком минус — скидка.")
        }
    }

    /// Налог в КП. НДС сверху (22 %, УСН 5 % / 7 %) пересчитывает итог; «без НДС», «самозанятый», «в т.ч. НДС» — только подпись.
    private var taxSection: some View {
        Section {
            Picker("Налоги", selection: Binding(get: { tax }, set: { mode in edits.taxMode = mode; details.taxMode = mode })) {
                ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
            }
            if tax.addsOnTop {
                LabeledContent("НДС", value: CalculationEngine.money(current.totals.typical.vat))
            }
            if tax == .vatIncluded {
                LabeledContent("В том числе НДС", value: CalculationEngine.money(current.includedVAT(tax)))
            }
        } footer: {
            Text("НДС сверху (22 %, УСН 5 % или 7 %) пересчитывает итог КП. «Без НДС», «Самозанятый» и «в том числе» сумму не меняют. Смета при этом не меняется.")
        }
    }

    private var paymentsSection: some View {
        Section {
            NavigationLink {
                PaymentStagesEditor(stages: $details.paymentStages, result: current)
            } label: {
                LabeledContent("Этапы оплаты", value: details.paymentStages.isEmpty ? "Текст из реквизитов".tr : PaymentStagesEditor.summary(details.paymentStages))
            }
            if !stagesOK {
                Label(String(format: "Сумма этапов: %@ — должно быть 100".tr, CalculationEngine.format(PaymentStage.sum(details.paymentStages))) + " %",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if !details.paymentStages.isEmpty && details.paymentStages != store.profile.paymentStages {
                Button("Сделать графиком по умолчанию") { store.profile.paymentStages = details.paymentStages; Haptics.success() }
            }
        } header: {
            Text("График платежей")
        } footer: {
            Text("Таблица этапов с суммами и суммой прописью. Пусто — в КП текст «Порядок оплаты» из реквизитов.")
        }
    }

    private var scheduleSection: some View {
        Section {
            Toggle("График работ в КП", isOn: Binding(get: { details.schedule != nil }, set: { on in
                details.schedule = on ? ProposalSchedule.suggested(for: current, dayRate: ProposalExportSheet.dayRate(for: result)) : nil
            }).animation())
            if details.schedule != nil {
                ProposalScheduleEditor(schedule: Binding(get: { details.schedule ?? ProposalSchedule.suggested(for: current) }, set: { details.schedule = $0 }))
            }
        } header: {
            Text("Сроки выполнения")
        } footer: {
            Text("Дни этапов — по стоимости работ раздела и дню мастера в вашем городе (ориентир), их можно поправить. Праздники учтены, переносы выходных — нет.")
        }
    }

    /// День мастера в городе сметы: московский ориентир × коэффициент региона.
    static func dayRate(for r: DocEstimateResult) -> Double {
        let factor = RegionPriceFactor.factor(regionName: nil, city: r.city)
        return (ProposalSchedule.moscowDayRate * (factor > 0 ? factor : 1) / 100).rounded() * 100
    }

    private var executorSection: some View {
        Section {
            NavigationLink { ProposalProfileView() } label: {
                HStack(spacing: 12) {
                    GradientIconTile("building.2.fill", palette: store.profile.isFilled ? .green : .slate, size: 34)
                    Text(store.profile.isFilled ? store.profile.company : "Указать свои реквизиты".tr).foregroundStyle(Theme.ink)
                }
            }
        } header: {
            Text("Исполнитель")
        } footer: {
            Text(store.profile.isFilled
                 ? "В шапке — ваши название, логотип и реквизиты."
                 : "Сейчас в шапке «\(Brand.name)». Впишите свою компанию — оформление останется тем же.")
        }
    }

    @ViewBuilder private var historySection: some View {
        if !history.records.isEmpty {
            Section {
                NavigationLink { ProposalHistoryView() } label: {
                    LabeledContent("Выданные КП", value: "\(history.records.count)")
                }
            }
        }
    }

    private var actionSection: some View {
        Section {
            PrimaryButton(title: generating ? "Готовлю PDF…" : "Сформировать PDF", icon: "doc.richtext") { makePDF() }
                .disabled(generating)
                .maketDisabled(exportBlockReason, dims: false)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            Button { makeCSV() } label: { SecondaryActionLabel(title: "Таблица Excel (CSV)", icon: "tablecells") }
                .buttonStyle(PremiumPressStyle())
                .disabled(!canExport)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            if failed { Text("Не удалось сохранить файл. Попробуйте ещё раз.").font(.footnote).foregroundStyle(Theme.danger).listRowBackground(Color.clear) }
        }
    }

    /// Почему КП нельзя сформировать — простыми словами (nil — можно или уже готовится).
    private var exportBlockReason: String? {
        if details.number.trimmingCharacters(in: .whitespaces).isEmpty { return "Впишите номер КП в разделе «Предложение»." }
        if !stagesOK { return "Сумма этапов оплаты должна быть 100 % — поправьте «Этапы оплаты»." }
        return nil
    }

    /// PDF рисуется в фоне (две проходки — для «стр. N из M»), экран не замирает; результат — на главном потоке.
    private func makePDF() {
        guard canExport else { return }
        generating = true
        failed = false
        let r = current
        let profile = store.profile
        let logo = store.logo
        let d = details
        Task {
            let url = await Task.detached(priority: .userInitiated) {
                CommercialProposalPDF.make(r, profile: profile, logo: logo, details: d)
            }.value
            await MainActor.run {
                generating = false
                guard let url else { failed = true; return }
                issued(r, details: d, pdf: url)
                Haptics.success()
                shareFile = SharedFile(url: url)
            }
        }
    }

    private func makeCSV() {
        guard canExport else { return }
        if let url = ProposalCSV.make(current, details: details) {
            failed = false
            Haptics.success()
            shareFile = SharedFile(url: url)
        } else {
            failed = true
        }
    }

    /// КП выдано: номер по порядку сдвигается, КП и заказчик — в журнал.
    private func issued(_ r: DocEstimateResult, details d: ProposalDetails, pdf: URL) {
        let number = d.number.trimmingCharacters(in: .whitespacesAndNewlines)
        ProposalNumbering.commit(number)
        history.add(ProposalRecord(number: number, estimateTitle: result.title, customer: d.customer, total: r.totals.typical.total,
                                   pdfFile: ProposalRecord.keepPDF(pdf, number: number)))
    }
}

// MARK: - Позиции и цены КП

/// Позиции сметы для КП: название, количество и своя цена работы за единицу. Правки — только для этого КП.
struct ProposalItemsEditor: View {
    let result: DocEstimateResult
    @Binding var edits: ProposalEdits
    /// «Сбросить» строит поля заново: иначе в них остались бы старые числа.
    @State private var fieldsID = UUID()

    var body: some View {
        let current = edits.applied(to: result)
        MaketForm {
            ForEach(Array(result.sections.indices), id: \.self) { s in
                Section {
                    ForEach(Array(result.sections[s].items.indices), id: \.self) { i in
                        ProposalItemRow(original: result.sections[s].items[i],
                                        shown: Self.item(current, s, i) ?? result.sections[s].items[i],
                                        edits: $edits,
                                        key: ProposalEdits.key(section: s, item: i))
                    }
                } header: {
                    Text(result.sections[s].title)
                }
            }
        }
        .id(fieldsID)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background { MeshBackground() }
        .tint(Theme.accent)
        .navigationTitle("Позиции и цены")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !edits.items.isEmpty {
                Button("Сбросить") { edits.items = [:]; fieldsID = UUID() }
            }
        }
    }

    private static func item(_ r: DocEstimateResult, _ s: Int, _ i: Int) -> DocWork? {
        guard r.sections.indices.contains(s), r.sections[s].items.indices.contains(i) else { return nil }
        return r.sections[s].items[i]
    }
}

private struct ProposalItemRow: View {
    let original: DocWork
    /// Позиция в КП: с правками и наценкой.
    let shown: DocWork
    @Binding var edits: ProposalEdits
    let key: String

    private var edit: ProposalEdits.Item? { edits.items[key] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Наименование", text: Binding(get: { edit?.name ?? original.name }, set: { value in
                edits.update(key) { $0.name = value == original.name ? nil : value }
            }), axis: .vertical)
            .font(.subheadline.weight(.semibold)).lineLimit(1...3)
            HStack(spacing: 8) {
                Text("Кол-во").font(.footnote).foregroundStyle(Theme.muted)
                ProposalNumberField(placeholder: "0", value: Binding(get: { edit?.quantity ?? original.quantity }, set: { value in
                    edits.update(key) { $0.quantity = value == original.quantity ? nil : value }
                }))
                .frame(maxWidth: 90)
                Text(original.unit).font(.footnote).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text("Цена, ₽").font(.footnote).foregroundStyle(Theme.muted)
                ProposalNumberField(placeholder: "—", value: Binding(get: { edit?.price ?? (original.price?.hasPrice == true ? original.price?.typical : nil) }, set: { value in
                    edits.update(key) { $0.price = value == nil || value == original.price?.typical ? nil : value }
                }))
                .frame(maxWidth: 100)
            }
            Text(summary).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 2)
    }

    /// «Работа 12 000 ₽ · материалы 8 500 ₽ · своя цена»; без цены — «—».
    private var summary: String {
        let labor = shown.laborSum ?? 0
        var parts = [labor > 0.005 || shown.price?.hasPrice == true ? String(format: "Работа %@".tr, CalculationEngine.money(labor)) : "Работа: цена не указана".tr]
        let materials = shown.materials.reduce(0) { $0 + ($1.sum ?? 0) } + shown.machines.reduce(0) { $0 + ($1.sum ?? 0) }
        if materials > 0.005 { parts.append(String(format: "материалы %@".tr, CalculationEngine.money(materials))) }
        if edit?.price != nil { parts.append("своя цена".tr) }
        return parts.joined(separator: " · ")
    }
}

/// Поле числа: «1 234,5» или «1234.5»; пусто — значение по смете (nil).
private struct ProposalNumberField: View {
    let placeholder: String
    @Binding var value: Double?
    @State private var text: String

    init(placeholder: String, value: Binding<Double?>) {
        self.placeholder = placeholder
        _value = value
        _text = State(initialValue: value.wrappedValue.map { CalculationEngine.inputText($0) } ?? "")
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .onChange(of: text) { _, new in
                let trimmed = new.trimmingCharacters(in: .whitespaces)
                value = trimmed.isEmpty ? nil : CalculationEngine.parse(trimmed)
            }
    }
}

// MARK: - Выданные КП

/// Журнал выданных КП: номер, смета, заказчик, итог и дата. Хранится только на этом iPhone.
struct ProposalHistoryView: View {
    @ObservedObject private var history = ProposalHistoryStore.shared

    var body: some View {
        MaketList {
            ForEach(history.records) { record in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(record.number).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(CalculationEngine.money(record.total)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    Text(record.estimateTitle).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    if !record.customer.isEmpty {
                        Text(record.customer.summary).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    HStack {
                        Text(record.date.formatted(date: .abbreviated, time: .omitted)).font(.footnote).foregroundStyle(Theme.muted)
                        Spacer()
                        if let url = record.pdfURL {
                            ShareLink(item: url) { Label("PDF", systemImage: "square.and.arrow.up").font(.footnote.weight(.semibold)) }
                                .buttonStyle(.borderless).tint(Theme.accent)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .onDelete { history.remove(atOffsets: $0) }
        }
        .navigationTitle("Выданные КП")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Этапы оплаты

/// Этапы оплаты: шаблон, этапы с долями и условиями, гарантийное удержание; сумма долей должна быть 100 %.
struct PaymentStagesEditor: View {
    @Binding var stages: [PaymentStage]
    /// Смета КП: суммы этапов и шаблон «по разделам». nil — график по умолчанию в реквизитах.
    var result: DocEstimateResult? = nil

    private var sum: Double { PaymentStage.sum(stages) }
    private var amounts: [Double] { result.map { PaymentStage.amounts(stages, total: $0.totals.typical.total) } ?? [] }

    /// «30 / 25 / 25 / 20 %».
    static func summary(_ stages: [PaymentStage]) -> String {
        stages.map { CalculationEngine.format($0.percent) }.joined(separator: " / ") + " %"
    }

    var body: some View {
        MaketForm {
            Section {
                Menu {
                    ForEach(PaymentPlan.allCases.filter { result != nil || !$0.needsEstimate }) { plan in
                        Button(plan.title.tr) {
                            let keep = stages.contains(where: \.isRetention)
                            let fresh = plan.stages(for: result)
                            stages = keep ? PaymentStage.addingRetention(fresh) : fresh
                            Haptics.selection()
                        }
                    }
                } label: {
                    Label("Шаблон", systemImage: "square.grid.2x2")
                }
            } footer: {
                Text("Аванс — обычно не больше 30 %: так спокойнее и вам, и заказчику.")
            }
            if !stages.isEmpty {
                Section {
                    ForEach(rows: $stages) { $stage in
                        PaymentStageRow(stage: $stage, amount: amount(for: stage.id))
                    }
                    .onDelete { stages.remove(atOffsets: $0) }
                    .onMove { stages.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Этапы оплаты")
                } footer: {
                    sumBadge
                }
            }
            Section {
                Button {
                    // Текст этапа — для КП, а КП печатается по‑русски.
                    stages.append(PaymentStage(title: "Новый этап", condition: "после подписания акта", percent: max(0, 100 - sum)))
                } label: {
                    Label("Добавить этап", systemImage: "plus.circle")
                }
                Toggle("Гарантийное удержание 5 % на 30 дней", isOn: retention)
                    .disabled(stages.isEmpty)
                if !stages.isEmpty {
                    Button("Очистить график", role: .destructive) { stages = [] }
                }
            } footer: {
                Text("Пустой график — в КП пойдёт текст «Порядок оплаты» из реквизитов.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background { MeshBackground() }
        .tint(Theme.accent)
        .navigationTitle("Этапы оплаты")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !stages.isEmpty { EditButton() } }
    }

    private var retention: Binding<Bool> {
        Binding(get: { stages.contains(where: \.isRetention) },
                set: { on in stages = on ? PaymentStage.addingRetention(stages) : PaymentStage.removingRetention(stages) })
    }

    private func amount(for id: UUID) -> Double? {
        guard let index = stages.firstIndex(where: { $0.id == id }), amounts.indices.contains(index) else { return nil }
        return amounts[index]
    }

    @ViewBuilder private var sumBadge: some View {
        if PaymentStage.isComplete(stages) {
            Label("Сумма этапов: 100 %", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
        } else {
            Label(String(format: "Сумма этапов: %@ — должно быть 100".tr, CalculationEngine.format(sum)) + " %", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.danger)
        }
        if let advance = stages.first, !advance.isRetention, advance.percent > 30.05 {
            Text("Аванс больше 30 % — заказчики часто настораживаются; обычно 20–30 %.").foregroundStyle(Theme.muted)
        }
    }
}

private struct PaymentStageRow: View {
    @Binding var stage: PaymentStage
    let amount: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Этап", text: $stage.title).font(.subheadline.weight(.semibold))
                TextField("0", value: $stage.percent, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 56)
                    .accessibilityLabel("Доля этапа, %")
                Text("%").foregroundStyle(Theme.muted)
            }
            TextField("Условие: когда платится", text: $stage.condition, axis: .vertical)
                .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1...3)
            if let amount {
                Text(CalculationEngine.money(amount)).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Сроки выполнения

/// График работ для КП: начало, бригада, суббота и дни каждого этапа; даты считаются по рабочим дням.
struct ProposalScheduleEditor: View {
    @Binding var schedule: ProposalSchedule

    var body: some View {
        DatePicker("Начало работ", selection: $schedule.start, displayedComponents: .date)
        Stepper(value: Binding(get: { schedule.crew }, set: { schedule.crew = $0; schedule.recount() }), in: 1...12) {
            Text("Бригада: \(schedule.crew) чел.")
        }
        Toggle("Работать по субботам", isOn: $schedule.saturdays)
        if schedule.saturdays {
            Text("Шумные работы в субботу во многих регионах ограничены — уточните правила дома и региона.").font(.footnote).foregroundStyle(Theme.muted)
        }
        let spans = schedule.spans()
        ForEach(rows: $schedule.stages) { $stage in
            Stepper(value: $stage.days, in: 0...365) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage.title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                    Text(stageLine(stage, spans: spans)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
        }
        if let last = spans.last {
            LabeledContent("Итого") {
                Text("≈ \(schedule.workDays) раб. дн., до \(last.to.formatted(date: .abbreviated, time: .omitted))").monospacedDigit()
            }
        }
    }

    /// «5 раб. дн. · 12 мая — 16 мая» или «не в графике».
    private func stageLine(_ stage: ProposalSchedule.Stage, spans: [ProposalSchedule.Span]) -> String {
        guard stage.days > 0 else { return "не в графике".tr }
        let index = schedule.stages.filter { $0.days > 0 }.firstIndex { $0.id == stage.id }
        guard let index, spans.indices.contains(index) else { return String(format: "%lld раб. дн.".tr, stage.days) }
        let span = spans[index]
        return String(format: "%lld раб. дн.".tr, stage.days) + " · " + span.from.formatted(.dateTime.day().month()) + " — " + span.to.formatted(.dateTime.day().month())
    }
}
