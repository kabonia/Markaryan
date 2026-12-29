import SwiftUI
import PhotosUI

/// «Имя и реквизиты»: как к вам обращаться и чьё имя стоит в шапке предложений, договоров и актов.
struct ProposalProfileView: View {
    @ObservedObject private var store = ProposalProfileStore.shared
    @ObservedObject private var login = LoginCenter.shared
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
                Text(login.me == nil ? "Видно только на этом iPhone. Ниже — данные для документов, их можно не заполнять."
                     : "Имя видят ваши мастера и те, с кем вы делите объект. Ниже — данные для документов, их можно не заполнять.")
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
                            Button("Убрать логотип", role: .destructive) { removeLogo() }.font(.subheadline).buttonStyle(.borderless)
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
                Text("Режим — по умолчанию для новых смет и строка «Налоги» в предложении. Основание для «без НДС» — своими словами, например «Применяем УСН, НДС не облагается»; пусто — «НДС не облагается».")
            }

            Section {
                Text("Реквизиты и логотип хранятся только на этом iPhone.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .tint(Theme.accent)
        .pageTitle(Text("Имя и реквизиты"))
        .helperScreen("Имя и реквизиты")
        .onDisappear { ownName = UserName.clean(ownName) }
        .onChange(of: logoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = await item.seenByNika(), let image = UIImage(data: data) {
                    await MainActor.run { store.setLogo(image) }
                }
                await MainActor.run { logoItem = nil }
            }
        }
    }

    private func removeLogo() {
        let old = store.logo
        store.setLogo(nil)
        UndoCenter.shared.offer("Логотип убран") { ProposalProfileStore.shared.setLogo(old) }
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
    @EnvironmentObject private var app: AppStore
    @ObservedObject private var links = ProposalLinks.shared
    @ObservedObject private var store = ProposalProfileStore.shared
    @ObservedObject private var history = ProposalHistoryStore.shared
    @Environment(\.dismiss) private var dismiss
    /// Реквизиты, заказчик, правки позиций и наценка: записываются сами, закрыли лист — всё на месте.
    @State private var form: ProposalForm
    @State private var shareFile: SharedFile?
    @State private var failed = false
    @State private var generating = false
    /// Сбросили правки — поля с числами строятся заново, иначе в них остались бы старые.
    @State private var fieldsID = UUID()
    /// Комнаты в 3D на странице; nil — не трогали: у сметы по комнатам — есть, у чужой сметы — нет.
    @State private var roomChoice: Bool?
    @State private var sent: ProposalSent?
    @State private var trouble: String?
    /// Подпись на этом экране: сначала исполнитель, потом заказчик.
    @State private var signer: ProposalSigner?
    @State private var makerInk: Data?
    @State private var clientInk: Data?
    /// Печатают условия или ИНН — смета та же: правки к ней заново не применяем.
    @State private var kept = Kept<CurrentKey, DocEstimateResult>()
    @State private var askedClient = false

    /// `key` — номер сметы; у сметы объекта — `ProposalDraftStore.object`, у цены дизайна — `.room`: под ним лежит черновик.
    /// `furnished` — та же смета с мебелью дизайна: включают на листе.
    init(result: DocEstimateResult, furnished: DocEstimateResult? = nil, key: String) { self.init(form: ProposalForm.open(result, furnished: furnished, key: key)) }

    /// «Изменить и выдать новое» и «Сделать копию» из «Выданных».
    init(form: ProposalForm) { _form = State(initialValue: form) }

    private var result: DocEstimateResult { form.result }
    private var details: ProposalDetails { form.details }
    private var edits: ProposalEdits { form.edits }
    /// Смета с правками: из неё предложение, таблица, этапы оплаты и сроки.
    private var current: DocEstimateResult { kept.value(CurrentKey(edits: form.edits, furniture: form.details.furniture)) { form.current } }
    private struct CurrentKey: Equatable { let edits: ProposalEdits; let furniture: Bool }
    private var tax: TaxMode { TaxMode.printable(details.taxMode, for: current) }
    private var stagesOK: Bool { details.paymentStages.isEmpty || PaymentStage.isComplete(details.paymentStages) }
    private var canExport: Bool { !generating && !details.number.trimmingCharacters(in: .whitespaces).isEmpty && stagesOK }

    var body: some View {
        NavigationStack {
            MaketForm {
                headerSection
                Section {
                    LabeledContent("Номер") { TextField("Номер", text: $form.details.number).multilineTextAlignment(.trailing) }
                    numberNote
                    TextField("Срок работ, например «45 рабочих дней»", text: $form.details.term)
                } header: {
                    Text("Предложение")
                } footer: {
                    Text("Номер — следующий по порядку за год; можно вписать свой.")
                }
                customerSection
                Section {
                    Toggle("Материалы построчно", isOn: $form.details.detailed)
                    Toggle("Примечания сметчика", isOn: $form.details.includeNotes)
                } footer: {
                    Text("«Материалы построчно» выключено — в смете-приложении только работы, материалы одной суммой по разделу. «Примечания сметчика» — допущения расчёта в конце документа.")
                }
                pageSection
                pricesSection
                taxSection
                paymentsSection
                scheduleSection
                executorSection
                historySection
                tableSection
            }
            .maketPinned { bar }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background { MeshBackground() }
            .tint(Theme.accent)
            .pageTitle("Предложение заказчику")
            .windowBar { dismiss() }
            .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
            .sheet(item: $sent) { ProposalSentSheet(sent: $0) }
            .sheet(item: $signer, onDismiss: nextSigner) { signature($0) }
            .alert("Ссылка не получилась", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {
                Button("Сделать PDF") { makePDF() }
                Button("Понятно", role: .cancel) {}
            } message: { Text(verbatim: trouble ?? "") }
            .task(id: form) {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { form.save() }
            }
            .onDisappear { form.save() }
        }
    }

    private var headerSection: some View {
        Section {
            ProposalPaper(result: current, details: details, profile: store.profile, logo: store.logo, was: result.totals.typical.total)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if form.isChanged {
                HStack {
                    Label("Правки сохранены", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(Theme.success)
                    Spacer(minLength: 8)
                    Button("Начать заново") { reset { $0.restart() } }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            if !form.waiting.isEmpty {
                Text(String(format: "Правки строк, которых сейчас нет в смете: %lld — вернутся вместе с ними".tr, form.waiting.count))
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        } footer: {
            Text("Бесплатно. Нужны только номер и этапы оплаты, вместе 100 % — остальное можно оставить как есть.")
        }
    }

    private func reset(_ change: (inout ProposalForm) -> Void) {
        let old = form
        change(&form)
        fieldsID = UUID()
        // «Отменить» успеют нажать и после того, как лист закроют: прежние правки — и на экран, и на диск.
        UndoCenter.shared.offer("Правки предложения сброшены") {
            form = old
            fieldsID = UUID()
            old.save()
        }
    }

    /// Под этим номером предложение уже выдано: человек сам решает, заменить его или выдать новое. Подписанное не заменить.
    @ViewBuilder private var numberNote: some View {
        if history.isIssued(details.number) {
            let isSigned = history.records.first { $0.number == details.number }?.isSigned == true
            VStack(alignment: .leading, spacing: 4) {
                Text(isSigned ? "Этот номер подписан — с правками предложение уйдёт под следующим" : "Такой номер уже выдан — прежнее предложение заменится")
                    .font(.subheadline).foregroundStyle(Theme.warning)
                Button("Взять следующий") { Haptics.selection(); form.details.number = ProposalNumbering.peek() }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
    }

    /// Заказчик: запоминается в журнале КП, прошлого заказчика можно подставить.
    private var customerSection: some View {
        Section {
            TextField("Заказчик: ФИО или компания", text: $form.details.client)
            TextField("Телефон заказчика", text: $form.details.clientPhone)
                .keyboardType(.phonePad)
            TextField("Эл. почта заказчика", text: $form.details.clientEmail)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Адрес объекта", text: $form.details.address)
            let recent = history.recentCustomers
            if !recent.isEmpty {
                Menu {
                    ForEach(recent, id: \.self) { customer in
                        Button(customer.summary) { form.details.customer = customer; Haptics.selection() }
                    }
                } label: {
                    Label("Прошлые заказчики", systemImage: "clock.arrow.circlepath")
                }
            }
        } header: {
            Text("Заказчик")
        } footer: {
            Text("Заказчик запоминается на этом iPhone — в следующий раз вписывать его не нужно.")
        }
    }

    /// Правка позиций, своих цен и наценки перед КП: смета не меняется, меняется только это КП.
    private var pricesSection: some View {
        Section {
            NavigationLink {
                ProposalItemsEditor(result: result, edits: $form.edits, fieldsID: fieldsID) { reset { $0.edits.items = [:] } }
            } label: {
                LabeledContent("Позиции и цены", value: edits.items.isEmpty ? "Как в смете".tr : String(format: "Исправлено: %lld".tr, edits.editedCount))
            }
            if let goods = form.furnished?.sections.last?.total {
                Toggle(isOn: Binding(get: { details.furniture }, set: { on in Haptics.selection(); form.setFurniture(on); fieldsID = UUID() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("С мебелью из дизайна")
                        Text(CalculationEngine.money(goods)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            LabeledContent("Наценка, %") {
                // Число принимается сразу, пока пишут: «Сделать PDF» внизу не ждёт, когда закроют клавиатуру.
                ProposalNumberField(placeholder: "0", value: Binding(get: { form.edits.markup == 0 ? nil : form.edits.markup },
                                                                    set: { form.edits.markup = min(1000, max(-100, $0 ?? 0)) }),
                                    keyboard: .numbersAndPunctuation)
                    .id(fieldsID)
            }
            let unpriced = current.proposalUnpricedCount
            if unpriced > 0 {
                Label(String(format: "Без цены: %lld — в предложении будет «—» и «цена уточняется»".tr, unpriced), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if edits != ProposalEdits() {
                Button("Сбросить правки", role: .destructive) { reset { $0.edits = ProposalEdits() } }
            }
        } header: {
            Text("Цены")
        } footer: {
            Text("Правки — только в этом предложении, смета не меняется. Наценка — на все цены, кроме введённых вручную; со знаком минус — скидка.")
        }
    }

    /// Налог в КП. НДС сверху (22 %, УСН 5 % / 7 %) пересчитывает итог; «без НДС», «самозанятый», «в т.ч. НДС» — только подпись.
    private var taxSection: some View {
        Section {
            Picker("Налоги", selection: Binding(get: { tax }, set: { mode in form.edits.taxMode = mode; form.details.taxMode = mode })) {
                ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
            }
            if tax.addsOnTop {
                LabeledContent("НДС", value: CalculationEngine.money(current.totals.typical.vat))
            }
            if tax == .vatIncluded {
                LabeledContent("В том числе НДС", value: CalculationEngine.money(current.includedVAT(tax)))
            }
        } footer: {
            Text("НДС сверху (22 %, УСН 5 % или 7 %) пересчитывает итог. «Без НДС», «Самозанятый» и «в том числе» сумму не меняют. Смета при этом не меняется.")
        }
    }

    private var paymentsSection: some View {
        Section {
            NavigationLink {
                PaymentStagesEditor(stages: $form.details.paymentStages, result: current)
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
            Text("Таблица этапов с суммами и суммой прописью. Пусто — будет текст «Порядок оплаты» из реквизитов.")
        }
    }

    private var scheduleSection: some View {
        Section {
            Toggle("Показать сроки работ", isOn: Binding(get: { details.schedule != nil }, set: { on in
                form.details.schedule = on ? suggestedSchedule : nil
            }).animation())
            if details.schedule != nil {
                ProposalScheduleEditor(schedule: Binding(get: { details.schedule ?? suggestedSchedule }, set: { form.details.schedule = $0 }))
            }
        } header: {
            Text("Сроки выполнения")
        } footer: {
            Text("Дни этапов — ориентир, их можно поправить. Праздники учтены, переносы выходных — нет.")
        }
    }

    /// Смета комнат — с той же бригадой, что в «Сколько займёт».
    private var suggestedSchedule: ProposalSchedule {
        ProposalSchedule.suggested(for: current, crew: current.roomsEstimate == nil ? 3 : app.objectPriceSettings.crew, dayRate: ProposalExportSheet.dayRate(for: result))
    }

    /// День мастера в городе сметы: московский ориентир × коэффициент региона.
    static func dayRate(for r: DocEstimateResult) -> Double {
        let factor = RegionPriceFactor.factor(regionName: nil, city: r.city)
        return (ProposalSchedule.moscowDayRate * (factor > 0 ? factor : 1) / 100).rounded() * 100
    }

    private var executorSection: some View {
        Section {
            NavigationLink { ProposalProfileView().environment(\.windowTop, false) } label: {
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
                    LabeledContent("Выданные", value: "\(history.records.count)")
                }
            }
        }
    }

    // MARK: Страница по ссылке

    private var tiers: [(tier: ProposalTier, result: DocEstimateResult)] { ProposalTiers.options(current) }

    /// Комнаты для 3D: дизайн одной комнаты — она одна, смета объекта — все.
    private var plans: [FloorPlan] {
        let all = app.floorPlans
        return all.first { ProposalDraftStore.room($0.id) == form.key }.map { [$0] } ?? all
    }
    private var ofRooms: Bool { form.key.hasPrefix("object-") || form.key.hasPrefix("room-") || form.key == "rooms" }
    private var showsRoom: Bool { !plans.isEmpty && (roomChoice ?? ofRooms) }

    @ViewBuilder private var pageSection: some View {
        let options = tiers, canChoose = options.count > 1
        Section {
            Toggle(isOn: $form.details.threePrices.animation(.snappy)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Три цены на выбор")
                    if !canChoose { Text("В смете нет разброса цен материалов — выбирать не из чего.").font(.footnote).foregroundStyle(Theme.muted) }
                }
            }
            .disabled(!canChoose)
            if canChoose, details.threePrices {
                ForEach(options, id: \.tier) { option in
                    LabeledContent {
                        Text(verbatim: CalculationEngine.money(option.result.totals.typical.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    } label: {
                        Text(option.tier.title.tr)
                        Text(option.tier.note.tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            if !plans.isEmpty { Toggle("Комната в 3D", isOn: Binding(get: { showsRoom }, set: { roomChoice = $0 })) }
        } header: {
            Text("Страница по ссылке")
        } footer: {
            Text("Заказчик смотрит в браузере, без приложения: цена, сроки, платежи и подпись пальцем. Вы увидите, что он открыл и где задержался. Ссылка живёт 60 дней.")
        }
    }

    private func sendLink() {
        guard canExport, links.step == nil else { return }
        let going = form, plans = showsRoom ? plans : [], profile = store.profile
        Task {
            do {
                let made = try await links.send(going, plans: plans, profile: profile)
                // Пока страница уходила, могли править дальше: это уже следующее предложение.
                if form == going { form = made.form }
                Haptics.success()
                sent = ProposalSent(url: made.url, client: going.details.client, note: plans.isEmpty || made.hasRoom ? nil : "Комната в 3D не собралась — ссылка ушла без неё.")
            } catch is CancellationError {} catch {
                Haptics.warning()
                trouble = error.localizedDescription
            }
        }
    }

    // MARK: Подписать на этом экране

    private func signature(_ who: ProposalSigner) -> some View {
        let sum = CalculationEngine.money(current.totals.typical.total)
        let title = who == .maker ? "Подпись исполнителя".tr : String(format: "Подпись заказчика: %@".tr, sum)
        return SignatureSheet(title: title) { png in
            if who == .maker { makerInk = png } else { clientInk = png }
        }
        .presentationDetents([.medium, .large])
    }

    /// Закрылся лист исполнителя — передайте iPhone заказчику; обе есть — PDF с датой.
    private func nextSigner() {
        guard let maker = makerInk else { return }
        guard let client = clientInk else {
            if !askedClient { askedClient = true; signer = .client } else { (makerInk, askedClient) = (nil, false) }
            return
        }
        (makerInk, clientInk, askedClient) = (nil, nil, false)
        makeSigned(maker, client)
    }

    private func makeSigned(_ maker: Data, _ client: Data) {
        guard canExport else { failed = true; return }
        let going = numbered(), number = going.details.number
        guard let first = ProposalRecord.keep(maker, number: number, ext: "png"), let second = ProposalRecord.keep(client, number: number, ext: "png") else { failed = true; return }
        generating = true
        failed = false
        let now = Date(), profile = store.profile, name = going.details.client.trimmingCharacters(in: .whitespaces)
        let signs = ProposalSigns(maker: .init(file: first, name: ProposalLinks.makerName(profile), at: now), client: .init(file: second, name: name, at: now))
        Task {
            let url = await ProposalLinks.paper(going.current, going.details, signs, profile: profile, logo: store.logo)
            generating = false
            guard let url else { failed = true; return }
            let record = issue(going, pdf: url)
            history.change(record.id) { next in
                next.signs = signs
                next.answer = .accepted
            }
            Haptics.success()
            shareFile = SharedFile(url: url)
        }
    }

    private var tableSection: some View {
        Section {
            Button { signer = .maker } label: { Label("Подписать вдвоём на этом iPhone", systemImage: "signature").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
                .disabled(!canExport)
            Button { makeCSV() } label: { Label("Таблица Excel", systemImage: "tablecells").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
                .disabled(!canExport)
        }
    }

    private var bar: some View {
        VStack(spacing: 8) {
            if failed { Text("Не удалось сохранить файл. Попробуйте ещё раз.").font(.subheadline).foregroundStyle(Theme.danger) }
            PrimaryButton(title: links.step ?? "Отправить ссылкой", icon: "link") { sendLink() }
                .disabled(links.step != nil)
                .maketDisabled(exportBlockReason, dims: false)
            MaketButton(title: generating ? "Готовим PDF…" : "Сделать PDF", icon: "doc.richtext", primary: false, fill: true) { makePDF() }
                .disabled(generating)
                .maketDisabled(exportBlockReason, dims: false)
        }
    }

    /// Почему КП нельзя сформировать — простыми словами (nil — можно или уже готовится).
    private var exportBlockReason: String? {
        if details.number.trimmingCharacters(in: .whitespaces).isEmpty { return "Впишите номер предложения." }
        if !stagesOK { return "Сумма этапов оплаты должна быть 100 % — поправьте «Этапы оплаты»." }
        return nil
    }

    /// Форма под своим номером: подписанное и то, что заказчик ещё открывает по ссылке, файл с правками не заменяет — берёт следующий.
    private func numbered() -> ProposalForm {
        form.details.number = ProposalRecord.number(for: form, in: history.records, next: ProposalNumbering.peek())
        return form
    }

    /// В «Выданные» — то, что ушло в файл: пока он готовился, могли править дальше.
    @discardableResult
    private func issue(_ going: ProposalForm, pdf: URL? = nil, table: URL? = nil) -> ProposalRecord {
        var done = going
        let record = history.issue(&done, pdf: pdf, table: table)
        if form == going { form = done }
        return record
    }

    /// PDF рисуется в фоне (две проходки — для «стр. N из M»), экран не замирает; результат — на главном потоке.
    private func makePDF() {
        guard canExport else { return }
        // Подписали и ничего не поменяли — отдаём лист с подписями, а не чистый вместо него.
        if let done = ProposalRecord.same(form, in: history.records), done.isSigned, let url = done.pdfURL { shareFile = SharedFile(url: url); return }
        generating = true
        failed = false
        let going = numbered(), profile = store.profile, logo = store.logo
        Task {
            let url = await Task.detached(priority: .userInitiated) {
                CommercialProposalPDF.make(going.current, profile: profile, logo: logo, details: going.details)
            }.value
            await MainActor.run {
                generating = false
                guard let url else { failed = true; return }
                issue(going, pdf: url)
                Haptics.success()
                shareFile = SharedFile(url: url)
            }
        }
    }

    private func makeCSV() {
        guard canExport else { return }
        let going = numbered()
        if let url = ProposalCSV.make(going.current, details: going.details) {
            failed = false
            issue(going, table: url)
            Haptics.success()
            shareFile = SharedFile(url: url)
        } else {
            failed = true
        }
    }
}

/// Первый лист предложения, как его увидит заказчик: чьё, на что, разделы, итог, гарантия и оплата. Меняется вместе с анкетой.
struct ProposalPaper: View {
    let result: DocEstimateResult
    let details: ProposalDetails
    let profile: ProposalProfile
    let logo: UIImage?
    /// Сколько в смете без правок.
    var was: Double? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var maker: String { profile.isFilled ? profile.company : Brand.name }
    private var total: Double { result.totals.typical.total }
    private var rows: [(title: String, sum: Double)] {
        let all = result.sections.map { (title: $0.title.tr, sum: $0.total) }
        var out = all.count > 7 ? Array(all.prefix(6)) : all
        if all.count > 7 { out.append((title: String(format: "Ещё разделов: %lld".tr, all.count - 6), sum: all.dropFirst(6).reduce(0) { $0 + $1.sum })) }
        let rest = total - all.reduce(0) { $0 + $1.sum }
        if abs(rest) >= 1 { out.append((title: "Доставка, запас и налоги".tr, sum: rest)) }
        return out
    }
    @ViewBuilder private var number: some View {
        if !details.number.isEmpty { Text(verbatim: "№\u{00A0}" + details.number).font(.footnote).foregroundStyle(PaperTone.muted).lineLimit(1).minimumScaleFactor(0.7) }
    }

    private var foot: String {
        let pay = details.paymentStages.isEmpty ? profile.paymentTerms : PaymentStagesEditor.summary(details.paymentStages)
        return [profile.warranty, pay].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        PaperCard {
            HStack(spacing: 12) {
                Group {
                    if let logo { Image(uiImage: logo).resizable().scaledToFit() } else {
                        Text(verbatim: MWAvatar.initials(maker)).font(.callout.weight(.bold)).foregroundStyle(PaperTone.ink)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.fill)
                    }
                }
                .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: maker).font(.subheadline.weight(.bold)).foregroundStyle(PaperTone.ink).wholeWords(maker)
                    if !result.city.isEmpty { Text(verbatim: result.city).font(.footnote).foregroundStyle(PaperTone.muted) }
                    if typeSize.isBig { number }
                }
                Spacer(minLength: 6)
                if !typeSize.isBig { number.layoutPriority(1) }
            }
            Text(result.title.tr).maketFont(20, .bold, relativeTo: .title3).tracking(-0.3).foregroundStyle(PaperTone.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14).padding(.bottom, 8)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                PaperLine()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: row.title).font(.subheadline).foregroundStyle(PaperTone.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(verbatim: CalculationEngine.format(row.sum.rounded())).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(PaperTone.ink).lineLimit(1).fixedSize()
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
            }
            PaperTotal(title: "Итого", sum: CalculationEngine.money(total))
            if let was, abs(was - total) > 0.5 {
                Text(String(format: "В смете: %@".tr, CalculationEngine.money(was))).font(.footnote).monospacedDigit().foregroundStyle(PaperTone.muted).padding(.top, 4)
            }
            if !foot.isEmpty { Text(verbatim: foot).font(.footnote).foregroundStyle(PaperTone.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
        }
    }
}

// MARK: - Позиции и цены

/// Позиции сметы для КП: название, количество и своя цена работы за единицу. Правки — только для этого КП.
struct ProposalItemsEditor: View {
    let result: DocEstimateResult
    @Binding var edits: ProposalEdits
    /// «Сбросить» строит поля заново: иначе в них остались бы старые числа.
    let fieldsID: UUID
    let reset: () -> Void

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
        .pageTitle("Позиции и цены")
        .toolbar {
            if !edits.items.isEmpty { Button("Сбросить", action: reset) }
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
    private var price: Double? { original.price?.hasPrice == true ? original.price?.typical : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Наименование", text: Binding(get: { edit?.name ?? original.name }, set: { value in
                edits.update(key) { $0.name = value == original.name ? nil : value }
            }), axis: .vertical)
            .font(.subheadline.weight(.semibold)).lineLimit(1...3)
            HStack(spacing: 8) {
                Text("Кол-во").font(.footnote).foregroundStyle(Theme.muted)
                ProposalNumberField(placeholder: CalculationEngine.inputText(original.quantity), value: Binding(get: { edit?.quantity ?? original.quantity }, set: { value in
                    edits.update(key) { $0.quantity = value == original.quantity ? nil : value }
                }))
                .frame(maxWidth: 90)
                Text(original.unit).font(.footnote).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text("Цена, ₽").font(.footnote).foregroundStyle(Theme.muted)
                ProposalNumberField(placeholder: price.map { CalculationEngine.inputText($0) } ?? "—", value: Binding(get: { edit?.price ?? price }, set: { value in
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
        var materials = 0.0
        for item in shown.materials { materials += item.sum ?? 0 }
        for item in shown.machines { materials += item.sum ?? 0 }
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
    private let keyboard: UIKeyboardType

    init(placeholder: String, value: Binding<Double?>, keyboard: UIKeyboardType = .decimalPad) {
        self.placeholder = placeholder
        self.keyboard = keyboard
        _value = value
        _text = State(initialValue: value.wrappedValue.map { CalculationEngine.inputText($0) } ?? "")
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .onChange(of: text) { _, new in
                let trimmed = new.trimmingCharacters(in: .whitespaces)
                value = trimmed.isEmpty ? nil : CalculationEngine.parse(trimmed)
            }
    }
}

// MARK: - Ссылка готова

private enum ProposalSigner: String, Identifiable {
    case maker, client
    var id: String { rawValue }
}

struct ProposalSent: Identifiable {
    let url: String
    var client = ""
    /// Русский ключ: чего на странице не хватает.
    var note: String?
    var id: String { url }

    /// Готовые слова вместе со ссылкой.
    var message: String {
        let person = client.trimmingCharacters(in: .whitespacesAndNewlines)
        let hello = person.isEmpty ? "Здравствуйте!".tr : String(format: "Здравствуйте, %@!".tr, person)
        return hello + " " + "Предложение: цена, сроки и подпись — по ссылке, приложение не нужно.".tr + "\n" + url
    }
}

struct ProposalSentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let sent: ProposalSent
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ссылка готова").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text((sent.note ?? "Откроет заказчик — придёт уведомление. Подписал — оно тоже придёт.").tr).font(.body).foregroundStyle(Theme.muted)
            }
            Text(verbatim: sent.url).font(.callout).foregroundStyle(Theme.ink).lineLimit(2).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14).softCard()
            ShareLink(item: sent.message) { MaketButtonFace(title: "Отправить заказчику", icon: "paperplane", kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketButtonRow {
                MaketButton(title: copied ? "Скопировано" : "Скопировать", icon: copied ? "checkmark" : "doc.on.doc", primary: false, fill: true) {
                    UIPasteboard.general.string = sent.url
                    Haptics.success()
                    copied = true
                }
                MaketButton(title: "Посмотреть", icon: "safari", primary: false, fill: true) { if let url = URL(string: sent.url + "#own") { UIApplication.shared.open(url) } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .screenBackground()
        .presentationDetents([.height(380), .large])
        .presentationDragIndicator(.visible)
        // Ссылка ушла — теперь понятно, зачем уведомления: спрашиваем один раз.
        .onDisappear { if !ScreenshotMode.active { TaskReminders.askIfNeeded() } }
    }
}

// MARK: - Выданные

/// «Выданные»: касание — PDF, а у ссылки — страница; «Ещё» — отправить, таблица, изменить и выдать новое, копия, удалить. Хранится только на этом iPhone.
struct ProposalHistoryView: View {
    @ObservedObject private var history = ProposalHistoryStore.shared
    @ObservedObject private var links = ProposalLinks.shared
    @ObservedObject private var profile = ProposalProfileStore.shared
    @Environment(\.openURL) private var openURL
    @State private var file: SharedFile?
    @State private var editing: Editing?
    @State private var signing: ProposalRecord?
    @State private var trouble: String?

    private struct Editing: Identifiable {
        let id = UUID()
        let form: ProposalForm
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if history.records.isEmpty, links.elsewhere.isEmpty {
                    MaketEmptyState(symbol: "tray", title: "Пока ничего не выдавали", text: "Отправите предложение — оно появится здесь: видно, открыл ли его заказчик, можно изменить или скопировать.")
                }
                if let signed = history.records.first(where: { $0.link?.waitsForMaker == true }) { countersign(signed) }
                if let late = ProposalRecord.toRemind(history.records) { remind(late.record, days: late.days) }
                if !history.records.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(history.records.enumerated()), id: \.element.id) { index, record in
                            if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 72) }
                            row(record)
                        }
                    }
                    .softCard()
                }
                if !links.elsewhere.isEmpty { elsewhere }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Выданные")
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .sheet(item: $editing) { ProposalExportSheet(form: $0.form) }
        .sheet(item: $signing) { record in
            SignatureSheet(title: "Подпись исполнителя".tr) { png in sign(record, png) }.presentationDetents([.medium, .large])
        }
        .alert("Копия не ушла", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) { Button("Понятно", role: .cancel) {} } message: { Text(verbatim: trouble ?? "") }
        .task { await links.refresh() }
        .refreshable { await links.refresh() }
    }

    /// Страница живёт, а записи о ней здесь нет: видно, чем кончилось, и можно открыть саму страницу.
    private var elsewhere: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("С другого iPhone").padding(.top, 8)
            Text("Подписать и отправить копию можно на том iPhone, где делали предложение.").captionStyle().fixedSize(horizontal: false, vertical: true)
            MaketActionGroup {
                ForEach(links.elsewhere) { item in
                    let who = item.state.signed?.name ?? item.client
                    MaketActionRow(symbol: "doc.text", title: [who, item.title].filter { !$0.isEmpty }.joined(separator: ", "),
                                   detail: [item.number, outcome(item.state)].filter { !$0.isEmpty }.joined(separator: " · "),
                                   separator: item.id != links.elsewhere.last?.id) { openURL(item.page) }
                }
            }
        }
    }

    private func outcome(_ state: ProposalState) -> String {
        if let signed = state.signed { return "подписано".tr + " · " + CalculationEngine.money(signed.total) }
        return (state.opens > 0 ? "ждём ответа" : "ссылку ещё не открывали").tr
    }

    /// Заказчик подписал: остаётся наша подпись — и копия у обоих.
    private func countersign(_ record: ProposalRecord) -> some View {
        let signed = record.link?.state.signed, who = signed?.name ?? name(record)
        let day = (signed?.at ?? record.date).formatted(date: .long, time: .shortened).replacingOccurrences(of: " ", with: "\u{00A0}")
        let what = [record.link?.signedTier.map { "«" + $0.title.tr + "»" }, CalculationEngine.money(record.total), day].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "%@: подписано".tr, who)).font(.cardTitle).foregroundStyle(Theme.ink)
            Text(verbatim: what).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            if record.signs?.maker == nil {
                PrimaryButton(title: links.step ?? "Подписать и отправить копию", icon: "signature") { signing = record }.disabled(links.step != nil)
            } else {
                PrimaryButton(title: links.step ?? "Отправить копию ещё раз", icon: "arrow.clockwise") {
                    Task { do { try await links.resend(record); Haptics.success() } catch { trouble = error.localizedDescription } }
                }
                .disabled(links.step != nil)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func sign(_ record: ProposalRecord, _ png: Data) {
        Task {
            do {
                guard let url = try await links.countersign(record, png: png, profile: profile.profile, logo: profile.logo) else { trouble = "Не удалось сохранить файл. Попробуйте ещё раз.".tr; return }
                Haptics.success()
                file = SharedFile(url: url)
            } catch {
                Haptics.warning()
                trouble = error.localizedDescription
            }
        }
    }

    private func row(_ record: ProposalRecord) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Button {
                if let url = record.pdfURL ?? record.tableURL { open(url) } else if let link = record.link, !link.isOver(), let url = URL(string: link.url + "#own") { UIApplication.shared.open(url) }
            } label: { face(record) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(record.pdfURL == nil && record.tableURL == nil && record.link?.isOver() != false)
            Menu { menu(record) } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Ещё"))
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 12)
    }

    private func name(_ record: ProposalRecord) -> String {
        let name = record.customer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? record.number : name
    }

    /// Кому, на что и сколько; справа — чем кончилось.
    private func face(_ record: ProposalRecord) -> some View {
        HStack(spacing: 12) {
            MWAvatar(name: name(record), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name(record) + ", " + record.estimateTitle.tr).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: CalculationEngine.money(record.total) + " · " + about(record)).font(.subheadline).foregroundStyle(Theme.muted)
                if let seen = seen(record) { Text(verbatim: seen).font(.subheadline).foregroundStyle(Theme.muted) }
                stamp(record)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Что было по ссылке: открывал ли и на чём задержался.
    private func seen(_ record: ProposalRecord) -> String? {
        guard let link = record.link, link.state.signed == nil else { return nil }
        if link.isOver() { return "ссылка больше не открывается".tr }
        guard link.state.opens > 0 else { return "ссылку ещё не открывали".tr }
        let opened = link.state.openedAt.map { String(format: "открывали %@".tr, ObjectPeople.when($0)) } ?? String(format: "открывали: %lld".tr, link.state.opens)
        return [opened, ProposalPlace.title(link.state.place)?.tr].compactMap { $0 }.joined(separator: " · ")
    }

    private func about(_ record: ProposalRecord) -> String {
        switch record.stage() {
        case .waiting(0): return "отправлено сегодня".tr
        case .silent(let days): return String(format: "молчит, дней: %lld".tr, days)
        default: return record.date.formatted(date: .abbreviated, time: .omitted).replacingOccurrences(of: " ", with: "\u{00A0}")
        }
    }

    @ViewBuilder private func stamp(_ record: ProposalRecord) -> some View {
        switch record.stage() {
        case .accepted: StatusTag(record.link?.state.signed != nil || record.signs?.client != nil ? "подписано" : "принято", kind: .success)
        case .declined: StatusTag("отказ", kind: .neutral)
        case .waiting: StatusTag("ждём ответа", kind: .neutral)
        case .silent: StatusTag("напомнить", kind: .warning)
        }
    }

    /// Молчит пять дней — готовые слова одним касанием.
    private func remind(_ record: ProposalRecord, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "%@ молчит, дней: %lld".tr, name(record), days)).font(.cardTitle).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("Напомните: часто предложение просто потерялось в сообщениях.").font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            MaketButtonRow {
                ShareLink(item: reminder(record)) { MaketButtonFace(title: "Напомнить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.97))
                Menu { answers(record) } label: { MaketButtonFace(title: "Уже ответил", icon: "checkmark", kind: .second) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }

    private func reminder(_ record: ProposalRecord) -> String {
        let person = record.customer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hello = person.isEmpty ? "Здравствуйте!".tr : String(format: "Здравствуйте, %@!".tr, person)
        let what = String(format: "Это о предложении %@ от %@ на %@. Удалось посмотреть? Отвечу на вопросы.".tr,
                          record.number, record.date.formatted(date: .long, time: .omitted), CalculationEngine.money(record.total))
        return hello + " " + what
    }

    @ViewBuilder private func answers(_ record: ProposalRecord) -> some View {
        if record.answer != .accepted { Button { answer(record, .accepted) } label: { Label("Заказчик согласен", systemImage: "checkmark.circle") } }
        if record.answer != .declined { Button { answer(record, .declined) } label: { Label("Заказчик отказался", systemImage: "xmark.circle") } }
        if record.answer != nil { Button { answer(record, nil) } label: { Label("Ещё не ответил", systemImage: "clock") } }
    }

    private func answer(_ record: ProposalRecord, _ value: ProposalRecord.Answer?) {
        Haptics.selection()
        withAnimation(.snappy) { history.answered(record.id, value) }
    }

    /// Старые записи знают только свой PDF: изменить и скопировать их не из чего.
    @ViewBuilder private func menu(_ record: ProposalRecord) -> some View {
        if let link = record.link, !link.isOver() {
            ShareLink(item: ProposalSent(url: link.url, client: record.customer.name).message) { Label("Отправить ссылку", systemImage: "link") }
            if let url = URL(string: link.url + "#own") { Link(destination: url) { Label("Открыть страницу", systemImage: "safari") } }
        }
        if let url = record.pdfURL { Button { open(url) } label: { Label(record.link == nil ? "Отправить" : "Отправить PDF", systemImage: "paperplane") } }
        if let url = record.tableURL { Button { open(url) } label: { Label("Таблица Excel", systemImage: "tablecells") } }
        if record.draftURL != nil {
            Button { edit(record, copy: false) } label: { Label("Изменить и выдать новое", systemImage: "square.and.pencil") }
            Button { edit(record, copy: true) } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
        }
        Divider()
        answers(record)
        Divider()
        if record.link?.key != nil, record.link?.isOver() == false {
            Button(role: .destructive) {
                Task { if await links.close(record) { Haptics.success() } else { trouble = ProposalLinks.Failure.offline.localizedDescription } }
            } label: { Label("Закрыть ссылку", systemImage: "link.badge.plus") }
        }
        Button(role: .destructive) {
            if let link = record.link { links.hide(link.id) }
            if let index = history.records.firstIndex(where: { $0.id == record.id }) { history.remove(atOffsets: IndexSet(integer: index)) }
        } label: { Label("Удалить", systemImage: "trash") }
    }

    private func open(_ url: URL?) { if let url { file = SharedFile(url: url) } }

    private func edit(_ record: ProposalRecord, copy: Bool) {
        if let form = ProposalForm.reopen(record, copy: copy) { editing = Editing(form: form) }
    }
}

// MARK: - «Предложение заказчику»: из какой сметы

/// Из какой сметы сделать предложение, что уже выдано и чьи реквизиты в шапке.
struct ProposalPage: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared
    @ObservedObject private var history = ProposalHistoryStore.shared
    @ObservedObject private var profile = ProposalProfileStore.shared
    @State private var making: Making?
    @State private var quote: RepairQuote?

    private struct Making: Identifiable {
        /// Имя черновика (`ProposalDraftStore`).
        let id: String
        let result: DocEstimateResult
        var furnished: DocEstimateResult? = nil
    }

    private var empty: Bool { center.saved.isEmpty && store.floorPlans.isEmpty }
    private var waits: Bool { history.records.contains { $0.link?.waitsForMaker == true } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if waits { MaketActionGroup { issued } }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Из какой сметы?").screenTitleStyle().accessibilityAddTraits(.isHeader)
                    Text("если вы мастер: наценка, сроки и подпись — ссылкой или в PDF").captionStyle()
                }
                if empty {
                    MaketEmptyState(clip: "smeta", title: "Смет пока нет", text: "Посчитайте ремонт, дом или навес — и отправьте заказчику предложение.")
                    PriceChoices()
                } else {
                    estimates
                }
                MaketActionGroup {
                    if !waits { issued }
                    PlaceRow(.requisites, "building.2", "Реквизиты", profile.profile.isFilled ? profile.profile.company : "ваше имя или компания — в шапке предложения", last: true)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Предложение заказчику")
        .helperScreen("Предложение заказчику")
        .task(id: store.quoteKey) {
            let next = await store.objectQuoteLater()
            if !Task.isCancelled { quote = next }
        }
        .sheet(item: $making) { ProposalExportSheet(result: $0.result, furnished: $0.furnished, key: $0.id) }
    }

    private var issued: some View {
        NavigationLink { ProposalHistoryView() } label: {
            MaketActionRowLabel(symbol: "tray.full", title: "Выданные", detail: waits ? "ждёт вашей подписи" : "отправить ещё раз, изменить, сделать копию",
                                value: history.records.isEmpty ? nil : "\(history.records.count)", separator: !waits)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var estimates: some View {
        MaketActionGroup {
            if let quote, !quote.isEmpty {
                MaketActionRow(symbol: "square.grid.2x2", title: "Ремонт по комнатам", detail: MoneyText.short(quote.total.typical), separator: !center.saved.isEmpty, clip: "apartment") {
                    let rooms = store.quoteRooms()
                    let made = store.roomsProposal(quote, rooms: rooms)
                    making = Making(id: store.activeProjectID.map(ProposalDraftStore.object) ?? "rooms", result: made.result, furnished: made.furnished)
                }
            }
            ForEach(center.saved) { item in
                MaketActionRow(symbol: SmetaKind.symbol(item.own), title: item.title, detail: MoneyText.short(item.total),
                               separator: item.id != center.saved.last?.id) {
                    if let result = center.chosenResult(item.id) { making = Making(id: item.id, result: result) }
                }
            }
        }
    }
}

// MARK: - Этапы оплаты

/// Этапы оплаты: шаблон, этапы с долями и условиями, гарантийное удержание; сумма долей должна быть 100 %.
struct PaymentStagesEditor: View {
    @Binding var stages: [PaymentStage]
    /// Смета КП: суммы этапов и шаблон «по разделам». nil — график по умолчанию в реквизитах.
    var result: DocEstimateResult? = nil
    /// Этапы для предложения заказчику; false — график объекта: слов про реквизиты там нет.
    var isProposal = true

    private func clear() {
        let old = stages, list = $stages
        stages = []
        UndoCenter.shared.offer("Этапы оплаты очищены") { list.wrappedValue = old }
    }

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
                    Button("Очистить график", role: .destructive) { clear() }
                }
            } footer: {
                if isProposal { Text("Пусто — будет текст «Порядок оплаты» из реквизитов.") }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background { MeshBackground() }
        .tint(Theme.accent)
        .pageTitle("Этапы оплаты")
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
        if !spans.isEmpty {
            LabeledContent("Итого") {
                Text(String(format: "от %lld до %lld раб. дн.".tr, schedule.workDays, schedule.workDaysLate)).monospacedDigit()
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
