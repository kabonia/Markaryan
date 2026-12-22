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
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.white, in: MaketPlate())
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
                            .contextMenu { Button(role: .destructive) { center.delete(item.id) } label: { Label("Удалить", systemImage: "trash") } }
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
                    Button("Убрать") { center.delete(job.id) }
                }
                .font(.subheadline.weight(.semibold)).tint(Theme.accent)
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
                    NavigationLink("Изменить") { RegionPickerView() }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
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
                HStack(spacing: 10) {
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
                                .font(.subheadline).foregroundStyle(Theme.muted.opacity(0.7)).padding(16).allowsHitTesting(false)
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
                        .tint(Theme.accent)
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
                        .opacity(canStart ? 1 : 0.5)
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

// MARK: - Result

struct DocEstimateResultLoader: View {
    let id: String
    var body: some View {
        if let result = DocEstimateCenter.shared.result(id) {
            DocEstimateResultView(result: result, saveID: id)
        }
        else { MaketEmptyState(symbol: "doc.questionmark", title: "Смета не найдена", page: true) }
    }
}

struct DocEstimateResultView: View {
    /// Смета, как её посчитали.
    let source: DocEstimateResult
    /// Номер сохранённой сметы — тогда сверху есть «Сохранить в объект». У расчёта по параметрам (дом, металл) его нет.
    var saveID: String? = nil
    /// Смета после выбора «что надо, что не надо» (`SmetaWorkspace.scope`): позиции «в смете», опции и «не надо»,
    /// налоговый режим. Её показывают все блоки экрана и получают все документы — КП, PDF, Excel, закупка, график.
    @State private var scoped: ScopedEstimate
    private var result: DocEstimateResult { scoped.result }
    @State private var tab = 0
    @State private var shareFile: SharedFile?
    @State private var proposalOpen = false
    @State private var expanded: Set<String> = []
    @State private var moreOpen = false
    @State private var appeared = false
    @State private var exportFailed = false
    /// «График и риски» из блока «Что дальше».
    @State private var riskOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Кто что покупает, договор и поставки этой сметы (Documents/doc-estimates/smeta/<id>.json).
    /// Одна модель на смету: та же смета, открытая в другой вкладке, видит те же правки.
    @StateObject private var workspace: SmetaWorkspaceModel

    init(result: DocEstimateResult, saveID: String? = nil) {
        self.source = result
        self.saveID = saveID
        _workspace = StateObject(wrappedValue: SmetaWorkspaceModel.shared(id: saveID))
        // Выбор сохранённой сметы — из её настроек; у сметы без номера он живёт, пока открыт экран.
        let scope = saveID.map { SmetaWorkspaceModel.shared(id: $0).workspace.scope } ?? EstimateScope()
        _scoped = State(initialValue: result.scoped(scope))
    }

    /// Пересчёт после выбора: один раз на изменение, а не на каждую перерисовку.
    private func rescope() {
        let next = source.scoped(workspace.workspace.scope)
        guard next != scoped else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { scoped = next }
        syncTotal(next.result.totals.typical.total)
    }

    /// Список смет и строка сметы в объекте показывают ту же сумму, что и этот экран.
    private func syncTotal(_ total: Double) {
        guard let saveID else { return }
        DocEstimateCenter.shared.setTotal(saveID, total)
        ObjectLinks.shared.setSubtitle(.docEstimate, id: saveID, CalculationEngine.money(total))
    }

    private func setScope(_ state: ScopeState, _ works: [DocWork]) {
        workspace.workspace.scope.set(state, works.map { DocEstimateResult.scopeKey($0) })
    }

    private var t: DocTotals { result.totals.typical }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                summaryCard
                EstimateScopeCard(scoped: scoped, scope: $workspace.workspace.scope)
                if let saveID {
                    SaveToObjectButton(kind: .docEstimate, id: saveID, title: result.title, subtitle: CalculationEngine.money(t.total))
                }
                let checks = workspace.checks(result)
                if let audit = result.audit, !audit.verdict.isEmpty || !audit.issues.isEmpty || !checks.isEmpty { auditCard(audit, checks: checks) }
                else if !checks.isEmpty { auditCard(nil, checks: checks) }
                PillSegmented(selection: $tab, segments: [PillSegment("Смета", value: 0, icon: "list.bullet.rectangle"),
                                                          PillSegment("Закупка", value: 1, icon: "cart"),
                                                          PillSegment("Откуда цифры", value: 2, icon: "ruler")], style: .neutral)
                    .id("estimateTabs")
                Group {
                    switch tab {
                    case 0: sectionsList
                    case 1: purchaseList
                    default: basisList
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .animation(.spring(response: 0.4, dampingFraction: 0.88), value: tab)
                exportRow
                DocCrewCard(result: result)
                // «Что дальше» — следующие шаги по готовой смете: закупка, график и риски, перенос в объект.
                MaketNextSteps([
                    MaketNextStep(symbol: "cart", title: "Закупка по смете", detail: "Что и сколько купить — материалы из этой сметы.") {
                        withAnimation(.snappy) { tab = 1; proxy.scrollTo("estimateTabs", anchor: .top) }
                    },
                    MaketNextStep(symbol: "calendar.badge.exclamationmark", title: "График и риски",
                                  detail: "Сроки по разделам и что проверить в договоре.") { riskOpen = true }
                ], prominent: false)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Перенести в объект").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    EstimateToObjectButtons(result: result)
                }
                moreActions
            }
            .padding(20)
            .readableWidth()
        }
        }
        .screenBackground()
        .navigationDestination(isPresented: $riskOpen) { ContractRiskView(result: result, model: workspace) }
        .navigationTitle(result.title.tr).helperScreen("Смета по документам: \(result.title)", details: "Итого \(CalculationEngine.money(t.total)); разделы: " + result.sections.map { "\($0.title) \(CalculationEngine.money($0.total))" }.joined(separator: "; "))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Подписанная кнопка вместо безымянного значка «поделиться».
                Button { proposalOpen = true } label: { Label("КП", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon) }
                    .accessibilityLabel("КП в PDF")
            }
        }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: $proposalOpen) { ProposalExportSheet(result: result) }
        .onChange(of: workspace.workspace.scope) { _, _ in rescope() }
        .onChange(of: source) { _, _ in rescope() }
        .onAppear {
            rescope()
            syncTotal(source.scoped(workspace.workspace.scope).result.totals.typical.total)
            guard !appeared else { return }
            if reduceMotion { appeared = true } else { withAnimation(.spring(response: 0.9, dampingFraction: 0.9).delay(0.15)) { appeared = true } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Смета").screenTitleStyle()
            Text(subtitle).captionStyle()
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let area = result.object?.area, area > 0 { parts.append("\(CalculationEngine.format(area)) м²") }
        parts.append(String(format: "цены: %@".tr, result.city))
        if let type = result.object?.type, !type.isEmpty { parts.append(type.tr.lowercased()) }
        return parts.joined(separator: " · ")
    }

    /// Доли итога для кольца: работы, материалы, техника с доставкой, прочее (резерв и НДС).
    private var slices: [(title: String, value: Double, color: Color)] {
        [("Работы", t.works, Theme.fill),
         ("Материалы", t.materials, Theme.sky),
         ("Техника и доставка", t.machines + t.delivery, IconPalette.orange.deep),
         ("Резерв и НДС", t.contingency + result.vatOnTop, IconPalette.violet.deep)].filter { $0.1 > 0 }
    }

    /// Итог кольцом и легенда — как на макете сметы.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 18) {
                donut.frame(width: 148, height: 148)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Circle().fill(slice.color).frame(width: 9, height: 9)
                                Text(slice.title.tr).font(.captionMedium).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Text(CalculationEngine.money(appeared ? slice.value : 0)).font(.system(.headline, weight: .heavy)).monospacedDigit()
                                .foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
                                .contentTransition(.numericText(value: appeared ? slice.value : 0))
                                .padding(.leading, 15)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Итого").font(.captionMedium).foregroundStyle(Theme.muted)
                    Text(CalculationEngine.money(appeared ? t.total : 0)).maketFont(30, .heavy, relativeTo: .title).tracking(-0.8).monospacedDigit()
                        .foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
                        .contentTransition(.numericText(value: appeared ? t.total : 0))
                }
                Spacer(minLength: 8)
                if let area = result.object?.area, area > 0 {
                    StatusTag("≈ \(CalculationEngine.money(t.total / area)) за м²", kind: .accent)
                }
            }
            Text("Рынок: \(CalculationEngine.money(result.totals.low.total)) – \(CalculationEngine.money(result.totals.high.total))")
                .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
            if let withVAT = scoped.withVAT {
                HStack(spacing: 10) {
                    priceTile("Цена без НДС", scoped.withoutVAT)
                    priceTile("Цена с НДС", withVAT)
                }
            }
            if result.tax.hasVAT {
                Text(String(format: "Налоги: %@".tr, taxSummary)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
            }
            if !scoped.options.isEmpty {
                Text(String(format: "С опциями: %@".tr, CalculationEngine.money(scoped.outcome.totalWithOptions)))
                    .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
            }
        }
        .padding(20)
        .softCard(radius: Theme.Radius.hero, raised: true)
        .accessibilityElement(children: .combine)
    }

    /// Цена без НДС и с НДС — рядом: заказчик на общей системе сравнивает по цене без НДС.
    private func priceTile(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.captionMedium).foregroundStyle(Theme.muted)
            Text(CalculationEngine.money(value)).font(.system(.subheadline, weight: .heavy)).monospacedDigit()
                .foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// «НДС 22 % сверху — 120 000 ₽» / «НДС 22 % в том числе — 98 000 ₽».
    private var taxSummary: String {
        let tax = result.tax
        let amount = tax.addsOnTop ? result.vatOnTop : result.includedVAT(tax)
        return tax.title.tr + (amount > 0.5 ? " — " + CalculationEngine.money(amount) : "")
    }

    private var donut: some View {
        let total = max(slices.reduce(0) { $0 + $1.value }, 1)
        var start = 0.0
        let arcs: [(from: Double, to: Double, color: Color)] = slices.map { slice in
            let from = start
            start += slice.value / total
            return (from, start, slice.color)
        }
        return ZStack {
            Circle().stroke(Theme.panelRaised, lineWidth: 22)
            ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                Circle()
                    .trim(from: arc.from * (appeared ? 1 : 0), to: max(arc.from, arc.to - 0.004) * (appeared ? 1 : 0))
                    .stroke(arc.color, style: StrokeStyle(lineWidth: 22, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(Self.compact(t.total)).maketFont(22, .heavy, relativeTo: .title3).tracking(-0.6).monospacedDigit()
                    .foregroundStyle(Theme.ink).minimumScaleFactor(0.5).lineLimit(1)
                Text(Self.compactUnit(t.total)).font(.captionMedium).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 26)
        }
        .padding(11)
    }

    /// «1,25» + «млн рублей» — коротко для центра кольца.
    static func compact(_ value: Double) -> String {
        if value >= 1_000_000 { return CalculationEngine.format((value / 10_000).rounded() / 100) }
        if value >= 1_000 { return CalculationEngine.format((value / 100).rounded() / 10) }
        return CalculationEngine.format(value.rounded())
    }
    static func compactUnit(_ value: Double) -> String {
        if value >= 1_000_000 { return "млн рублей".tr }
        if value >= 1_000 { return "тыс. рублей".tr }
        return "рублей".tr
    }

    /// Выгрузки: КП в PDF — главное действие; таблица для Excel и другие форматы — рядом.
    private var exportRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            PrimaryButton(title: "Отправить смету в PDF", icon: "square.and.arrow.up") { proposalOpen = true }
            Text("КП — коммерческое предложение для заказчика: итог, разделы и сроки.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            // Другие форматы — строками с пояснением, а не в меню «…».
            MaketActionGroup {
                MaketActionRow(symbol: "tablecells", title: "Книга Excel", detail: "С формулами: сводка, смета, опции отдельным листом, цены без НДС и с НДС.",
                               value: "XLSX", palette: .green, separator: true) { share(DocEstimateExport.xlsx(scoped)) }
                MaketActionRow(symbol: "doc.plaintext", title: "Таблица CSV", detail: "Простая таблица для Numbers, Google Таблиц и других программ.",
                               value: "CSV", palette: .green, separator: true) { share(DocEstimateExport.csv(result)) }
                MaketActionRow(symbol: "doc.richtext", title: "Смета PDF", detail: "Таблица с ценами по каждой позиции.",
                               value: "PDF", palette: .blue, separator: true) { share(DocEstimateExport.pdf(result)) }
                MaketActionRow(symbol: "list.bullet.rectangle", title: "Объём работ без цен",
                               detail: "Чтобы мастер назвал свою цену.", value: "PDF", palette: .teal, separator: true) {
                    share(DocEstimateExport.pdf(result, showPrices: false))
                }
                ShareLink(item: DocEstimateExport.scopeText(result)) {
                    MaketActionRowLabel(symbol: "text.alignleft", title: "Объём работ текстом",
                                        detail: "Отправить в мессенджер одним сообщением.", palette: .amber)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if exportFailed { Text("Не удалось сохранить файл. Попробуйте ещё раз.").font(.footnote).foregroundStyle(Theme.danger) }
        }
    }

    private func share(_ url: URL?) {
        if let url {
            exportFailed = false
            shareFile = SharedFile(url: url)
        } else {
            exportFailed = true
        }
    }

    /// Редкие действия: три варианта цены, тендер, ссылка подрядчику и партнёры — под «Ещё».
    private var moreActions: some View {
        DisclosureGroup(isExpanded: $moreOpen) {
            VStack(alignment: .leading, spacing: 12) {
                VariantsRow(low: result.totals.low.total, typical: t.total, high: result.totals.high.total)
                TenderStartButton(title: result.title, about: result.object?.summary ?? "") {
                    result.sections.flatMap(\.items).map { TenderLineDraft(name: $0.name, unit: $0.unit, quantity: $0.quantity, market: $0.price?.typical) }
                }
                // Подрядчику — объём работ без цен: рыночная цена видна только вам, чтобы не подстраивать под неё предложение.
                ContractorLinkButton(title: result.title, text: { DocEstimateExport.scopeText(result) })
                PartnerOfferWithEstimate(category: "house", summary: partnerRequest, reference: t.works)
            }
            .padding(.top, 12)
        } label: {
            HStack(spacing: 12) {
                GradientIconTile("ellipsis", palette: .slate, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ещё").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Варианты цены, тендер, ссылка подрядчику").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.accent)
        .padding(16).softCard()
    }

    /// Запрос подрядчику: объект, город и разделы работ — без рыночной суммы.
    private var partnerRequest: String {
        let sections = result.sections.filter { $0.title != "Техника и доставка" }.prefix(6).map(\.title).joined(separator: ", ")
        let city = result.city.trimmingCharacters(in: .whitespaces)
        var text: String = city.isEmpty
            ? String(format: "Здравствуйте! Посчитайте, пожалуйста, стоимость работ по объекту «%@»".tr, result.title)
            : String(format: "Здравствуйте! Посчитайте, пожалуйста, стоимость работ по объекту «%@», г. %@".tr, result.title, city)
        text += sections.isEmpty ? "." : ": " + sections + "."
        return text + " " + "Пришлю объёмы по каждой работе.".tr
    }

    /// Проверка сметы: вывод аудитора сервера и правила сметчика без сети — в одной карточке, одним стилем.
    private func auditCard(_ audit: DocEstimateResult.Audit?, checks: [EstimateCheck]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile("checkmark.shield.fill", palette: .green, size: 40)
                Text("Проверка сметы").font(.cardTitle).foregroundStyle(Theme.ink)
            }
            if let audit {
                if !audit.verdict.isEmpty { Text(audit.verdict.tr).font(.subheadline).foregroundStyle(Theme.ink) }
                ForEach(audit.issues, id: \.self) { issue in SmetaIssueRow(severity: issue.severity, text: issue.text.tr) }
            }
            if !checks.isEmpty {
                Text("Правила сметчика").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).padding(.top, 2)
                SmetaChecksList(checks: checks)
            }
            if let audit { auditFooter(audit) }
            if let unpriced = result.unpriced, unpriced > 0 { Text("Без рыночной цены: \(unpriced) позиций — уточните у поставщиков.").font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    @ViewBuilder private func auditFooter(_ audit: DocEstimateResult.Audit) -> some View {
            if audit.added > 0 { Text("Добавлено проверкой работ: \(audit.added) — отмечены в смете.").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
            if let checked = audit.pricesChecked, checked > 0 { Text("Ценовой аудитор проверил \(checked) цен, исправлено: \(audit.pricesFixed ?? 0).").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
    }

    /// Раздел с суммами после выбора; все его позиции вне сметы — нули.
    private func live(_ section: DocSection) -> DocSection {
        result.sections.first { $0.title == section.title }
            ?? DocSection(title: section.title, works: DocRange(), materials: DocRange(), machines: DocRange(), items: [])
    }

    /// Подпись раздела, который целиком вне итога.
    private func outNote(_ state: ScopeState?) -> String? {
        switch state {
        case .optional: return "опция — в итог не входит".tr
        case .excluded: return "убрано — в итог не входит".tr
        default: return nil
        }
    }

    /// Все позиции сметы на своих местах: у каждой — «в смете», «опция» или «не надо»; суммы разделов — после выбора.
    private var sectionsList: some View {
        let maxTotal = max(result.sections.map(\.total).max() ?? 1, 1)
        let adds = Dictionary((scoped.options + scoped.excluded).map { ($0.key, $0.add.total) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(source.sections.enumerated()), id: \.element.id) { index, original in
                let section = live(original)
                let sectionState = scoped.state(of: original)
                let open = expanded.contains(section.id)
                VStack(alignment: .leading, spacing: 10) {
                  HStack(alignment: .center, spacing: 2) {
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { if open { expanded.remove(section.id) } else { expanded.insert(section.id) } }
                    } label: {
                        HStack(alignment: .center, spacing: 14) {
                            GradientIconTile(Self.symbol(for: section.title), palette: IconPalette.cycle(index + 1), size: 50)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(section.title.tr).font(.cardTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                if let note = outNote(sectionState) {
                                    Text(note).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                                } else {
                                Text("работы \(CalculationEngine.money(section.works.typical)) · материалы \(CalculationEngine.money(section.materials.typical))\(section.machines.typical > 0 ? " · " + String(format: "техника %@".tr, CalculationEngine.money(section.machines.typical)) : "")")
                                    .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                                }
                                GeometryReader { proxy in
                                    ZStack(alignment: .leading) {
                                        MaketPlate().fill(Theme.panelRaised)
                                        MaketPlate().fill(Theme.accentGradient).frame(width: max(6, proxy.size.width * section.total / maxTotal * (appeared ? 1 : 0)))
                                    }
                                }
                                .frame(height: 6)
                                .accessibilityHidden(true)
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(CalculationEngine.money(section.total)).font(.system(.subheadline, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                                    .rotationEffect(.degrees(open ? 180 : 0))
                            }
                        }
                        .contentShape(Rectangle())
                        .opacity(outNote(sectionState) == nil ? 1 : 0.55)
                    }
                    .buttonStyle(.plain)
                    ScopeStateMenu(state: sectionState, title: "Весь раздел", onPick: { state in setScope(state, original.items) })
                  }
                    if open {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(original.items) { work in
                                DocWorkRow(work: work, state: scoped.state(work), add: adds[DocEstimateResult.scopeKey(work)], onState: { state in setScope(state, [work]) })
                            }
                        }
                            .padding(.leading, 64)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(16)
                if index < source.sections.count - 1 { Divider().padding(.leading, 80) }
            }
        }
        .softCard()
    }

    /// Значок раздела сметы по его названию.
    static func symbol(for title: String) -> String {
        let s = title.lowercased()
        let map: [([String], String)] = [
            (["фундамент", "свай", "основан"], "square.stack.3d.down.right.fill"),
            (["кровл", "крыш"], "house.fill"),
            (["фасад"], "building.2.fill"),
            (["окн", "двер", "проём"], "door.left.hand.open"),
            (["стен", "коробк", "каркас", "перекрыт", "металл"], "square.grid.3x3.fill"),
            (["отдел", "пол", "потол", "плитк"], "paintbrush.pointed.fill"),
            (["электр", "освещ"], "bolt.fill"),
            (["вод", "канализ", "сантех", "отоплен", "инжен"], "drop.fill"),
            (["земл", "участ", "благоустр", "забор"], "tree.fill"),
            (["доставк", "техник", "логист"], "truck.box.fill"),
        ]
        return map.first { $0.0.contains { s.contains($0) } }?.1 ?? "hammer.fill"
    }

    private var purchaseList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Все материалы объекта, сложенные по работам, с нормами и отходами; техника и рейсы доставки.").font(.footnote).foregroundStyle(Theme.muted)
            if !result.materials.isEmpty {
                // Кто покупает каждую позицию и почему; три итога; список покупок заказчику.
                SupplyPanel(result: result, model: workspace)
            } else {
                purchaseRows
            }
        }
    }

    /// Прежний список (нет материалов — только техника и доставка).
    private var purchaseRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array((result.materials + result.machines).enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 12) {
                        GradientIconTile(index < result.materials.count ? "shippingbox.fill" : "truck.box.fill", palette: index < result.materials.count ? .amber : .orange, size: 36)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("\(CalculationEngine.format(item.quantity)) \(item.unit) × \(item.price?.hasPrice == true ? CalculationEngine.money(item.price?.typical ?? 0) : "нет цены")\(item.price?.estimated == true ? " · экспертная цена" : "")").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Text(CalculationEngine.money(item.quantity * (item.price?.typical ?? 0))).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    DocSourcesRow(price: item.price)
                }
                .padding(14).softCard(radius: 18)
            }
        }
    }

    private var basisList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let object = result.object, let summary = object.summary, !summary.isEmpty { InfoNote(text: summary) }
            if let sources = result.sources, !sources.isEmpty {
                card("Документы", icon: "doc.on.doc.fill", palette: .blue, sources.map { String(format: "%@ — %@, листов: %lld".tr, $0.name, $0.kind, $0.pages) })
            }
            if let d = result.discrepancies, !d.isEmpty { card("Расхождения двух чтений и решения", icon: "arrow.triangle.branch", palette: .orange, d) }
            // Опции и «не входит» — в карточке выбора выше: здесь только допущения расчёта (в КП и PDF они идут вместе).
            if let a = source.assumptions, !a.isEmpty { card("Допущения", icon: "lightbulb.fill", palette: .amber, a) }
            card("Как считалось", icon: "function", palette: .green, [
                (result.sources ?? []).isEmpty && result.object?.type == "Жилой дом"
                    ? "Объёмы посчитаны по размерам дома: периметр, стены за вычетом окон и дверей, кровля по скатам с уклоном, фундамент по сечению."
                    : "Объёмы сняты с документов ИИ‑сметчиком; спорные листы перечитал второй, независимый агент на другой модели ИИ, ведомость свёл главный сметчик.",
                "Материалы — по нормам расхода (ГЭСН и практика) с отходами; одинаковые материалы сложены в закупку.",
                String(format: "Цены — рыночные предложения магазинов, маркетплейсов и подрядчиков, город: %@; работа считается отдельно от материалов.".tr, result.city.tr),
                result.options?.deliveryAsPercent == false
                    ? "Техника — по реальной аренде: смены и минимальный заказ, подача и перебазировка; мелкий инструмент — в работе бригады. Доставка — рейсами по закупке. Цены техники и рейсов — медиана нескольких предложений (Авито, частники, компании)."
                    : String(format: "Доставка: %@ %% от материалов.".tr, CalculationEngine.format(result.options?.deliveryPct ?? 4)),
                String(format: "Непредвиденные: %@ %%. Налоги: %@".tr, CalculationEngine.format(result.options?.contingencyPct ?? 5), result.tax.title.tr)
                    + (result.tax == .vatOnTop && result.options?.taxMode != nil ? " (материалы по рознице — без повторного НДС).".tr : "."),
            ])
        }
    }

    private func card(_ title: String, icon: String, palette: IconPalette, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile(icon, palette: palette, size: 36)
                Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
            }
            ForEach(lines, id: \.self) { Text("• " + $0.tr).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }
}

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
        case .noVAT: "Итог без НДС. Основание можно вписать в реквизитах КП."
        case .selfEmployed: "Итог без НДС; в КП — строка о налоге на профессиональный доход."
        case .usn5, .usn7: "НДС по пониженной ставке начисляется сверху итога; вычета НДС поставщиков нет."
        case .vatOnTop: "Материалы по розничной цене уже содержат НДС — не начисляем повторно"
        case .vatIncluded: "Итог не меняется — в КП покажем, сколько в нём НДС."
        }
    }
}

struct DocWorkRow: View {
    let work: DocWork
    /// Состав сметы: позиция в смете, опция или «не надо»; `add` — сколько она добавит к итогу, если её включить.
    var state: ScopeState = .included
    var add: Double? = nil
    /// Выбор состояния («⋯» справа); nil — строка без выбора.
    var onState: ((ScopeState) -> Void)? = nil
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 2) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(alignment: .top, spacing: 8) {
                    Text(work.id).font(.footnote.weight(.bold)).foregroundStyle(Theme.orange).frame(width: 34, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(work.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text("\(CalculationEngine.format(work.quantity)) \(work.unit) × \(work.price?.hasPrice == true ? CalculationEngine.money(work.price?.typical ?? 0) : "нет цены") работа")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        ScopeStateTag(state: state, add: add)
                        HStack(spacing: 6) {
                            if work.added == true { tag("добавлено проверкой", Theme.danger) }
                            if work.confidence == "low" { tag("объём — оценка", Theme.muted) }
                            if work.price?.estimated == true { tag("экспертная цена", Theme.orange) }
                            if work.price?.rechecked == true { tag("цена перепроверена", Theme.success) }
                        }
                    }
                    Spacer(minLength: 6)
                    Text(CalculationEngine.money(work.sum ?? 0)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink)
                        .strikethrough(state == .excluded)
                }
                .contentShape(Rectangle())
                .opacity(state == .included ? 1 : 0.6)
            }
            .buttonStyle(.plain)
            if let onState { ScopeStateMenu(state: state, onPick: onState) }
          }
            if open {
                if let basis = work.basis, !basis.isEmpty { Label(basis.tr, systemImage: "ruler").font(.footnote).foregroundStyle(Theme.ink) }
                if let note = work.price?.note, !note.isEmpty { Label(note.tr, systemImage: "checkmark.shield").font(.footnote).foregroundStyle(Theme.muted) }
                DocSourcesRow(price: work.price)
                ForEach(work.materials + work.machines) { m in
                    HStack(alignment: .top) {
                        Text("• \(m.name)").font(.footnote).foregroundStyle(Theme.ink)
                        Spacer(minLength: 6)
                        Text("\(CalculationEngine.format(m.quantity)) \(m.unit) · \(CalculationEngine.money(m.sum ?? 0))").font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 0.5) }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text.tr).font(.footnote.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(color.opacity(0.12), in: MaketPlate()).foregroundStyle(color)
    }
}

struct DocSourcesRow: View {
    let price: DocPrice?
    var body: some View {
        if let sources = price?.sources, !sources.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let example = price?.example, !example.isEmpty { Text(example).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
                    ForEach(sources, id: \.url) { source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                Label(source.title.isEmpty ? (url.host ?? "источник") : source.title, systemImage: "link").font(.footnote.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.orange)
                            }
                        }
                    }
                }
            }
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
