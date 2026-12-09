import SwiftUI
import PhotosUI

/// «Реквизиты для КП»: the person's company in the header of commercial proposals instead of «СметаПро».
struct ProposalProfileView: View {
    @ObservedObject private var store = ProposalProfileStore.shared
    @State private var logoItem: PhotosPickerItem?

    var body: some View {
        Form {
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
                            Button("Убрать логотип", role: .destructive) { store.setLogo(nil) }.font(.footnote)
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
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .tint(Theme.accent)
        .navigationTitle("Реквизиты для КП")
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

/// Asked right before the PDF: who the proposal is for, the address, the term, taxes, payment stages and schedule —
/// then the document is made and shared.
struct ProposalExportSheet: View {
    let result: DocEstimateResult
    @ObservedObject private var store = ProposalProfileStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var details: ProposalDetails
    @State private var shareFile: SharedFile?
    @State private var failed = false

    init(result: DocEstimateResult) {
        self.result = result
        var details = ProposalDetails(number: ProposalDetails.defaultNumber(for: result))
        let profile = ProposalProfileStore.shared.profile
        details.paymentStages = profile.paymentStages
        // Смета посчитана «без НДС» без уточнений — подпись налога из реквизитов («самозанятый», «в т.ч. НДС»), если она подходит к итогу.
        if result.tax == .noVAT, profile.taxMode != .noVAT, TaxMode.printChoices(for: result).contains(profile.taxMode) { details.taxMode = profile.taxMode }
        _details = State(initialValue: details)
    }

    private var tax: TaxMode { TaxMode.printable(details.taxMode, for: result) }
    private var stagesOK: Bool { details.paymentStages.isEmpty || PaymentStage.isComplete(details.paymentStages) }

    var body: some View {
        NavigationStack {
            Form {
                headerSection
                Section("Предложение") {
                    LabeledContent("Номер") { TextField("Номер", text: $details.number).multilineTextAlignment(.trailing) }
                    TextField("Заказчик: ФИО или компания", text: $details.client)
                    TextField("Адрес объекта", text: $details.address)
                    TextField("Срок работ, например «45 рабочих дней»", text: $details.term)
                }
                Section {
                    Toggle("Материалы построчно", isOn: $details.detailed)
                    Toggle("Примечания сметчика", isOn: $details.includeNotes)
                } footer: {
                    Text("«Материалы построчно» выключено — в смете-приложении только работы, материалы одной суммой по разделу. «Примечания сметчика» — допущения расчёта в конце документа.")
                }
                taxSection
                paymentsSection
                scheduleSection
                executorSection
                actionSection
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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
                    Text(CalculationEngine.money(result.totals.typical.total)).font(.system(.title3, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Налог в КП: итог с НДС сверху — как посчитан; без него — «без НДС», «самозанятый» или «в т.ч. НДС».
    private var taxSection: some View {
        Section {
            let choices = TaxMode.printChoices(for: result)
            if choices.count > 1 {
                Picker("Налоги", selection: Binding(get: { tax }, set: { details.taxMode = $0 })) {
                    ForEach(choices) { mode in Text(mode.title.tr).tag(mode) }
                }
            } else {
                LabeledContent("Налоги", value: tax.title.tr)
            }
            if tax == .vatIncluded {
                LabeledContent("В том числе НДС", value: CalculationEngine.money(result.includedVAT(tax)))
            }
        } footer: {
            if TaxMode.printChoices(for: result).count > 1 {
                Text("Сумма не меняется. Чтобы начислить НДС сверху, пересчитайте смету с нужным налоговым режимом.")
            } else {
                Text("НДС уже начислен в смете — так он и пойдёт в КП.")
            }
        }
    }

    private var paymentsSection: some View {
        Section {
            NavigationLink {
                PaymentStagesEditor(stages: $details.paymentStages, result: result)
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
                details.schedule = on ? ProposalSchedule.suggested(for: result, dayRate: ProposalExportSheet.dayRate(for: result)) : nil
            }).animation())
            if details.schedule != nil {
                ProposalScheduleEditor(schedule: Binding(get: { details.schedule ?? ProposalSchedule.suggested(for: result) }, set: { details.schedule = $0 }))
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

    private var actionSection: some View {
        Section {
            PrimaryButton(title: "Сформировать PDF", icon: "doc.richtext") {
                if let url = CommercialProposalPDF.make(result, profile: store.profile, logo: store.logo, details: details) {
                    Haptics.success()
                    failed = false
                    shareFile = SharedFile(url: url)
                } else {
                    failed = true
                }
            }
            .disabled(details.number.trimmingCharacters(in: .whitespaces).isEmpty || !stagesOK)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            if failed { Text("Не удалось сохранить PDF. Попробуйте ещё раз.").font(.footnote).foregroundStyle(Theme.danger).listRowBackground(Color.clear) }
        }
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
        Form {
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
                    ForEach($stages) { $stage in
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
        .background(Theme.background)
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
                .font(.caption).foregroundStyle(Theme.muted).lineLimit(1...3)
            if let amount {
                Text(CalculationEngine.money(amount)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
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
            Text("Шумные работы в субботу во многих регионах ограничены — уточните правила дома и региона.").font(.caption).foregroundStyle(Theme.muted)
        }
        let spans = schedule.spans()
        ForEach($schedule.stages) { $stage in
            Stepper(value: $stage.days, in: 0...365) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage.title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                    Text(stageLine(stage, spans: spans)).font(.caption).monospacedDigit().foregroundStyle(Theme.muted)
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
