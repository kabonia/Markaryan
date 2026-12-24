import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Пояснение к «АР, КР, ТЗ» — для кнопки «i» у документов.
private let docTermsText = "АР — архитектурные решения: планы этажей с размерами, разрезы, фасады, списки отделки и проёмов. КР — конструкции: фундамент, стены, перекрытия, арматура. ТЗ — задание: список работ своими словами. Подойдёт и готовая смета подрядчика в Excel."

// MARK: - Смета считается

struct DocEstimateProgressCard: View {
    @ObservedObject private var center = DocEstimateCenter.shared
    let job: DocEstimateCenter.Running

    var body: some View {
        if let error = job.error {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GradientIconTile("exclamationmark.triangle.fill", size: 44)
                    name
                }
                failed(error)
            }
            .padding(16).softCard()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                name
                AIWaitCard(.smeta, stage: stage, startedAt: job.startedAt)
            }
        }
    }

    private var name: some View {
        Text(job.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// «Ищем цены в вашем городе · 42 %».
    private var stage: String {
        // Сервер шлёт ещё «logistics» (техника и доставка — часть норм) и «resume» (продолжение чтения).
        let key = job.stage == "logistics" ? "norms" : job.stage == "resume" ? "read" : job.stage
        let text = Self.stages[key]?.tr ?? DocEstimateCenter.stageText(job.stage, server: job.stageTitle)
        guard job.progress > 0, job.progress < 1 else { return text }
        return text + " · \(Int(job.progress * 100)) %"
    }

    private static let stages: [String: String] = ["read": "Читаем листы", "merge": "Собираем список работ", "norms": "Считаем материалы и технику", "prices": "Ищем цены в вашем городе",
                                                   "audit": "Проверяем, что не забыли", "additions": "Добавляем забытое", "verify": "Перепроверяем крупные цены"]

    /// «Повторить» открывает анкету с теми же файлами: загружать их заново не нужно, прочитанные листы сервер помнит.
    @ViewBuilder private func failed(_ error: String) -> some View {
        Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
        MaketButtonRow {
            NavigationLink { DocEstimateNewView(job: job.id) } label: { MaketButtonFace(title: "Повторить", icon: "arrow.clockwise", kind: .second, wide: false) }
            MaketButton(title: "Убрать", icon: "xmark", primary: false) { center.deleteWithUndo(job.id) }
        }
    }
}

// MARK: - «По документам»: новая смета

/// Чертежи, задание, таблица или список работ → сначала бесплатный подсчёт позиций и цена → «Сделать смету».
/// Всё введённое лежит в черновике: вышли, позвонили, смета не посчиталась — файлы на месте.
struct DocEstimateNewView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var center = DocEstimateCenter.shared
    /// Номер сметы, которую повторяем; nil — новая.
    private let job: String?
    @State private var keeper: DocDraftKeeper
    @State private var title = ""
    @State private var text = ""
    @State private var docs: [DocAttachment] = []
    /// Налоговый режим исполнителя; по умолчанию — из реквизитов.
    @State private var tax: TaxMode = ProposalProfileStore.shared.profile.taxMode
    @State private var delivery = 4.0
    /// Доставка процентом от материалов вместо расчёта рейсов (когда доставка уже заложена в ценах или считается иначе).
    @State private var deliveryPercent = false
    @State private var contingency = 5.0
    @State private var importing = false
    @State private var camera = false
    @State private var shot: UIImage?
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?
    /// «Считаем позиции…»: документы на сервере, он считает позиции и цену (ничего не списано).
    @State private var counting = false
    /// Цена перед запуском и номер задания, которое её ждёт.
    @State private var quote: DocEstimateQuote?
    @State private var quoteID: String?
    /// Не хватает кредитов: цена остаётся, рядом — «Пополнить».
    @State private var needsTopUp = false
    @State private var proOpen = false
    /// Черновик прочитан: до этого не пишем.
    @State private var opened = false
    /// Файлы прошлой сметы не нашлись.
    @State private var filesLost = false
    @State private var launched: String?

    init(job: String? = nil) {
        self.job = job
        _keeper = State(initialValue: DocDraftKeeper(job: job, base: UserDataPaths.base))
    }

    private var pages: Int { docs.reduce(0) { $0 + $1.pages.count } }
    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasInput: Bool { !docs.isEmpty || words.count > 10 }
    private var problem: String? {
        if !hasInput { return "Загрузите документ или опишите работы словами" }
        return store.priceCity.searchBlock
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let launched { launchedCard(launched) } else { form }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { if launched == nil { bar } }
        .screenBackground()
        .pageTitle("По документам").featureIntro(.docEstimate)
        .helperScreen("Смета по документам", details: "Документов: \(docs.count), листов: \(pages)")
        .showsResult(launched.map { ResultAddress(.estimate, id: $0) })
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: docs.count)
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await add(urls) } }
        }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in if let image { shot = nil; Task { await addShot(image) } } }
        .onChange(of: photos) { _, items in Task { await addPhotos(items) } }
        // Цена — для этих документов и настроек: что‑то поменяли — посчитать заново.
        .onChange(of: quoteInputs) { _, _ in quote = nil; quoteID = nil; needsTopUp = false }
        .task(id: draftKey) { await saveSoon() }
        .onAppear(perform: openDraft)
        .onDisappear { saveDraft() }
        // Баланс ещё не загружен (нет сети при запуске) — пробуем снова: цена не должна выглядеть бесплатной.
        .task { if billing.me == nil { await billing.refresh() } }
    }

    private static let fileTypes: [UTType] = {
        var types: [UTType] = [.pdf, .image, .plainText, .commaSeparatedText, .rtf, .spreadsheet]
        types.append(contentsOf: ["org.openxmlformats.spreadsheetml.sheet", "com.microsoft.excel.xls"].compactMap { UTType($0) })
        return types
    }()

    // MARK: Черновик

    private func openDraft() {
        guard !opened else { return }
        if let job, title.isEmpty, let old = center.running.first(where: { $0.id == job })?.title, old != "Смета" { title = old }
        keeper.open({ draft, folder in (draft, draft.docs.compactMap { DocAttachment($0, folder: folder) }) }) { restored in
            defer { opened = true }
            guard let (draft, files) = restored else { filesLost = job != nil; return }
            // Человек мог успеть что‑то добавить, пока черновик читался: его файлы — после прежних, а не вместо.
            docs = files + docs
            if title.isEmpty { title = draft.title }
            if text.isEmpty { text = draft.text }
            if let mode = TaxMode(parsing: draft.taxMode) { tax = mode }
            deliveryPercent = draft.deliveryInPercent
            delivery = draft.deliveryPct
            contingency = draft.contingencyPct
            filesLost = files.count < draft.docs.count
        }
    }

    private var draft: DocDraft {
        var draft = DocDraft()
        draft.title = title
        draft.text = text
        draft.docs = docs.map(\.draft)
        draft.taxMode = tax.rawValue
        draft.deliveryInPercent = deliveryPercent
        draft.deliveryPct = delivery
        draft.contingencyPct = contingency
        draft.job = quoteID
        return draft
    }

    private var draftKey: String { quoteInputs + (quoteID ?? "") + "\(opened)" }

    private func saveSoon() async {
        try? await Task.sleep(for: .milliseconds(500))
        if !Task.isCancelled { saveDraft() }
    }

    private func saveDraft() {
        guard opened, launched == nil else { return }
        let files = docs
        keeper.save(draft) { name in files.lazy.compactMap { $0.file(name) }.first }
    }

    private func startOver() {
        let old = (title: title, text: text, docs: docs)
        keeper.restart()
        title = ""; text = ""; docs = []; quote = nil; quoteID = nil; error = nil; filesLost = false
        UndoCenter.shared.deleted("Файлы и список убраны".tr) {
            title = old.title; text = old.text; docs = old.docs
        }
    }

    // MARK: Анкета

    @ViewBuilder private var form: some View {
        if filesLost {
            Label("Загрузите файлы ещё раз. Прочитанные листы второй раз не считаем.", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        documentsBlock
        workListCard
        VStack(spacing: 0) {
            NavigationLink { DocDecoderView() } label: {
                MaketActionRowLabel(symbol: "character.book.closed", title: "Непонятные сокращения", detail: "ГКЛ, ППС, п.м. — переведём на простой язык", separator: true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            PriceCityRow(plain: true).padding(.vertical, 10)
        }
        .padding(.horizontal, 14).padding(.vertical, 2).softCard()
        if hasInput {
            VStack(alignment: .leading, spacing: 10) {
                Text("Как назвать смету").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                TextField("Например: дом 10×12", text: $title).padding(14).fieldSurface(14)
            }
            .padding(16).softCard()
        }
        proCard
        if let quote, quoteID != nil { quoteCard(quote) }
        if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
        if hasInput { Button("Начать заново") { startOver() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).frame(minHeight: 44) }
    }

    /// Место для файлов: пунктир и папка. Документы — строками под ним, у каждого видно, чем его посчитали.
    @ViewBuilder private var documentsBlock: some View {
        Button { Haptics.tap(); importing = true } label: {
            VStack(spacing: 6) {
                if reading { ProgressView().controlSize(.large).frame(height: 38) } else {
                    Image(systemName: "folder").maketFont(30, .regular, relativeTo: .title).foregroundStyle(Theme.accent).frame(height: 38).accessibilityHidden(true)
                }
                Text(reading ? "Читаем файлы…" : docs.isEmpty ? "Добавить файлы" : "Добавить ещё").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if docs.isEmpty { Text("чертёж, задание, Excel, фото листа").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center) }
            }
            .padding(.vertical, docs.isEmpty ? 26 : 14).padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [7, 6]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(reading)
        MaketButtonRow {
            if Self.hasCamera { MaketButton(title: "Снять лист", icon: "camera", primary: false) { shoot() } }
            PhotosPicker(selection: $photos, maxSelectionCount: 20, matching: .images) { MaketButtonFace(title: "Из галереи", icon: "photo.on.rectangle", kind: .second, wide: false) }
                .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        if !docs.isEmpty {
            VStack(spacing: 10) { ForEach(rows: $docs) { $doc in documentRow($doc) } }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(format: "Листов: %lld из %lld. У каждого документа проверьте вид — его читают по‑своему.".tr, pages, DocAttachment.maxPages))
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                MaketInfoButton("Что такое АР, КР и ТЗ", text: docTermsText)
            }
        }
    }

    private var reading: Bool { busy && launched == nil && quote == nil }

    private func documentRow(_ doc: Binding<DocAttachment>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Group {
                    if let preview = doc.wrappedValue.preview { Image(uiImage: preview).resizable().scaledToFill() }
                    else { GradientIconTile("doc.text.fill", size: 48) }
                }
                .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(doc.wrappedValue.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(doc.wrappedValue.summary.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    let gone = doc.wrappedValue
                    let index = docs.firstIndex { $0.id == gone.id } ?? 0
                    docs.removeAll { $0.id == gone.id }
                    UndoCenter.shared.deleted("Документ убран".tr) { docs.insert(gone, at: min(index, docs.count)) }
                } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(Text(String(format: "Убрать: %@".tr, doc.wrappedValue.name)))
            }
            HStack(spacing: 8) {
                Text("Что это").font(.subheadline).foregroundStyle(Theme.muted)
                Picker("Что это", selection: doc.kind) { ForEach(DocKind.allCases) { Text($0.title.tr).tag($0) } }
                    .labelsHidden().tint(Theme.accent)
            }
            // Что ИИ в нём прочитает, что пропустить и где ловушки — без сети.
            DocReadingCard(doc: doc)
        }
        .padding(14).softCard()
        .transition(.opacity)
    }

    private var workListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(docs.isEmpty ? "Или напишите словами" : "Добавить словами", inCard: true)
            Text(docs.isEmpty ? "Нет документов — перечислите, что нужно сделать." : "То, чего нет в документах: вывоз мусора, сроки, особые условия.").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $text)
                .frame(minHeight: docs.isEmpty ? 120 : 72).scrollContentBackground(.hidden).foregroundStyle(Theme.ink)
                .padding(8).fieldSurface(14)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(docs.isEmpty ? "Например: дом 10×12 из газобетона, ленточный фундамент, крыша из металлочерепицы…" : "Можно оставить пустым")
                            .font(.body).foregroundStyle(Theme.faint).padding(16).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(Text("Список работ"))
        }
        .padding(16).softCard()
    }

    private var proCard: some View {
        DisclosureGroup(isExpanded: $proOpen) {
            VStack(alignment: .leading, spacing: 12) {
                SmetaTaxRow(tax: tax) { tax = $0 }
                Toggle("Доставка — % от материалов", isOn: $deliveryPercent.animation())
                if deliveryPercent {
                    Stepper(String(format: "Доставка материалов: %lld %%".tr, Int(delivery)), value: $delivery, in: 0...15)
                } else {
                    Text("Технику считаем по аренде, доставку — рейсами по закупке. Доставка из ваших документов второй раз не прибавится.")
                        .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Stepper(String(format: "Непредвиденные: %lld %%".tr, Int(contingency)), value: $contingency, in: 0...20)
            }
            .font(.subheadline).foregroundStyle(Theme.ink).padding(.top, 10)
        } label: { SmetaFoldLabel(symbol: "percent", title: "Для сметчика — можно не трогать", detail: "налоги, доставка, запас") }
            .disclosureCard()
    }

    /// Всё, от чего зависит цена на сервере (документы, текст, город и настройки сметы).
    private var quoteInputs: String {
        let files = docs.map { "\($0.id)\($0.kind.rawValue)" }.joined(separator: ",")
        let numbers = "\(deliveryPercent)|\(delivery)|\(contingency)"
        return [files, text, title, store.priceCity.city, tax.rawValue, numbers].joined(separator: "|")
    }

    // MARK: Цена и запуск

    /// Что нашли в документах: позиции, листы с объёмами и без, время.
    private func quoteCard(_ q: DocEstimateQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(format: "Нашли позиций: %lld".tr, q.positions)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            if q.pages > 0 { quoteLine(String(format: "Листов с объёмами: %lld из %lld".tr, q.usefulPages, q.pages)) }
            if q.skippedPages > 0 { quoteLine(String(format: "Листов без объёмов: %lld — их не читаем, это бесплатно".tr, q.skippedPages)) }
            if q.resume { quoteLine("Объёмы уже посчитаны в прошлый раз — осталось посчитать цены.".tr) }
            if q.minutes > 0 { quoteLine(String(format: "Займёт около %lld мин. Можно свернуть приложение — пришлём уведомление.".tr, q.minutes)) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .transition(.opacity)
    }

    private func quoteLine(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// Сколько спишется: пакет смет, пакет и доплата или «около N, не больше M».
    private func priceText(_ q: DocEstimateQuote) -> String? {
        guard billing.me?.enabled != false else { return nil }
        if let extra = q.packCredits {
            return extra == 0 ? "Из вашего пакета смет".tr : String(format: "Из пакета смет и ещё %@".tr, CreditsText.count(extra))
        }
        guard q.credits > 0 else { return nil }
        return String(format: "Около %@, не больше %@. Лишнее вернётся.".tr, CreditsText.count(q.credits), CreditsText.count(q.maxCredits))
    }

    @ViewBuilder private var bar: some View {
        VStack(spacing: 8) {
            if counting {
                HStack(spacing: 10) { ProgressView(); Text("Считаем позиции в документах…").font(.subheadline).foregroundStyle(Theme.muted) }.frame(minHeight: 44)
            } else if let quote, quoteID != nil {
                if let price = priceText(quote) { Text(price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center) }
                if needsTopUp { PlaceLink(place: .credits) { MaketButtonFace(title: "Пополнить", icon: "plus.circle", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98)) }
                PrimaryButton(title: busy ? "Запускаем…" : "Сделать смету", icon: "sparkles") { Task { await confirm() } }.disabled(busy)
            } else {
                Text("Сначала посчитаем позиции и покажем цену — это бесплатно").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                PrimaryButton(title: "Посчитать", icon: "function") { Task { await count() } }.maketDisabled(busy ? "Читаем файлы…" : problem, dims: false)
                if hasInput, store.priceCity.searchBlock != nil {
                    PlaceLink(place: .city) { Text("Выбрать город").font(.subheadline.weight(.semibold)).maketWordLink() }.frame(minHeight: 44)
                }
            }
        }
    }

    /// Запустили: ход здесь же, готовая — одной кнопкой.
    @ViewBuilder private func launchedCard(_ id: String) -> some View {
        if let running = center.running.first(where: { $0.id == id }) {
            DocEstimateProgressCard(job: running)
        } else if center.saved.contains(where: { $0.id == id }) {
            MaketEmptyState(clip: "smeta", title: "Смета готова", text: "Она уже в «Моих сметах».")
            PlaceLink(place: .savedEstimate(id)) { MaketButtonFace(title: "Открыть смету", icon: "doc.text") }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
        PlaceLink(place: .estimate) { MaketButtonFace(title: "Мои сметы", icon: "tray.full", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98))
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

    private static let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)

    private static var tooMany: String { String(format: "Больше %lld листов за раз не прочитать — уберите лишние.".tr, DocAttachment.maxPages) }

    /// Бумажный чертёж — прямо с объекта, лист за листом.
    private func shoot() {
        if pages >= DocAttachment.maxPages {
            error = Self.tooMany
        } else if MaketCamera.blocked {
            error = "Камера выключена. Разрешите её в «Настройках» iPhone или возьмите фото из галереи."
        } else {
            error = nil
            camera = true
        }
    }

    private func addShot(_ image: UIImage) async {
        busy = true; defer { busy = false }
        await addSheet(image, kind: docs.last?.kind ?? .ar)
    }

    /// Уменьшение фото — вне главного потока.
    private func addSheet(_ image: UIImage, kind: DocKind) async {
        let name = String(format: "Фото листа %lld".tr, docs.count + 1)
        let parsed = await Task.detached(priority: .userInitiated) { DocAttachment.fromImage(image, name: name, kind: kind) }.value
        if let parsed { docs.append(parsed) } else { error = "Фото не открылось. Снимите лист ещё раз." }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        busy = true; defer { busy = false; photos = [] }
        for (index, item) in items.enumerated() {
            guard pages < DocAttachment.maxPages else { error = Self.tooMany; return }
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                error = "Фото не открылось. Снимите лист ещё раз."
                continue
            }
            await addSheet(image, kind: index == 0 ? .ar : (docs.last?.kind ?? .ar))
        }
    }

    /// Настройки сметы. Старый сервер понимает только `vat` (22 % сверху); новый — `taxMode`.
    private var options: DocEstimateResult.Options {
        .init(vat: tax == .vatOnTop, vatPct: tax.rate > 0 ? tax.rate : 22, deliveryPct: deliveryPercent ? delivery : 0,
              contingencyPct: contingency, deliveryMode: deliveryPercent ? "percent" : "lines", taxMode: tax.serverValue)
    }

    /// «Посчитать»: сервер считает позиции и цену — ничего не списано. Старый сервер цены до запуска не знает и сразу
    /// запускает смету.
    private func count() async {
        counting = true; error = nil; needsTopUp = false
        defer { counting = false }
        let asked = quoteInputs
        do {
            let answer = try await DocEstimateCenter.shared.quote(title: title.trimmingCharacters(in: .whitespaces), city: store.priceCity.city, text: text, docs: docs, options: options)
            switch answer {
            case .quoted(let id, let found):
                // Пока считали, документы или настройки поменяли: цена — уже не для них.
                guard asked == quoteInputs else { error = "Вы поменяли документы или настройки. Посчитайте ещё раз — это бесплатно."; return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { quote = found; quoteID = id }
                // Номер — в черновик сразу, до «Сделать смету»: по нему смета найдёт свои документы.
                saveDraft()
                Haptics.tap()
            case .started(let id):
                ProposalProfileStore.shared.profile.taxMode = tax
                keeper.launched()
                Haptics.success()
                launched = id
            }
        } catch {
            self.error = error.localizedDescription
            HelperCenter.shared.noted(error, action: "Посчитать позиции в документах")
        }
    }

    /// «Сделать смету»: списывается оценка (итог — по факту, не больше потолка), смета считается в фоне.
    private func confirm() async {
        guard let quoteID, let agreed = quote?.agreed else { return }
        busy = true; error = nil; needsTopUp = false
        defer { busy = false }
        do {
            try await DocEstimateCenter.shared.confirm(quoteID, title: title.trimmingCharacters(in: .whitespaces), options: options,
                                                       hasDocs: !docs.isEmpty, agreed: agreed)
            ProposalProfileStore.shared.profile.taxMode = tax
            keeper.launched()
            Haptics.success()
            Task { await billing.refresh() }
            withAnimation(.snappy) { launched = quoteID }
        } catch let need as AIPayNeeded {
            // Цена стала выше показанной: ничего не списано. На экране — новая, согласие — вторым нажатием «Сделать смету».
            withAnimation(.snappy) { quote?.reprice(need.price) }
            billing.setBalance(need.balance)
            self.error = need.localizedDescription
            Haptics.warning()
        } catch let failure as DocEstimateError {
            self.error = failure.localizedDescription
            if failure.needsTopUp {
                // Не хватает кредитов: ничего не списано, оценка остаётся — пополнить и нажать ещё раз.
                needsTopUp = true
                Task { await billing.refresh() }
            } else {
                // Оценка устарела или сервер её потерял — посчитать заново.
                quote = nil; self.quoteID = nil
                HelperCenter.shared.noted(failure, action: "Запустить смету по документам")
            }
        } catch let declined as AIConsentDeclined {
            // «Не сейчас» в окне согласия: смета не запущена, ничего не списано, оценка остаётся.
            self.error = declined.localizedDescription
        } catch {
            // Ответ не дошёл (обрыв связи): сервер мог уже запустить смету. Номер задания запомнен, оценка остаётся —
            // повторное нажатие второй раз не спишет, а запущенная смета появится в «Считается».
            self.error = "Нет ответа от сервера. Проверьте интернет и нажмите «Сделать смету» ещё раз — второй раз не спишем."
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
    /// Номер сохранённой сметы: с ней сравнят смету мастера.
    var key: String? = nil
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
                NavigationLink { QuoteCheckView(against: key) } label: {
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
                Text("Позвать").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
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

    /// Прочитанные сметы: файлы большие, при каждой перерисовке их не открываем.
    @State private var first: DocEstimateResult?
    @State private var second: DocEstimateResult?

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
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    picker("Было", selection: $firstID)
                    Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 16)
                    picker("Стало", selection: $secondID)
                }
                .softCard()
                if firstID == secondID {
                    InfoNote(text: "Выберите две разные сметы.")
                } else if let a = first, let b = second {
                    summary(a, b)
                    sections(a, b)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .maketPinned { bar }
        .screenBackground()
        .pageTitle("Сравнение смет")
        .helperScreen("Сравнение смет")
        .onAppear {
            guard firstID.isEmpty, center.saved.count >= 2 else { return }
            // По умолчанию: предыдущая → последняя.
            firstID = center.saved[1].id
            secondID = center.saved[0].id
        }
        .onChange(of: firstID) { _, id in first = center.chosenResult(id) }
        .onChange(of: secondID) { _, id in second = center.chosenResult(id) }
    }

    @ViewBuilder private var bar: some View {
        if firstID != secondID, let a = first, let b = second {
            ShareLink(item: report(a, b)) { MaketButtonFace(title: "Отправить сравнение", icon: "paperplane.fill") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func picker(_ title: String, selection: Binding<String>) -> some View {
        HStack {
            Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            Picker(title.tr, selection: selection) {
                ForEach(center.saved) { item in
                    Text(item.title.tr + " · " + item.date.formatted(date: .abbreviated, time: .omitted)).tag(item.id)
                }
            }
            .labelsHidden().tint(Theme.accent)
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
    }

    /// «+184 000 ₽ (+12 %)» — главное; ниже — было и стало.
    private func summary(_ a: DocEstimateResult, _ b: DocEstimateResult) -> some View {
        let old = a.totals.typical.total, new = b.totals.typical.total
        return VStack(alignment: .leading, spacing: 8) {
            deltaLabel(new - old, base: old).maketFont(30, .semibold, relativeTo: .title, digits: true).minimumScaleFactor(0.7)
            Text(String(format: "Было %@".tr, MoneyText.full(old))).font(.body).foregroundStyle(Theme.muted)
            Text(String(format: "Стало %@".tr, MoneyText.full(new))).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    private func sections(_ a: DocEstimateResult, _ b: DocEstimateResult) -> some View {
        let list = rows(a, b)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.id.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(note(row)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    deltaLabel(row.delta, base: row.old ?? 0).font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                if index < list.count - 1 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 16) }
            }
        }
        .softCard()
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
    }

    private func report(_ a: DocEstimateResult, _ b: DocEstimateResult) -> String {
        var out = ["\("Сравнение смет".tr): «\(a.title)» → «\(b.title)»"]
        let old = a.totals.typical.total, new = b.totals.typical.total
        out.append("\("Итог".tr): \(CalculationEngine.money(old)) → \(CalculationEngine.money(new)) (\(new >= old ? "+" : "−")\(CalculationEngine.money(abs(new - old))))")
        for row in rows(a, b) where abs(row.delta) >= 1 {
            out.append("• \(row.id.tr): \(row.delta > 0 ? "+" : "−")\(CalculationEngine.money(abs(row.delta)))")
        }
        return out.joined(separator: "\n")
    }
}
