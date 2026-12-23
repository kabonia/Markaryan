import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Hub: new estimate, jobs in progress, saved estimates

/// Пояснение к «АР, КР, ТЗ» — для кнопки «i» на экранах сметы по документам.
private let docTermsText = "АР — архитектурные решения: планы этажей с размерами, разрезы, фасады, ведомости отделки и проёмов. КР — конструктивные решения: фундамент, стены, перекрытия, арматура. ТЗ — техническое задание: список работ своими словами. Подойдёт и готовая смета подрядчика в Excel."

struct DocEstimateHubView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    KickerLabel("Сметный отдел ИИ", icon: "sparkles")
                    Text("Смета по документам").screenTitleStyle()
                    Text("Загрузите чертежи, задание или готовую смету — ИИ снимет объёмы, посчитает материалы и цены вашего города и проверит себя на пропуски.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                NavigationLink { DocEstimateNewView() } label: {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: -10) {
                            GradientIconTile("doc.richtext.fill", palette: .blue, size: 50)
                            GradientIconTile("tablecells.fill", palette: .green, size: 50)
                            GradientIconTile("photo.fill", palette: .amber, size: 50)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Новая смета").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(.white)
                            Text("Загрузите PDF, Excel, фото листов или текст").font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.82))
                        }
                        HStack(spacing: 6) {
                            Text("Начать").font(.subheadline.weight(.bold))
                            Image(systemName: "arrow.right").font(.footnote.weight(.bold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Theme.fill, in: MaketPlate())
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
                    .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
                }
                .buttonStyle(PremiumCardPressStyle())
                // Цена — до нажатия: сколько стоит смета и что точную цену покажем перед запуском.
                if billing.credits(for: "smeta") != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        PaidNote(kind: "smeta")
                        Text(billing.smetaByContent ? "Точную цену покажем перед запуском — по числу позиций. До «Запустить» ничего не списывается."
                             : "Если ИИ не справился — кредиты вернутся сами.")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !center.running.isEmpty {
                    SectionHeader("Считается")
                    ForEach(center.running) { job in DocEstimateProgressCard(job: job) }
                }
                if !center.saved.isEmpty {
                    SectionHeader("Мои сметы")
                    VStack(spacing: 0) {
                        ForEach(Array(center.saved.enumerated()), id: \.element.id) { index, item in
                            NavigationLink { DocEstimateResultLoader(id: item.id) } label: {
                                HStack(spacing: 14) {
                                    GradientIconTile("doc.text.fill", palette: IconPalette.cycle(index), size: 46)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text("\(item.city) · \(item.date.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(Theme.muted)
                                    }
                                    Spacer()
                                    Text(CalculationEngine.money(item.total)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button(role: .destructive) { center.deleteWithUndo(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                            if index < center.saved.count - 1 { Divider().padding(.leading, 74) }
                        }
                    }
                    .softCard()
                    MaketHint("Чтобы удалить смету, нажмите на неё и подержите.", key: "docEstimate.delete")
                }
                if center.saved.count >= 2 {
                    NavigationLink { DocEstimateCompareView() } label: { SecondaryActionLabel(title: "Сравнить две сметы", icon: "arrow.left.arrow.right") }
                        .buttonStyle(PremiumPressStyle())
                }
                HStack(alignment: .top, spacing: 2) {
                    InfoNote(text: "Точность зависит от документов: чем полнее АР и КР (планы с размерами, разрезы, спецификации, ведомости отделки и проёмов), тем точнее объёмы. Каждая цифра в смете — с формулой или ссылкой на лист.")
                    MaketInfoButton("Что такое АР, КР и ТЗ", text: docTermsText)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Смета по документам").helperScreen("Смета по документам (АР, КР, ТЗ)", details: DocEstimateCenter.shared.running
            .map { $0.error == nil ? "«\($0.title)»: \($0.stageTitle), \(Int($0.progress * 100))%" : "«\($0.title)»: ошибка — \($0.error ?? "неизвестно")" }
            .joined(separator: "; ")).featureIntro(.docEstimate)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { center.resumeAll() }
    }
}

struct DocEstimateProgressCard: View {
    @ObservedObject private var center = DocEstimateCenter.shared
    let job: DocEstimateCenter.Running
    private let stages: [(String, String)] = [("read", "Чтение листов с объёмами"), ("merge", "Сводная ведомость объёмов"), ("norms", "Нормы расхода и техника"), ("prices", "Рыночные цены"), ("audit", "Проверка аудитором"), ("additions", "Техника, доставка и работы аудитора"), ("verify", "Ценовой аудитор: крупные и сомнительные цены")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile(job.error == nil ? "wand.and.stars" : "exclamationmark.triangle.fill", palette: job.error == nil ? .violet : .orange, size: 44)
                    .symbolEffect(.pulse, isActive: job.error == nil)
                Text(job.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                if job.error == nil { ProgressView().tint(Theme.accent) }
            }
            if let error = job.error {
                Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger)
                HStack(spacing: 18) {
                    // Документы остаются только на сервере: «Повторить» — новая смета с тем же названием (прошлые этапы
                    // сервер узнаёт по документам и не считает заново).
                    NavigationLink { DocEstimateNewView(initialTitle: job.title == "Смета" ? "" : job.title) } label: {
                        Label("Повторить", systemImage: "arrow.clockwise")
                    }
                    Button("Убрать") { center.deleteWithUndo(job.id) }
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            } else {
                // Сервер шлёт ещё «logistics» (техника и доставка — часть норм) и «resume» (продолжение чтения).
                let stageKey = job.stage == "logistics" ? "norms" : job.stage == "resume" ? "read" : job.stage
                let current = stages.firstIndex { $0.0 == stageKey } ?? -1
                ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                    if stage.0 != "additions" || job.stage == "additions" {
                        HStack(spacing: 10) {
                            Image(systemName: index < current ? "checkmark.circle.fill" : index == current ? "circle.dotted" : "circle")
                                .foregroundStyle(index <= current ? Theme.orange : Theme.muted.opacity(0.5))
                            Text(index == current ? DocEstimateCenter.stageText(job.stage, server: job.stageTitle) : stage.1.tr).font(.subheadline).foregroundStyle(index <= current ? Theme.ink : Theme.muted)
                            Spacer()
                            if index == current, job.progress > 0, job.progress < 1 { Text("\(Int(job.progress * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted) }
                        }
                    }
                }
                Text("Обычно 5–15 минут. Можно свернуть приложение — пришлём уведомление.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(16).softCard()
    }
}

// MARK: - New estimate

struct DocEstimateNewView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var docs: [DocAttachment] = []
    /// Налоговый режим исполнителя; по умолчанию — из реквизитов КП (последний выбранный).
    @State private var tax: TaxMode = ProposalProfileStore.shared.profile.taxMode
    @State private var delivery = 4.0
    /// Доставка процентом от материалов вместо расчёта рейсов (когда доставка уже заложена в ценах или считается иначе).
    @State private var deliveryPercent = false
    @State private var contingency = 5.0
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?
    /// «Считаем позиции…»: документы на сервере, он считает позиции и цену (ничего не списано).
    @State private var counting = false
    /// Оценка перед запуском и номер задания, которое ждёт «Запустить».
    @State private var quote: DocEstimateQuote?
    @State private var quoteID: String?
    /// «Запустить» ответил 402: оценка остаётся, рядом с ошибкой — «Пополнить».
    @State private var needsTopUp = false
    @State private var showBilling = false
    @ObservedObject private var billing = BillingCenter.shared

    /// `initialTitle` — «Повторить» упавшую смету: то же название, документы — заново.
    init(initialTitle: String = "") {
        _title = State(initialValue: initialTitle)
    }

    private var pages: Int { docs.reduce(0) { $0 + $1.pages.count } }
    private var canStart: Bool { !busy && (!docs.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).count > 10) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Шаги сметы по документам: что загрузить, что настроить, что получите.
                StepsBar(steps: ["Документы", "Настройки", "Смета"], current: docs.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 10 ? 0 : 1,
                         hint: docs.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 10 ? "загрузите чертежи, ТЗ или таблицу — или опишите работы текстом" : "проверьте город и настройки — затем «Рассчитать смету»")
                FeatureGuideCard(.docEstimate)
                field("Название объекта") { TextField("Например: Жилой дом 10×12, Сочи", text: $title).foregroundStyle(Theme.ink) }
                HStack(spacing: 12) {
                    GradientIconTile("location.fill", palette: .blue, size: 38)
                    // Город не выбран — не выдаём запасной город за «ваш»: говорим, по какому городу пойдут цены.
                    Text(store.projectCityOrNil.map { String(format: "Цены: %@".tr, $0) } ?? String(format: "Город не выбран — цены по г. %@".tr, store.projectCity))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    NavigationLink("Изменить") { RegionPickerView() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
                .padding(12).softCard(radius: 18)

                HStack(alignment: .center, spacing: 2) {
                    SectionHeader("Документы")
                    MaketInfoButton("Что такое АР, КР и ТЗ", text: docTermsText)
                }
                .padding(.top, 6)
                ForEach(rows: $docs) { $doc in
                    HStack(spacing: 12) {
                        Group {
                            if let preview = doc.preview { Image(uiImage: preview).resizable().scaledToFill() }
                            else { GradientIconTile("doc.text.fill", palette: .blue, size: 44) }
                        }
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(doc.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(doc.summary.tr).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 6)
                        Menu {
                            Picker("Тип", selection: $doc.kind) { ForEach(DocKind.allCases) { Text($0.title.tr).tag($0) } }
                        } label: {
                            Text(doc.kind.short.tr).font(.footnote.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 6).tapArea(8, .vertical)
                                .background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.orange)
                        }
                        Button { docs.removeAll { $0.id == doc.id } } label: { Image(systemName: "xmark.circle.fill").accessibilityLabel("Очистить").foregroundStyle(Theme.muted) }
                    }
                    .padding(12).softCard(radius: 18)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    // Что это за документ, как его читать, что в нём пропустить и где ловушки — без сети.
                    DocReadingCard(doc: $doc).padding(.top, -8)
                }
                MaketButtonRow {
                    Button { importing = true } label: { SecondaryActionLabel(title: "PDF / Excel", icon: "doc.badge.plus") }
                    PhotosPicker(selection: $photos, maxSelectionCount: 20, matching: .images) { SecondaryActionLabel(title: "Фото листов", icon: "photo.on.rectangle") }
                }
                .buttonStyle(PremiumPressStyle())
                if pages > 0 { Text("Листов: \(pages) из \(DocAttachment.maxPages). Укажите тип каждого документа — АР, КР, ТЗ или смета: агенты читают их по‑разному.").font(.footnote).foregroundStyle(Theme.muted) }
                NavigationLink { DocDecoderView() } label: {
                    Label("Расшифровать текст документа и сокращения", systemImage: "character.book.closed").font(.subheadline.weight(.semibold))
                }
                .tint(Theme.accent)

                SectionHeader("Список работ").padding(.top, 6)
                TextEditor(text: $text)
                    .frame(minHeight: 140).scrollContentBackground(.hidden).foregroundStyle(Theme.ink)
                    .padding(10).softCard(radius: 18)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Например: дом 10×12 из газобетона D500 300 мм, лента 400×1200 B25, перекрытие монолит 200 мм, кровля металлочерепица… Или просто список наименований с объёмами.")
                                .font(.subheadline).foregroundStyle(Theme.faint).padding(16).allowsHitTesting(false)
                        }
                    }

                SectionHeader("Налоги и накладные").padding(.top, 6)
                VStack(spacing: 12) {
                    taxPicker
                    Toggle("Доставка — % от материалов", isOn: $deliveryPercent.animation()).foregroundStyle(Theme.ink)
                    if deliveryPercent {
                        Stepper("Доставка материалов: \(Int(delivery)) %", value: $delivery, in: 0...15).foregroundStyle(Theme.ink)
                    } else {
                        Text("Техника — по реальной аренде (смены, минимальный заказ, подача), доставка — рейсами по закупке. Строки доставки из ваших документов не задваиваются.")
                            .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Stepper("Непредвиденные: \(Int(contingency)) %", value: $contingency, in: 0...20).foregroundStyle(Theme.ink)
                }
                .font(.subheadline).tint(Theme.accent).padding(14).softCard(radius: 18)

                if let error {
                    Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger)
                    if needsTopUp {
                        Button { showBilling = true } label: {
                            Label("Пополнить", systemImage: "plus.circle.fill").font(.subheadline.weight(.bold))
                        }
                        .buttonStyle(.quiet)
                    }
                }
                if counting {
                    HStack(spacing: 10) { ProgressView(); Text(billing.smetaByContent ? "Считаем позиции…" : "Готовим и отправляем документы…").font(.subheadline).foregroundStyle(Theme.muted) }
                        .frame(maxWidth: .infinity).padding(16)
                } else if let quote, quoteID != nil {
                    quoteCard(quote)
                } else if busy {
                    HStack(spacing: 10) { ProgressView(); Text("Готовим и отправляем документы…").font(.subheadline).foregroundStyle(Theme.muted) }
                        .frame(maxWidth: .infinity).padding(16)
                } else {
                    PrimaryButton(title: "Рассчитать смету", icon: "sparkles") { Task { await count() } }
                        .maketDisabled(canStart ? nil : "Загрузите документ или опишите работы текстом.", dims: false)
                    priceNote
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: docs.count)
        .navigationTitle("Новая смета").helperScreen("Новая смета по документам", details: "Документов: \(docs.count), листов: \(pages)")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .plainText, .commaSeparatedText, .rtf, .spreadsheet, UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet, UTType("com.microsoft.excel.xls") ?? .spreadsheet], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await add(urls) } }
        }
        .onChange(of: photos) { _, items in Task { await addPhotos(items) } }
        // Оценка — для этих документов и настроек: что‑то поменяли — посчитать заново.
        .onChange(of: quoteInputs) { _, _ in quote = nil; quoteID = nil; needsTopUp = false }
        // Пополнили — оценка на месте, можно снова «Запустить».
        .sheet(isPresented: $showBilling, onDismiss: { Task { await billing.refresh() } }) { NavigationStack { BillingView() } }
        // Баланс ещё не загружен (нет сети при запуске) — пробуем снова: цена не должна выглядеть бесплатной.
        .task { if billing.me == nil { await billing.refresh() } }
    }

    /// Всё, от чего зависит оценка на сервере (документы, текст, город и настройки сметы).
    private var quoteInputs: String {
        [docs.map { "\($0.id)\($0.kind.rawValue)" }.joined(separator: ","), text, title, store.projectCity, tax.rawValue,
         "\(deliveryPercent)", "\(delivery)", "\(contingency)"].joined(separator: "|")
    }

    /// Оценка перед запуском: позиции, листы с объёмами и без, цена «около» и «не больше», время.
    private func quoteCard(_ q: DocEstimateQuote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("checklist", palette: .green, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: "Позиций в документах: %lld".tr, q.positions)).font(.cardTitle).foregroundStyle(Theme.ink)
                    if q.pages > 0 {
                        Text(String(format: "Листов с объёмами: %lld из %lld".tr, q.usefulPages, q.pages)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            if q.skippedPages > 0 {
                Label(String(format: "Без объёмов — бесплатно: %lld (титул, содержание, общие данные). Их не читаем.".tr, q.skippedPages), systemImage: "gift.fill")
                    .font(.footnote).foregroundStyle(Theme.success).fixedSize(horizontal: false, vertical: true)
            }
            if q.resume {
                Text("Объёмы и нормы уже посчитаны в прошлый раз — осталось посчитать цены.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Баланс не загружен — цену всё равно показываем: сервер её спишет.
            if billing.me?.enabled != false {
                if billing.me == nil {
                    Text("Баланс загружается…").font(.footnote).foregroundStyle(Theme.muted)
                }
                if let extra = q.packCredits {
                    HStack(spacing: 6) {
                        Text("Из пакета").font(.footnote).foregroundStyle(Theme.muted)
                        if let packs = billing.me?.packs?["smeta"], packs > 0 { PackTag(count: packs) }
                        if extra > 0 { Text("+").font(.footnote).foregroundStyle(Theme.muted); CreditTag(credits: extra) }
                    }
                } else if q.credits > 0 {
                    HStack(spacing: 6) { Text("Около").font(.footnote).foregroundStyle(Theme.muted); CreditTag(credits: q.credits) }
                    Text(String(format: "Не больше %@. Итог — по факту, лишнее вернётся.".tr, CreditsText.count(q.maxCredits)))
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if q.minutes > 0 {
                Text(String(format: "Займёт около %lld мин. Можно свернуть приложение — пришлём уведомление.".tr, q.minutes))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if busy {
                HStack(spacing: 10) { ProgressView(); Text("Запускаем смету…").font(.subheadline).foregroundStyle(Theme.muted) }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                PrimaryButton(title: "Запустить", icon: "play.fill") { Task { await confirm() } }
                Button { quote = nil; quoteID = nil } label: {
                    Text("Отмена").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .tint(Theme.accent)
            }
        }
        .padding(16).softCard(radius: 20)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// Налоговый режим вместо переключателя НДС: что попадёт в итог и как это напечатается в КП.
    private var taxPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Налоги").foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Picker("Налоги", selection: $tax.animation()) {
                    ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.accent)
            }
            Text(taxHint.tr).font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var taxHint: String { tax.estimateHint }

    /// Цена до нажатия. Новый сервер: по числу позиций — сначала покажем позиции и цену, потом «Запустить».
    /// Старый — сама смета, доплата за листы сверх двух и сколько ждать.
    private var priceNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            if billing.smetaByContent || billing.me == nil {
                Text("Цена — по числу позиций в документах, а не по листам. Перед запуском покажем, сколько позиций нашли и сколько это стоит.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if billing.me == nil {
                    Text("Смета платная — баланс загружается…").font(.footnote).foregroundStyle(Theme.muted)
                }
            } else {
                PaidNote(kind: "smeta")
                if billing.credits(for: "smetaPage") != nil {
                    HStack(spacing: 6) {
                        Text("+ за каждый лист сверх двух:").font(.footnote).foregroundStyle(Theme.muted)
                        PaidNote(kind: "smetaPage")
                    }
                }
                Text("Обычно 5–15 минут. Можно свернуть приложение — пришлём уведомление.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label.tr).font(.subheadline).foregroundStyle(Theme.muted)
            content().padding(14).fieldSurface(16)
        }
    }

    /// Чтение файлов и отрисовка листов — вне главного потока: большой PDF не замораживает экран.
    private func add(_ urls: [URL]) async {
        busy = true; defer { busy = false }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let type = UTType(filenameExtension: url.pathExtension.lowercased())
            let name = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.lowercased()
            if ext == "xlsx" || ext == "xlsm" {
                if let data = try? Data(contentsOf: url), data.count < 25_000_000 {
                    docs.append(DocAttachment(name: name, kind: DocKind.guess(name) == .other ? .smeta : DocKind.guess(name), xlsx: data))
                } else { error = String(format: "Не удалось открыть «%@» (файл больше 25 МБ?).".tr, name) }
            } else if ext == "xls" {
                error = String(format: "«%@» — старый формат .xls. Сохраните его в Excel как .xlsx и загрузите снова.".tr, name)
            } else if type?.conforms(to: .pdf) == true {
                let budget = DocAttachment.maxPages - pages
                let parsed = await Task.detached(priority: .userInitiated) { DocAttachment.fromPDF(url, pageBudget: budget) }.value
                if let doc = parsed { docs.append(doc) }
                else { error = String(format: "Не удалось открыть «%@» или исчерпан лимит листов: %lld.".tr, name, DocAttachment.maxPages) }
            } else if type?.conforms(to: .image) == true, pages < DocAttachment.maxPages {
                let kind = DocKind.guess(name)
                let parsed = await Task.detached(priority: .userInitiated) { () -> DocAttachment? in
                    guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
                    return DocAttachment.fromImage(image, name: name, kind: kind)
                }.value
                if let doc = parsed { docs.append(doc) }
                else { error = String(format: "Не удалось открыть «%@».".tr, name) }
            } else if ext == "rtf", let rich = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                let content = rich.string
                if !content.isEmpty { docs.append(DocAttachment(name: name, kind: DocKind.guess(name), text: String(content.prefix(120_000)))) }
            } else if !["txt", "csv", "md", "json", "xml", "tsv", ""].contains(ext) && type?.conforms(to: .text) != true {
                error = String(format: "«%@» — формат не поддерживается. Подойдут PDF, Excel (.xlsx), фото и текст.".tr, name)
            } else if let data = try? Data(contentsOf: url) {
                let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) ?? ""
                if !content.isEmpty { docs.append(DocAttachment(name: name, kind: DocKind.guess(name), text: String(content.prefix(120_000)))) }
            }
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        busy = true; defer { busy = false; photos = [] }
        for (index, item) in items.enumerated() where pages < DocAttachment.maxPages {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let name = String(format: "Фото листа %lld".tr, docs.count + 1)
            let kind: DocKind = index == 0 ? .ar : (docs.last?.kind ?? .ar)
            // Уменьшение фото — вне главного потока.
            let parsed = await Task.detached(priority: .userInitiated) { () -> DocAttachment? in
                guard let image = UIImage(data: data) else { return nil }
                return DocAttachment.fromImage(image, name: name, kind: kind)
            }.value
            if let doc = parsed { docs.append(doc) }
        }
    }

    /// Настройки сметы. Старый сервер понимает только `vat` (22 % сверху); новый — `taxMode`.
    private var options: DocEstimateResult.Options {
        .init(vat: tax == .vatOnTop, vatPct: tax.rate > 0 ? tax.rate : 22, deliveryPct: deliveryPercent ? delivery : 0,
              contingencyPct: contingency, deliveryMode: deliveryPercent ? "percent" : "lines", taxMode: tax.serverValue)
    }

    /// «Рассчитать смету»: сервер считает позиции и цену — ничего не списано. Старый сервер оценок не знает и сразу
    /// запускает смету (цена — по листам, как в подписи под кнопкой).
    private func count() async {
        counting = true; error = nil; needsTopUp = false
        defer { counting = false }
        do {
            let answer = try await DocEstimateCenter.shared.quote(title: title.trimmingCharacters(in: .whitespaces), city: store.projectCity, text: text, docs: docs, options: options)
            switch answer {
            case .quoted(let id, let found):
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { quote = found; quoteID = id }
                Haptics.tap()
            case .started:
                ProposalProfileStore.shared.profile.taxMode = tax
                Haptics.success()
                dismiss()
            }
        } catch {
            self.error = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Посчитать позиции в документах")
        }
    }

    /// «Запустить»: списывается оценка (итог — по факту, не больше потолка), смета считается в фоне.
    private func confirm() async {
        guard let quoteID else { return }
        busy = true; error = nil; needsTopUp = false
        defer { busy = false }
        do {
            try await DocEstimateCenter.shared.confirm(quoteID, title: title.trimmingCharacters(in: .whitespaces), options: options,
                                                       hasDocs: !docs.isEmpty)
            ProposalProfileStore.shared.profile.taxMode = tax
            Haptics.success()
            Task { await billing.refresh() }
            dismiss()
        } catch let failure as DocEstimateError {
            self.error = failure.localizedDescription
            if failure.needsTopUp {
                // Не хватает кредитов: ничего не списано, оценка остаётся — пополнить и снова «Запустить».
                needsTopUp = true
                Task { await billing.refresh() }
            } else {
                // Оценка устарела или сервер её потерял — посчитать заново.
                quote = nil; self.quoteID = nil
                HelperCenter.shared.failed(failure, action: "Запустить смету по документам")
            }
        } catch let declined as AIConsentDeclined {
            // «Не сейчас» в окне согласия: смета не запущена, ничего не списано, оценка остаётся.
            self.error = declined.localizedDescription
        } catch {
            // Ответ не дошёл (обрыв связи): сервер мог уже запустить смету. Номер задания запомнен, оценка остаётся —
            // повторный «Запустить» второй раз не спишет, а запущенная смета появится в «Считается».
            self.error = "Нет ответа от сервера. Проверьте интернет и нажмите «Запустить» ещё раз — второй раз не спишем."
        }
    }
}

// Готовая смета — SmetaResultView.swift, её разделы — SmetaSectionsView.swift.

extension DocEstimateResult {
    /// Пример для снимков экрана и витрины: смета «Дом в соснах» по разделам.
    static var pinesPreview: DocEstimateResult {
        let facts = ReelFacts.pineHouse(.ru)
        let sections = facts.sections.enumerated().map { index, section -> DocSection in
            let works = (section.amount * 0.42).rounded(), materials = (section.amount * 0.5).rounded(), machines = section.amount - works - materials
            let work = DocWork(id: "\(index + 1).1", section: section.title, name: section.title, unit: "компл.", quantity: 1,
                               price: DocPrice(low: works * 0.9, typical: works, high: works * 1.15), sum: section.amount)
            return DocSection(title: section.title, works: DocRange(low: works * 0.9, typical: works, high: works * 1.15),
                              materials: DocRange(low: materials * 0.9, typical: materials, high: materials * 1.12),
                              machines: DocRange(low: machines, typical: machines, high: machines), items: [work])
        }
        let works = sections.reduce(0) { $0 + $1.works.typical }, materials = sections.reduce(0) { $0 + $1.materials.typical }
        let machines = sections.reduce(0) { $0 + $1.machines.typical }
        let total = facts.estimateTotal ?? (works + materials + machines)
        let typical = DocTotals(works: works, materials: materials, machines: machines, delivery: 0, contingency: 0, subtotal: total, vat: 0, total: total)
        var low = typical; low.total = total * 0.9
        var high = typical; high.total = total * 1.14
        return DocEstimateResult(title: facts.name, city: "Сочи".tr, createdAt: "2026-12-01",
                                 object: .init(name: facts.name, type: "Жилой дом", area: facts.area, floors: 2, summary: nil),
                                 sections: sections, totals: .init(typical: typical, low: low, high: high))
    }
}

extension TaxMode {
    /// Что режим значит для итога сметы — подпись под выбором налогов (смета по документам, смета дома).
    var estimateHint: String {
        switch self {
        case .noVAT: "Итог без НДС. Основание можно вписать в реквизитах."
        case .selfEmployed: "Итог без НДС; в файле — строка о налоге на профессиональный доход."
        case .usn5, .usn7: "НДС по пониженной ставке начисляется сверху итога; вычета НДС поставщиков нет."
        case .vatOnTop: "Материалы по розничной цене уже содержат НДС — не начисляем повторно"
        case .vatIncluded: "Итог не меняется — в файле покажем, сколько в нём НДС."
        }
    }
}

// MARK: - «Кого позвать»: работы сметы по специальностям

/// Работы сметы по специальностям мастеров: сколько работ и цена работы по рынку — её видите только вы,
/// мастеру уходит объём без цен. «Позвать» открывает запрос мастеру с объёмами этой специальности.
struct DocCrewCard: View {
    let result: DocEstimateResult
    @State private var calling: CallScope?

    struct CallScope: Identifiable {
        let id = UUID()
        let scope: WorkScope
    }

    struct Crew: Identifiable {
        let trade: Trade
        var works: [DocWork] = []
        var labor: Double = 0
        var id: String { trade.rawValue }
    }

    /// Работы по специальностям: по названию работы, если оно не говорит — по разделу; «Техника и доставка» — не мастерам.
    static func grouped(_ r: DocEstimateResult) -> [Crew] {
        var order: [Trade] = []
        var map: [Trade: Crew] = [:]
        for section in r.sections where section.title != "Техника и доставка" {
            let sectionTrade = Trade.classify(section.title)
            for work in section.items where work.quantity > 0 {
                let own = Trade.classify(work.name)
                let trade = own == .general ? sectionTrade : own
                if map[trade] == nil {
                    order.append(trade)
                    map[trade] = Crew(trade: trade)
                }
                map[trade]?.works.append(work)
                map[trade]?.labor += max(0, work.laborSum ?? 0)
            }
        }
        // Сначала самые дорогие по работе, «другие работы» — в конце.
        return order.compactMap { map[$0] }.sorted { a, b in
            if (a.trade == .general) != (b.trade == .general) { return b.trade == .general }
            return a.labor > b.labor
        }
    }

    private var crews: [Crew] { Self.grouped(result) }

    /// Цена работы этих работ — ориентир, не рынок города: вся смета по ориентиру (`isGuidePrices`) или хоть у одной
    /// работы с ценой работы цена оценочная (`price.estimated`: книги цен города нет). В «Вызвать мастера» — «Ориентир 2026».
    private func isGuide(_ works: [DocWork]) -> Bool {
        result.isGuidePrices || works.contains { $0.price?.estimated == true && ($0.laborSum ?? 0) > 0 }
    }

    private func scope(_ crew: Crew) -> WorkScope {
        WorkScope(trade: crew.trade, title: result.title, lines: crew.works.map { ScopeLine(name: $0.name, quantity: $0.quantity, unit: $0.unit) },
                  place: result.city.isEmpty ? nil : result.city, marketLabor: crew.labor > 0.5 ? crew.labor : nil,
                  marketLaborIsGuide: crew.labor > 0.5 && isGuide(crew.works) ? true : nil)
    }

    /// Вся смета одному мастеру или бригаде.
    private var wholeScope: WorkScope {
        let list = crews
        let works = list.flatMap(\.works)
        let lines = works.map { ScopeLine(name: $0.name, quantity: $0.quantity, unit: $0.unit) }
        let labor = list.reduce(0) { $0 + $1.labor }
        return WorkScope(trade: .general, title: result.title, lines: lines, place: result.city.isEmpty ? nil : result.city, marketLabor: labor > 0.5 ? labor : nil,
                         marketLaborIsGuide: labor > 0.5 && isGuide(works) ? true : nil)
    }

    var body: some View {
        let list = crews
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    GradientIconTile("person.2.fill", palette: .violet, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Кого позвать").font(.cardTitle).foregroundStyle(Theme.ink)
                        Text("Работы по специальностям").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(list.prefix(8))) { crew in
                        row(crew)
                        if crew.id != list.prefix(8).last?.id { Divider().padding(.leading, 48) }
                    }
                }
                Text(priceNote.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                CallMasterButton(scope: wholeScope)
                NavigationLink { QuoteCheckView() } label: {
                    Label("Мастер прислал смету? Сравнить предложение", systemImage: "checkmark.shield").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .softCard()
            .sheet(item: $calling) { item in CallMasterSheet(scope: item.scope) }
        }
    }

    /// Ориентир — вся смета или все специальности с ценой работы; часть — «рынок города или ориентир 2026».
    private var priceNote: String {
        let priced = crews.filter { $0.labor > 0.5 }
        let guides = priced.filter { isGuide($0.works) }.count
        if result.isGuidePrices || (guides > 0 && guides == priced.count) {
            return "Цена работы — ориентир и видна только вам: мастеру уходит объём без цен, чтобы он назвал свою."
        }
        if guides > 0 {
            return "Цена работы — по рынку вашего города, где его нет — ориентир 2026; видна только вам: мастеру уходит объём без цен, чтобы он назвал свою."
        }
        return "Цена работы — по рынку вашего города и видна только вам: мастеру уходит объём без цен, чтобы он назвал свою."
    }

    private func row(_ crew: Crew) -> some View {
        HStack(spacing: 12) {
            Image(systemName: crew.trade.icon).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(crew.trade == .general ? "Другие работы".tr : crew.trade.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(subtitle(crew)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Button { Haptics.tap(); calling = CallScope(scope: scope(crew)) } label: {
                Text("Позвать").font(.footnote.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.accent)
                    .tapArea(6, .vertical)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Позвать".tr + ": " + (crew.trade == .general ? "Другие работы".tr : crew.trade.title.tr))
        }
        .padding(.vertical, 8)
    }

    /// «3 работы · ≈ 38 000 ₽».
    private func subtitle(_ crew: Crew) -> String {
        let n = crew.works.count
        let count = AppLanguage.isRussian ? "\(n) " + RussianAmount.plural(n, "работа", "работы", "работ") : String(format: "Работ: %lld".tr, n)
        return crew.labor > 0.5 ? count + " · ≈ " + CalculationEngine.money(crew.labor) : count
    }
}

// MARK: - Сравнение двух смет: итог и разделы — что подорожало, что добавилось, что исчезло.

struct DocEstimateCompareView: View {
    @ObservedObject private var center = DocEstimateCenter.shared
    @State private var firstID = ""
    @State private var secondID = ""

    private struct Row: Identifiable {
        let id: String
        let old: Double?
        let new: Double?
        var delta: Double { (new ?? 0) - (old ?? 0) }
    }

    private var first: DocEstimateResult? { center.chosenResult(firstID) }
    private var second: DocEstimateResult? { center.chosenResult(secondID) }

    private func rows(_ a: DocEstimateResult, _ b: DocEstimateResult) -> [Row] {
        var order: [String] = []
        for title in a.sections.map(\.title) + b.sections.map(\.title) where !order.contains(title) { order.append(title) }
        var list = order.map { title in
            Row(id: title, old: a.sections.first { $0.title == title }?.total, new: b.sections.first { $0.title == title }?.total)
        }
        // То, что начислено сверх разделов: без этой строки разница в итоге (например, добавили НДС) ничем не объяснена.
        let old = a.totals.typical.total - a.sections.reduce(0) { $0 + $1.total }, new = b.totals.typical.total - b.sections.reduce(0) { $0 + $1.total }
        if abs(old) >= 1 || abs(new) >= 1 { list.append(Row(id: "Доставка, резерв и НДС по смете", old: old, new: new)) }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StepsBar(steps: ["Выберите сметы", "Разница"], current: first != nil && second != nil && firstID != secondID ? 1 : 0,
                         hint: "выберите две сметы — покажем разницу по итогу и по каждому разделу")
                VStack(spacing: 0) {
                    picker("Было", selection: $firstID)
                    Divider().padding(.leading, 16)
                    picker("Стало", selection: $secondID)
                }
                .panelCard(20)
                if firstID == secondID {
                    InfoNote(text: "Выберите две разные сметы.")
                } else if let a = first, let b = second {
                    summary(a, b)
                    sections(a, b)
                    ShareLink(item: report(a, b)) { SecondaryActionLabel(title: "Отправить сравнение", icon: "square.and.arrow.up") }
                        .buttonStyle(PremiumPressStyle())
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Сравнение смет").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard firstID.isEmpty, center.saved.count >= 2 else { return }
            // По умолчанию: предыдущая → последняя.
            firstID = center.saved[1].id
            secondID = center.saved[0].id
        }
    }

    private func picker(_ title: String, selection: Binding<String>) -> some View {
        HStack {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            Picker(title.tr, selection: selection) {
                ForEach(center.saved) { item in
                    Text("\(item.title) · \(item.date.formatted(date: .abbreviated, time: .omitted))").tag(item.id)
                }
            }
            .labelsHidden().tint(Theme.orange)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func summary(_ a: DocEstimateResult, _ b: DocEstimateResult) -> some View {
        let old = a.totals.typical.total, new = b.totals.typical.total
        let delta = new - old
        return VStack(alignment: .leading, spacing: 10) {
            Text("Итог").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline) {
                Text(CalculationEngine.money(new)).maketFont(30, .heavy, relativeTo: .title).tracking(-0.8).monospacedDigit().foregroundStyle(Theme.ink)
                Spacer()
                deltaLabel(delta, base: old).font(.headline)
            }
            Text(String(format: "Было %@".tr, CalculationEngine.money(old))).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).panelCard(20)
    }

    private func sections(_ a: DocEstimateResult, _ b: DocEstimateResult) -> some View {
        let list = rows(a, b)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.id.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(note(row)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    deltaLabel(row.delta, base: row.old ?? 0).font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                if index < list.count - 1 { Divider().padding(.leading, 16) }
            }
        }
        .panelCard(20)
    }

    private func note(_ row: Row) -> String {
        switch (row.old, row.new) {
        case let (old?, new?): return "\(CalculationEngine.money(old)) → \(CalculationEngine.money(new))"
        case let (nil, new?): return String(format: "Новый раздел: %@".tr, CalculationEngine.money(new))
        case let (old?, nil): return String(format: "Раздела больше нет: было %@".tr, CalculationEngine.money(old))
        default: return ""
        }
    }

    private func deltaLabel(_ delta: Double, base: Double) -> some View {
        let percent = base > 0 ? " (\(delta > 0 ? "+" : "")\(Int((delta / base * 100).rounded())) %)" : ""
        let text = abs(delta) < 1 ? "без изменений".tr : "\(delta > 0 ? "+" : "−")\(CalculationEngine.money(abs(delta)))\(percent)"
        return Text(text).monospacedDigit()
            .foregroundStyle(abs(delta) < 1 ? Theme.muted : (delta > 0 ? Theme.danger : Theme.success))
            .multilineTextAlignment(.trailing)
    }

    private func report(_ a: DocEstimateResult, _ b: DocEstimateResult) -> String {
        var out = ["\("Сравнение смет".tr): «\(a.title)» → «\(b.title)»"]
        let old = a.totals.typical.total, new = b.totals.typical.total
        out.append("\("Итог".tr): \(CalculationEngine.money(old)) → \(CalculationEngine.money(new)) (\(new >= old ? "+" : "−")\(CalculationEngine.money(abs(new - old))))")
        for row in rows(a, b) where abs(row.delta) >= 1 {
            out.append("• \(row.id): \(row.delta > 0 ? "+" : "−")\(CalculationEngine.money(abs(row.delta)))")
        }
        return out.joined(separator: "\n")
    }
}
