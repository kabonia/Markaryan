import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Hub: new estimate, jobs in progress, saved estimates

struct DocEstimateHubView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(eyebrow: "Сметный отдел ИИ", title: "Смета по документам")
                Text("Загрузите чертежи, задание или готовую смету — ИИ снимет объёмы, посчитает материалы и цены вашего города и проверит себя на пропуски.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                NavigationLink { DocEstimateNewView() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "doc.text.magnifyingglass").font(.title2).foregroundStyle(Theme.orange)
                            .frame(width: 52, height: 52).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Новая смета").font(.headline).foregroundStyle(.white)
                            Text("Загрузите PDF, Excel, фото листов или текст").font(.caption).foregroundStyle(.white.opacity(0.8))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(18)
                    .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
                }
                .buttonStyle(PremiumCardPressStyle())

                if !center.running.isEmpty {
                    Text("СЧИТАЕТСЯ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                    ForEach(center.running) { job in DocEstimateProgressCard(job: job) }
                }
                if !center.saved.isEmpty {
                    Text("МОИ СМЕТЫ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                    ForEach(center.saved) { item in
                        NavigationLink { DocEstimateResultLoader(id: item.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.richtext").foregroundStyle(Theme.orange).frame(width: 40, height: 40).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                    Text("\(item.city) · \(item.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Text(CalculationEngine.money(item.total)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink)
                            }
                            .padding(14).panelCard(18)
                        }
                        .buttonStyle(PremiumCardPressStyle())
                        .contextMenu { Button(role: .destructive) { center.delete(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                    }
                }
                if center.saved.count >= 2 {
                    NavigationLink { DocEstimateCompareView() } label: { SecondaryActionLabel(title: "Сравнить две сметы", icon: "arrow.left.arrow.right") }
                        .buttonStyle(PremiumPressStyle())
                }
                InfoNote(text: "Точность зависит от документов: чем полнее АР и КР (планы с размерами, разрезы, спецификации, ведомости отделки и проёмов), тем точнее объёмы. Каждая цифра в смете — с формулой или ссылкой на лист.")
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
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
    private let stages: [(String, String)] = [("read", "Чтение документов двумя агентами"), ("merge", "Сводная ведомость объёмов"), ("norms", "Нормы расхода и техника"), ("prices", "Рыночные цены"), ("audit", "Проверка аудитором"), ("additions", "Добавленные проверкой работы"), ("verify", "Ценовой аудитор: каждая цена")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.title.tr).font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                if job.error == nil { ProgressView() }
            }
            if let error = job.error {
                Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger)
                Button("Убрать") { center.delete(job.id) }.font(.subheadline.weight(.semibold))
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
                            if index == current, job.progress > 0, job.progress < 1 { Text("\(Int(job.progress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted) }
                        }
                    }
                }
                Text("Обычно 5–15 минут. Можно свернуть приложение — пришлём уведомление.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(16).panelCard(20)
    }
}

// MARK: - New estimate

struct DocEstimateNewView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var docs: [DocAttachment] = []
    @State private var vat = false
    @State private var delivery = 4.0
    /// Доставка процентом от материалов вместо расчёта рейсов (когда доставка уже заложена в ценах или считается иначе).
    @State private var deliveryPercent = false
    @State private var contingency = 5.0
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?
    @ObservedObject private var billing = BillingCenter.shared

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
                HStack {
                    Label("Цены: \(store.projectCity)", systemImage: "location.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    NavigationLink("Изменить") { RegionPickerView() }.font(.subheadline.weight(.semibold))
                }
                .padding(14).panelCard(16)

                Text("ДОКУМЕНТЫ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                ForEach($docs) { $doc in
                    HStack(spacing: 12) {
                        Group {
                            if let preview = doc.preview { Image(uiImage: preview).resizable().scaledToFill() }
                            else { Image(systemName: "doc.text").foregroundStyle(Theme.orange) }
                        }
                        .frame(width: 44, height: 44).background(Theme.accentTint).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(doc.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(doc.summary.tr).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 6)
                        Menu {
                            Picker("Тип", selection: $doc.kind) { ForEach(DocKind.allCases) { Text($0.title.tr).tag($0) } }
                        } label: {
                            Text(doc.kind.short.tr).font(.caption.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 6).tapArea(8, .vertical)
                                .background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange)
                        }
                        Button { docs.removeAll { $0.id == doc.id } } label: { Image(systemName: "xmark.circle.fill").accessibilityLabel("Очистить").foregroundStyle(Theme.muted) }
                    }
                    .padding(12).panelCard(16)
                }
                HStack(spacing: 10) {
                    Button { importing = true } label: { SecondaryActionLabel(title: "PDF / Excel", icon: "doc.badge.plus") }
                    PhotosPicker(selection: $photos, maxSelectionCount: 20, matching: .images) { SecondaryActionLabel(title: "Фото листов", icon: "photo.on.rectangle") }
                }
                .buttonStyle(PremiumPressStyle())
                if pages > 0 { Text("Листов: \(pages) из \(DocAttachment.maxPages). Укажите тип каждого документа — АР, КР, ТЗ или смета: агенты читают их по‑разному.").font(.caption).foregroundStyle(Theme.muted) }

                Text("СПИСОК РАБОТ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                TextEditor(text: $text)
                    .frame(minHeight: 140).scrollContentBackground(.hidden).foregroundStyle(Theme.ink)
                    .padding(10).panelCard(16)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Например: дом 10×12 из газобетона D500 300 мм, лента 400×1200 B25, перекрытие монолит 200 мм, кровля металлочерепица… Или просто список наименований с объёмами.")
                                .font(.subheadline).foregroundStyle(Theme.muted.opacity(0.7)).padding(16).allowsHitTesting(false)
                        }
                    }

                Text("НАЛОГИ И НАКЛАДНЫЕ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                VStack(spacing: 12) {
                    Toggle("НДС 22 %", isOn: $vat).foregroundStyle(Theme.ink)
                    Toggle("Доставка — % от материалов", isOn: $deliveryPercent.animation()).foregroundStyle(Theme.ink)
                    if deliveryPercent {
                        Stepper("Доставка материалов: \(Int(delivery)) %", value: $delivery, in: 0...15).foregroundStyle(Theme.ink)
                    } else {
                        Text("Техника — по реальной аренде (смены, минимальный заказ, подача), доставка — рейсами по закупке. Строки доставки из ваших документов не задваиваются.")
                            .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Stepper("Непредвиденные: \(Int(contingency)) %", value: $contingency, in: 0...20).foregroundStyle(Theme.ink)
                }
                .font(.subheadline).padding(14).panelCard(16)

                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger) }
                if busy {
                    HStack(spacing: 10) { ProgressView(); Text("Готовим и отправляем документы…").font(.subheadline).foregroundStyle(Theme.muted) }
                        .frame(maxWidth: .infinity).padding(16)
                } else {
                    PrimaryButton(title: "Рассчитать смету", icon: "sparkles") { Task { await start() } }
                        .disabled(!canStart).opacity(canStart ? 1 : 0.5)
                    priceNote
                }
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .navigationTitle("Новая смета").helperScreen("Новая смета по документам", details: "Документов: \(docs.count), листов: \(pages)")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .plainText, .commaSeparatedText, .rtf, .spreadsheet, UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet, UTType("com.microsoft.excel.xls") ?? .spreadsheet], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await add(urls) } }
        }
        .onChange(of: photos) { _, items in Task { await addPhotos(items) } }
    }

    /// Цена до нажатия: сама смета, доплата за листы сверх двух и сколько ждать.
    private var priceNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            PaidNote(kind: "smeta")
            if billing.credits(for: "smetaPage") != nil {
                HStack(spacing: 6) {
                    Text("+ за каждый лист сверх двух:").font(.caption).foregroundStyle(Theme.muted)
                    PaidNote(kind: "smetaPage")
                }
            }
            Text("Обычно 5–15 минут. Можно свернуть приложение — пришлём уведомление.").font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label.tr).font(.subheadline).foregroundStyle(Theme.muted)
            content().padding(14).panelCard(16)
        }
    }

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
                } else { error = "Не удалось открыть «\(name)» (файл больше 25 МБ?)." }
            } else if ext == "xls" {
                error = "«\(name)» — старый формат .xls. Сохраните его в Excel как .xlsx и загрузите снова."
            } else if type?.conforms(to: .pdf) == true {
                if let doc = DocAttachment.fromPDF(url, pageBudget: DocAttachment.maxPages - pages) { docs.append(doc) }
                else { error = "Не удалось открыть «\(name)» или лимит \(DocAttachment.maxPages) листов исчерпан." }
            } else if type?.conforms(to: .image) == true, let data = try? Data(contentsOf: url), let image = UIImage(data: data), pages < DocAttachment.maxPages {
                if let doc = DocAttachment.fromImage(image, name: name, kind: DocKind.guess(name)) { docs.append(doc) }
            } else if ext == "rtf", let rich = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                let content = rich.string
                if !content.isEmpty { docs.append(DocAttachment(name: name, kind: DocKind.guess(name), text: String(content.prefix(120_000)))) }
            } else if !["txt", "csv", "md", "json", "xml", "tsv", ""].contains(ext) && type?.conforms(to: .text) != true {
                error = "«\(name)» — формат не поддерживается. Подойдут PDF, Excel (.xlsx), фото и текст."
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
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
               let doc = DocAttachment.fromImage(image, name: "Фото листа \(docs.count + 1)", kind: index == 0 ? .ar : (docs.last?.kind ?? .ar)) {
                docs.append(doc)
            }
        }
    }

    private func start() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            _ = try await DocEstimateCenter.shared.start(title: title.trimmingCharacters(in: .whitespaces), city: store.projectCity, text: text, docs: docs,
                                                          options: .init(vat: vat, vatPct: 22, deliveryPct: deliveryPercent ? delivery : 0, contingencyPct: contingency, deliveryMode: deliveryPercent ? "percent" : "lines"))
            Haptics.success()
            dismiss()
        } catch {
            self.error = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Отправить документы на смету")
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
        else { ContentUnavailableView("Смета не найдена", systemImage: "doc.questionmark") }
    }
}

struct DocEstimateResultView: View {
    let result: DocEstimateResult
    /// Номер сохранённой сметы — тогда сверху есть «Сохранить в объект». У расчёта по параметрам (дом, металл) его нет.
    var saveID: String? = nil
    @State private var tab = 0
    @State private var shareFile: SharedFile?
    @State private var proposalOpen = false
    @State private var expanded: Set<String> = []
    @State private var moreOpen = false

    private var t: DocTotals { result.totals.typical }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                if let saveID {
                    SaveToObjectButton(kind: .docEstimate, id: saveID, title: result.title, subtitle: CalculationEngine.money(t.total))
                }
                exportRow
                if let audit = result.audit, !audit.verdict.isEmpty || !audit.issues.isEmpty { auditCard(audit) }
                StudioTabs([StudioTab(0, "Смета", "list.bullet.rectangle"), StudioTab(1, "Закупка", "cart"), StudioTab(2, "Откуда цифры", "ruler")], selection: $tab)
                switch tab {
                case 0: sectionsList
                case 1: purchaseList
                default: basisList
                }
                Text("ЧТО ДАЛЬШЕ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                EstimateToObjectButtons(result: result)
                moreActions
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .navigationTitle(result.title.tr).helperScreen("Смета по документам: \(result.title)", details: "Итого \(CalculationEngine.money(t.total)); разделы: " + result.sections.map { "\($0.title) \(CalculationEngine.money($0.total))" }.joined(separator: "; "))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: $proposalOpen) { ProposalExportSheet(result: result) }
    }

    /// Две выгрузки в ряд и честная подпись, что это за файлы.
    private var exportRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { proposalOpen = true } label: { SecondaryActionLabel(title: "КП в PDF", icon: "doc.richtext") }
                Button { if let url = DocEstimateExport.csv(result) { shareFile = SharedFile(url: url) } } label: { SecondaryActionLabel(title: "Таблица CSV", icon: "tablecells") }
            }
            .buttonStyle(PremiumPressStyle())
            Text("КП — коммерческое предложение для заказчика. Таблица CSV открывается в Excel, Numbers и Google Таблицах.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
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
                ContractorLinkButton(title: result.title, text: {
                    (["СМЕТА · \(result.city.uppercased())", "\(result.title)", "Итого: \(CalculationEngine.money(t.total))", ""]
                     + result.sections.map { "\($0.title): \(CalculationEngine.money($0.total))" }).joined(separator: "\n")
                })
                PartnerOfferSection(category: "house", summary: "Здравствуйте! Смета «\(result.title)» по рыночным ценам: \(CalculationEngine.money(t.total)). Подскажите вашу цену?")
            }
            .padding(.top, 12)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ещё").font(.headline).foregroundStyle(Theme.ink)
                Text("Варианты цены, тендер, ссылка подрядчику").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .tint(Theme.orange)
        .padding(16).panelCard(20)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ИТОГО ПО СМЕТЕ · \(result.city.uppercased())").font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.8))
            Text(CalculationEngine.money(t.total)).font(.system(size: 36, weight: .bold, design: .default)).monospacedDigit().foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1)
            Text("Рынок: \(CalculationEngine.money(result.totals.low.total)) – \(CalculationEngine.money(result.totals.high.total))").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
            if let area = result.object?.area, area > 0 { Text("≈ \(CalculationEngine.money(t.total / area)) за м² · \(CalculationEngine.format(area)) м²").font(.caption).foregroundStyle(.white.opacity(0.8)) }
            Divider().overlay(.white.opacity(0.25)).padding(.vertical, 4)
            VStack(spacing: 5) {
                line("Работы", t.works); line("Материалы", t.materials); line("Техника", t.machines)
                line("Доставка", t.delivery); line("Непредвиденные", t.contingency)
                if t.vat > 0 { line("НДС 22 %", t.vat) }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
    }

    private func line(_ title: String, _ value: Double) -> some View {
        HStack { Text(title.tr); Spacer(); Text(CalculationEngine.money(value)).monospacedDigit() }.font(.caption).foregroundStyle(.white.opacity(0.9))
    }

    private func auditCard(_ audit: DocEstimateResult.Audit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Проверка аудитором", systemImage: "checkmark.shield.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.orange)
            if !audit.verdict.isEmpty { Text(audit.verdict.tr).font(.subheadline).foregroundStyle(Theme.ink) }
            ForEach(audit.issues, id: \.self) { issue in
                Label(issue.text.tr, systemImage: issue.severity == "critical" ? "exclamationmark.octagon.fill" : issue.severity == "warning" ? "exclamationmark.triangle.fill" : "info.circle")
                    .font(.caption).foregroundStyle(issue.severity == "critical" ? Theme.danger : Theme.ink)
            }
            if audit.added > 0 { Text("Добавлено проверкой работ: \(audit.added) — отмечены в смете.").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted) }
            if let checked = audit.pricesChecked, checked > 0 { Text("Ценовой аудитор проверил \(checked) цен, исправлено: \(audit.pricesFixed ?? 0).").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted) }
            if let unpriced = result.unpriced, unpriced > 0 { Text("Без рыночной цены: \(unpriced) позиций — уточните у поставщиков.").font(.caption.weight(.semibold)).foregroundStyle(Theme.danger) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panelCard(20)
    }

    private var sectionsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(result.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Button { withAnimation(.snappy) { if expanded.contains(section.id) { expanded.remove(section.id) } else { expanded.insert(section.id) } } } label: {
                        HStack {
                            Text(section.title.tr).font(.headline).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                            Spacer()
                            Text(CalculationEngine.money(section.total)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink)
                            Image(systemName: expanded.contains(section.id) ? "chevron.up" : "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    Text("Работы \(CalculationEngine.money(section.works.typical)) · материалы \(CalculationEngine.money(section.materials.typical))\(section.machines.typical > 0 ? " · техника \(CalculationEngine.money(section.machines.typical))" : "")")
                        .font(.caption).foregroundStyle(Theme.muted)
                    if expanded.contains(section.id) {
                        ForEach(section.items) { work in DocWorkRow(work: work) }
                    }
                }
                .padding(16).panelCard(20)
            }
        }
    }

    private var purchaseList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Все материалы объекта, сложенные по работам, с нормами и отходами; техника и рейсы доставки.").font(.caption).foregroundStyle(Theme.muted)
            ForEach(result.materials + result.machines) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(CalculationEngine.money(item.quantity * (item.price?.typical ?? 0))).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    Text("\(CalculationEngine.format(item.quantity)) \(item.unit) × \(item.price?.hasPrice == true ? CalculationEngine.money(item.price?.typical ?? 0) : "нет цены")\(item.price?.estimated == true ? " · экспертная цена" : "")").font(.caption).foregroundStyle(Theme.muted)
                    DocSourcesRow(price: item.price)
                }
                .padding(14).panelCard(18)
            }
        }
    }

    private var basisList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let object = result.object, let summary = object.summary, !summary.isEmpty { InfoNote(text: summary) }
            if let sources = result.sources, !sources.isEmpty {
                card("Документы", sources.map { "\($0.name) — \($0.kind.uppercased()), \($0.pages) л." })
            }
            if let d = result.discrepancies, !d.isEmpty { card("Расхождения двух чтений и решения", d) }
            if let a = result.assumptions, !a.isEmpty { card("Допущения", a) }
            card("Как считалось", [
                (result.sources ?? []).isEmpty && result.object?.type == "Жилой дом"
                    ? "Объёмы посчитаны по размерам дома: периметр, стены за вычетом окон и дверей, кровля по скатам с уклоном, фундамент по сечению."
                    : "Объёмы сняты с документов двумя независимыми агентами на разных моделях ИИ и сведены главным сметчиком.",
                "Материалы — по нормам расхода (ГЭСН и практика) с отходами; одинаковые материалы сложены в закупку.",
                "Цены — рыночные предложения магазинов, маркетплейсов и подрядчиков в г. \(result.city); работа считается отдельно от материалов.",
                result.options?.deliveryAsPercent == false
                    ? "Техника — по реальной аренде: смены и минимальный заказ, подача и перебазировка; мелкий инструмент — в работе бригады. Доставка — рейсами по закупке. Цены техники и рейсов — медиана нескольких предложений (Авито, частники, компании)."
                    : "Доставка \(CalculationEngine.format(result.options?.deliveryPct ?? 4)) % от материалов.",
                "Непредвиденные \(CalculationEngine.format(result.options?.contingencyPct ?? 5)) %\(result.options?.vat == true ? ", НДС 22 %" : "").",
            ])
        }
    }

    private func card(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            ForEach(lines, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panelCard(18)
    }
}

struct DocWorkRow: View {
    let work: DocWork
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(alignment: .top, spacing: 8) {
                    Text(work.id).font(.caption2.weight(.bold)).foregroundStyle(Theme.orange).frame(width: 34, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(work.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text("\(CalculationEngine.format(work.quantity)) \(work.unit) × \(work.price?.hasPrice == true ? CalculationEngine.money(work.price?.typical ?? 0) : "нет цены") работа")
                            .font(.caption).foregroundStyle(Theme.muted)
                        HStack(spacing: 6) {
                            if work.added == true { tag("добавлено проверкой", Theme.danger) }
                            if work.confidence == "low" { tag("объём — оценка", Theme.muted) }
                            if work.price?.estimated == true { tag("экспертная цена", Theme.orange) }
                            if work.price?.rechecked == true { tag("цена перепроверена", Theme.success) }
                        }
                    }
                    Spacer(minLength: 6)
                    Text(CalculationEngine.money(work.sum ?? 0)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
            .buttonStyle(.plain)
            if open {
                if let basis = work.basis, !basis.isEmpty { Label(basis.tr, systemImage: "ruler").font(.caption).foregroundStyle(Theme.ink) }
                if let note = work.price?.note, !note.isEmpty { Label(note.tr, systemImage: "checkmark.shield").font(.caption).foregroundStyle(Theme.muted) }
                DocSourcesRow(price: work.price)
                ForEach(work.materials + work.machines) { m in
                    HStack(alignment: .top) {
                        Text("• \(m.name)").font(.caption).foregroundStyle(Theme.ink)
                        Spacer(minLength: 6)
                        Text("\(CalculationEngine.format(m.quantity)) \(m.unit) · \(CalculationEngine.money(m.sum ?? 0))").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 0.5) }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text.tr).font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(color.opacity(0.12), in: Capsule()).foregroundStyle(color)
    }
}

struct DocSourcesRow: View {
    let price: DocPrice?
    var body: some View {
        if let sources = price?.sources, !sources.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let example = price?.example, !example.isEmpty { Text(example).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1) }
                    ForEach(sources, id: \.url) { source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                Label(source.title.isEmpty ? (url.host ?? "источник") : source.title, systemImage: "link").font(.caption2.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange)
                            }
                        }
                    }
                }
            }
        }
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

    private var first: DocEstimateResult? { center.result(firstID) }
    private var second: DocEstimateResult? { center.result(secondID) }

    private func rows(_ a: DocEstimateResult, _ b: DocEstimateResult) -> [Row] {
        var order: [String] = []
        for title in a.sections.map(\.title) + b.sections.map(\.title) where !order.contains(title) { order.append(title) }
        return order.map { title in
            Row(id: title, old: a.sections.first { $0.title == title }?.total, new: b.sections.first { $0.title == title }?.total)
        }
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
        .background(Theme.background)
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
                Text(CalculationEngine.money(new)).font(.title.bold()).monospacedDigit().foregroundStyle(Theme.ink)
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
                        Text(note(row)).font(.caption).foregroundStyle(Theme.muted)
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
