import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Hub: new estimate, jobs in progress, saved estimates

struct DocEstimateHubView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared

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
                        .background(.white, in: Capsule())
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
                    .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
                }
                .buttonStyle(PremiumCardPressStyle())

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
                                        Text("\(item.city) · \(item.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Theme.muted)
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
    private let stages: [(String, String)] = [("read", "Чтение документов двумя агентами"), ("merge", "Сводная ведомость объёмов"), ("norms", "Нормы расхода и техника"), ("prices", "Рыночные цены"), ("audit", "Проверка аудитором"), ("additions", "Добавленные проверкой работы"), ("verify", "Ценовой аудитор: каждая цена")]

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
                HStack(spacing: 12) {
                    GradientIconTile("location.fill", palette: .blue, size: 38)
                    Text("Цены: \(store.projectCity)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    NavigationLink("Изменить") { RegionPickerView() }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
                }
                .padding(12).softCard(radius: 18)

                SectionHeader("Документы").padding(.top, 6)
                ForEach($docs) { $doc in
                    HStack(spacing: 12) {
                        Group {
                            if let preview = doc.preview { Image(uiImage: preview).resizable().scaledToFill() }
                            else { GradientIconTile("doc.text.fill", palette: .blue, size: 44) }
                        }
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    .padding(12).softCard(radius: 18)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
                HStack(spacing: 10) {
                    Button { importing = true } label: { SecondaryActionLabel(title: "PDF / Excel", icon: "doc.badge.plus") }
                    PhotosPicker(selection: $photos, maxSelectionCount: 20, matching: .images) { SecondaryActionLabel(title: "Фото листов", icon: "photo.on.rectangle") }
                }
                .buttonStyle(PremiumPressStyle())
                if pages > 0 { Text("Листов: \(pages) из \(DocAttachment.maxPages). Укажите тип каждого документа — АР, КР, ТЗ или смета: агенты читают их по‑разному.").font(.caption).foregroundStyle(Theme.muted) }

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
                .font(.subheadline).tint(Theme.accent).padding(14).softCard(radius: 18)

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
        .screenBackground(mesh: false)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: docs.count)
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
            content().padding(14).fieldSurface(16)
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
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var t: DocTotals { result.totals.typical }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                summaryCard
                if let saveID {
                    SaveToObjectButton(kind: .docEstimate, id: saveID, title: result.title, subtitle: CalculationEngine.money(t.total))
                }
                if let audit = result.audit, !audit.verdict.isEmpty || !audit.issues.isEmpty { auditCard(audit) }
                PillSegmented(selection: $tab, segments: [PillSegment("Смета", value: 0, icon: "list.bullet.rectangle"),
                                                          PillSegment("Закупка", value: 1, icon: "cart"),
                                                          PillSegment("Откуда цифры", value: 2, icon: "ruler")], style: .neutral)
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
                SectionHeader("Что дальше").padding(.top, 6)
                EstimateToObjectButtons(result: result)
                moreActions
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle(result.title.tr).helperScreen("Смета по документам: \(result.title)", details: "Итого \(CalculationEngine.money(t.total)); разделы: " + result.sections.map { "\($0.title) \(CalculationEngine.money($0.total))" }.joined(separator: "; "))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { proposalOpen = true } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("КП в PDF")
            }
        }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: $proposalOpen) { ProposalExportSheet(result: result) }
        .onAppear {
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
        [("Работы", t.works, Theme.accent),
         ("Материалы", t.materials, Theme.sky),
         ("Техника и доставка", t.machines + t.delivery, IconPalette.orange.deep),
         ("Резерв и НДС", t.contingency + t.vat, IconPalette.violet.deep)].filter { $0.1 > 0 }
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
                    Text(CalculationEngine.money(appeared ? t.total : 0)).font(.system(size: 30, weight: .heavy)).tracking(-0.8).monospacedDigit()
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
        }
        .padding(20)
        .softCard(radius: Theme.Radius.hero, raised: true)
        .accessibilityElement(children: .combine)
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
                Text(Self.compact(t.total)).font(.system(size: 22, weight: .heavy)).tracking(-0.6).monospacedDigit()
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

    /// Выгрузки: КП в PDF — главное действие, таблица — второе.
    private var exportRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            PrimaryButton(title: "Отправить смету в PDF", icon: "square.and.arrow.up") { proposalOpen = true }
            Button { if let url = DocEstimateExport.csv(result) { shareFile = SharedFile(url: url) } } label: { SecondaryActionLabel(title: "Таблица CSV", icon: "tablecells") }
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
            HStack(spacing: 12) {
                GradientIconTile("ellipsis", palette: .slate, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ещё").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Варианты цены, тендер, ссылка подрядчику").font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.accent)
        .padding(16).softCard()
    }

    private func auditCard(_ audit: DocEstimateResult.Audit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile("checkmark.shield.fill", palette: .green, size: 40)
                Text("Проверка аудитором").font(.cardTitle).foregroundStyle(Theme.ink)
            }
            if !audit.verdict.isEmpty { Text(audit.verdict.tr).font(.subheadline).foregroundStyle(Theme.ink) }
            ForEach(audit.issues, id: \.self) { issue in
                Label(issue.text.tr, systemImage: issue.severity == "critical" ? "exclamationmark.octagon.fill" : issue.severity == "warning" ? "exclamationmark.triangle.fill" : "info.circle")
                    .font(.caption).foregroundStyle(issue.severity == "critical" ? Theme.danger : Theme.ink)
            }
            if audit.added > 0 { Text("Добавлено проверкой работ: \(audit.added) — отмечены в смете.").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted) }
            if let checked = audit.pricesChecked, checked > 0 { Text("Ценовой аудитор проверил \(checked) цен, исправлено: \(audit.pricesFixed ?? 0).").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted) }
            if let unpriced = result.unpriced, unpriced > 0 { Text("Без рыночной цены: \(unpriced) позиций — уточните у поставщиков.").font(.caption.weight(.semibold)).foregroundStyle(Theme.danger) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var sectionsList: some View {
        let maxTotal = max(result.sections.map(\.total).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(result.sections.enumerated()), id: \.element.id) { index, section in
                let open = expanded.contains(section.id)
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { if open { expanded.remove(section.id) } else { expanded.insert(section.id) } }
                    } label: {
                        HStack(alignment: .center, spacing: 14) {
                            GradientIconTile(Self.symbol(for: section.title), palette: IconPalette.cycle(index + 1), size: 50)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(section.title.tr).font(.cardTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                Text("работы \(CalculationEngine.money(section.works.typical)) · материалы \(CalculationEngine.money(section.materials.typical))\(section.machines.typical > 0 ? " · техника \(CalculationEngine.money(section.machines.typical))" : "")")
                                    .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                                GeometryReader { proxy in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.panelRaised)
                                        Capsule().fill(Theme.accentGradient).frame(width: max(6, proxy.size.width * section.total / maxTotal * (appeared ? 1 : 0)))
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
                    }
                    .buttonStyle(.plain)
                    if open {
                        VStack(alignment: .leading, spacing: 0) { ForEach(section.items) { work in DocWorkRow(work: work) } }
                            .padding(.leading, 64)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(16)
                if index < result.sections.count - 1 { Divider().padding(.leading, 80) }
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
            Text("Все материалы объекта, сложенные по работам, с нормами и отходами; техника и рейсы доставки.").font(.caption).foregroundStyle(Theme.muted)
            ForEach(Array((result.materials + result.machines).enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 12) {
                        GradientIconTile(index < result.materials.count ? "shippingbox.fill" : "truck.box.fill", palette: index < result.materials.count ? .amber : .orange, size: 36)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("\(CalculationEngine.format(item.quantity)) \(item.unit) × \(item.price?.hasPrice == true ? CalculationEngine.money(item.price?.typical ?? 0) : "нет цены")\(item.price?.estimated == true ? " · экспертная цена" : "")").font(.caption).foregroundStyle(Theme.muted)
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
                card("Документы", icon: "doc.on.doc.fill", palette: .blue, sources.map { "\($0.name) — \($0.kind.uppercased()), \($0.pages) л." })
            }
            if let d = result.discrepancies, !d.isEmpty { card("Расхождения двух чтений и решения", icon: "arrow.triangle.branch", palette: .orange, d) }
            if let a = result.assumptions, !a.isEmpty { card("Допущения", icon: "lightbulb.fill", palette: .amber, a) }
            card("Как считалось", icon: "function", palette: .green, [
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

    private func card(_ title: String, icon: String, palette: IconPalette, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile(icon, palette: palette, size: 36)
                Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
            }
            ForEach(lines, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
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
        return DocEstimateResult(title: facts.name, city: "Сочи", createdAt: "2026-12-01",
                                 object: .init(name: facts.name, type: "Жилой дом", area: facts.area, floors: 2, summary: nil),
                                 sections: sections, totals: .init(typical: typical, low: low, high: high))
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
                .contentShape(Rectangle())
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
                Text(CalculationEngine.money(new)).font(.system(size: 30, weight: .heavy)).tracking(-0.8).monospacedDigit().foregroundStyle(Theme.ink)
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
