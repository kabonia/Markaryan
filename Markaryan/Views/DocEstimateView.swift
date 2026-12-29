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
            if job.isWaiting == true { MaketButton(title: "Открыть", icon: "arrow.clockwise", primary: false) { center.askAgain(job.id) } } else {
                NavigationLink { DocEstimateNewView(job: job.id) } label: { MaketButtonFace(title: "Повторить", icon: "arrow.clockwise", kind: .second, wide: false) }
            }
            MaketButton(title: "Убрать", icon: "xmark", primary: false) { center.deleteWithUndo(job.id) }
        }
    }
}

// MARK: - «По документам»: новая смета

/// Файл → задание голосом → «Вижу в файле… Сделаю так…» и цена (бесплатно) → «Начать расчёт». Файла нет — работы словами.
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
    @State private var gallery = false
    @State private var busy = false
    @State private var error: String?
    /// «Считаем позиции…»: документы на сервере, он считает позиции и цену (ничего не списано).
    @State private var counting = false
    /// Цена перед запуском и номер задания, которое её ждёт.
    @State private var quote: DocEstimateQuote?
    @State private var quoteID: String?
    /// Что увидели в файле и как поняли задание; поменяли файл или слова — спрашиваем заново.
    @State private var brief: DocBrief?
    /// Задание: голосом или словами, здесь или Нике.
    @StateObject private var task = AITask()
    /// Последняя оценка и для каких файлов она: поменяли только слова — файлы второй раз не шлём.
    @State private var known: (id: String, files: String)?
    /// Ответы на два вопроса: вопрос → какой ответ нажали.
    @State private var picked: [String: Int] = [:]
    /// Ответы, с которыми уже читаем: дописаны к заданию.
    @State private var replies = ""
    /// Ответили — перечитываем с ответами: карточка «Вижу в файле» при этом не пропадает.
    @State private var rereading = false
    /// Для какого города прочитали.
    @State private var askedCity: String?
    /// Пока читали, задание поменяли: прочитать ещё раз.
    @State private var again = false
    /// Начать просили Нику: как поняла и цену говорит она.
    @State private var byVoice = false
    /// Не хватает кредитов: цена остаётся, рядом — «Пополнить».
    @State private var needsTopUp = false
    @State private var proOpen = false
    @State private var worksOpen = false
    /// Черновик прочитан: до этого не пишем.
    @State private var opened = false
    /// Файлы прошлой сметы не нашлись.
    @State private var filesLost = false
    @State private var launched: String?
    #if DEBUG
    /// Снимки экрана: файл, задание и ответ — без сервера и без черновика.
    struct Demo {
        var docs: [DocAttachment]
        var wish = ""
        var brief: DocBrief?
        var quote: DocEstimateQuote?
    }
    var demo: Demo?
    #endif

    #if DEBUG
    init(demo: Demo) {
        self.init()
        self.demo = demo
    }
    #endif

    init(job: String? = nil) {
        self.job = job
        _keeper = State(initialValue: DocDraftKeeper(job: job, base: UserDataPaths.base))
    }

    private var pages: Int { docs.reduce(0) { $0 + $1.pages.count } }
    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasInput: Bool { !docs.isEmpty || words.count > 10 }
    private var problem: String? {
        if reading { return "Читаем файлы…" }
        if !hasInput { return "Загрузите документ или опишите работы словами" }
        // Прочитать файл и ответить, как поняли, можно и без города — он нужен ценам. Старый сервер сразу считает смету.
        return billing.me?.smetaHearsWish == true ? nil : store.priceCity.searchBlock
    }
    /// Почему расчёт ещё не начать.
    private var startProblem: String? { quote == nil ? problem : store.priceCity.searchBlock }

    var body: some View {
        let _ = task.now("Смета по документам".tr, price: voicePrice, blocked: launched == nil ? startProblem : nil, running: busy || counting || launched != nil) { startByVoice() }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let launched { launchedCard(launched) } else { form }
                }
                .padding(20)
                .readableWidth()
                .id(Self.top)
            }
            .scrollDismissesKeyboard(.interactively)
            // Ответ пришёл — он сразу перед глазами, под файлом.
            .onChange(of: brief) { _, now in if now != nil { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(Self.top, anchor: .top) } } }
        }
        .maketPinned { if launched == nil { bar } }
        .screenBackground()
        .pageTitle("Смета по документам").featureIntro(.docEstimate)
        .helperScreen(Self.screen, details: seen)
        .aiTask(task)
        .showsResult(launched.map { ResultAddress(.estimate, id: $0) })
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: docs.count)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await add(urls) } }
        }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .photosPicker(isPresented: $gallery, selection: $photos, maxSelectionCount: 20, matching: .images)
        .onChange(of: shot) { _, image in if let image { shot = nil; Task { await addShot(image) } } }
        .onChange(of: photos) { _, items in Task { await addPhotos(items) } }
        // Цена — для этих документов и настроек: что‑то поменяли — посчитать заново.
        .onChange(of: quoteInputs) { _, _ in
            let read = quote != nil
            quote = nil; quoteID = nil; needsTopUp = false
            if !rereading { brief = nil }
            // Прочитали раньше, чем выбрали город: цены теперь по нему, файлы второй раз не шлём.
            if read, let askedCity, askedCity != store.priceCity.city, problem == nil { Task { await count() } }
        }
        .task(id: draftKey) { await saveSoon() }
        .onAppear(perform: openDraft)
        .onDisappear { saveDraft() }
        // Баланс ещё не загружен (нет сети при запуске) — пробуем снова: цена не должна выглядеть бесплатной.
        .task { if billing.me == nil { await billing.refresh() } }
    }

    private static let screen = "Смета по документам"
    private static let top = "top"

    /// Для Ники: что на экране, живьём.
    private var seen: String {
        var lines = ["Документов: \(docs.count), листов: \(pages)."]
        lines += docs.map { "«\($0.name)» — \($0.kind.title), \($0.summary)" }
        if !words.isEmpty { lines.append("Работы словами: " + words) }
        lines.append("Город цен: " + store.priceCity.city)
        if let brief { lines.append("Прочитано, расчёт ещё не начат. " + brief.spoken + (brief.questions.isEmpty ? "" : " Уточнить: " + brief.questions.joined(separator: " "))) }
        if let quote { lines.append("Позиций: \(quote.positions). " + (priceText(quote) ?? "")) }
        if launched != nil { lines.append("Расчёт идёт.") }
        return lines.joined(separator: "\n")
    }

    // MARK: Черновик

    private func openDraft() {
        guard !opened else { return }
        #if DEBUG
        if let demo {
            docs = demo.docs
            docs.forEach(show)
            task.wish = demo.wish
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                brief = demo.brief
                quote = demo.quote
                quoteID = demo.quote == nil ? nil : "demo"
            }
            return
        }
        #endif
        if let job, title.isEmpty, let old = center.running.first(where: { $0.id == job })?.title, old != "Смета" { title = old }
        keeper.open({ draft, folder in (draft, draft.docs.compactMap { DocAttachment($0, folder: folder)?.read(sorts: false) }.filter { !$0.isBlank }) }) { restored in
            defer { opened = true }
            guard let (draft, files) = restored else { filesLost = job != nil; return }
            // Человек мог успеть что‑то добавить, пока черновик читался: его файлы — после прежних, а не вместо.
            docs = files + docs
            files.forEach(show)
            if title.isEmpty { title = draft.title }
            if text.isEmpty { text = draft.text }
            if task.wish.isEmpty { task.wish = draft.wish }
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
        draft.wish = wish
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

    /// «Отменить» успеют нажать и с другого экрана: прежние файлы — и на экран, и на диск.
    private func putBack(_ before: DocDraft, _ files: [DocAttachment], _ change: @escaping () -> Void) -> () -> Void {
        { [keeper] in
            change()
            keeper.save(before) { name in files.lazy.compactMap { $0.file(name) }.first }
        }
    }

    private func startOver() {
        let old = (title: title, text: text, docs: docs, wish: task.wish), before = draft
        keeper.restart()
        docs.forEach { NikaEyes.shared.forget($0.id) }
        replies = ""; picked = [:]
        title = ""; text = ""; docs = []; task.wish = ""; quote = nil; quoteID = nil; brief = nil; error = nil; filesLost = false
        UndoCenter.shared.offer("Файлы и список убраны", undo: putBack(before, old.docs) {
            title = old.title; text = old.text; docs = old.docs; task.wish = old.wish
            old.docs.forEach(show)
        })
    }

    // MARK: Анкета

    @ViewBuilder private var form: some View {
        if filesLost {
            Label("Загрузите файлы ещё раз. Прочитанные листы второй раз не считаем.", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        if docs.isEmpty {
            documentsBlock
            workListCard
        } else {
            sheets
            if let brief { briefCard(brief) }
            if let brief, !asks(brief).isEmpty { asksCard(asks(brief)) }
            taskCard
            if let quote, quoteID != nil { quoteCard(quote) }
            addMore
        }
        PriceCityRow()
        proCard
        if hasInput { Button("Начать заново") { startOver() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).frame(minHeight: 44) }
    }

    /// Место для файлов: пунктир и папка.
    @ViewBuilder private var documentsBlock: some View {
        Button { Haptics.tap(); importing = true } label: {
            VStack(spacing: 6) {
                if reading { ProgressView().controlSize(.large).frame(height: 38) } else {
                    Image(systemName: "folder").maketFont(30, .regular, relativeTo: .title).foregroundStyle(Theme.accent).frame(height: 38).accessibilityHidden(true)
                }
                Text(reading ? "Читаем файлы…" : "Добавить файлы").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("чертежи, таблицы, фото, голосовое, архив — всё сразу").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .padding(.vertical, 26).padding(.horizontal, 16)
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
            MaketButton(title: "Из галереи", icon: "photo.on.rectangle", primary: false) { gallery = true }
        }
    }

    /// Загруженное — крупно, пока ждём слов; ответили, как поняли, — строкой, чтобы ответ был рядом.
    @ViewBuilder private var sheets: some View {
        let large = brief == nil
        if large, docs.count > 1 {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(docs) { doc in
                        DocSheetCard(doc: doc) { drop(doc) }.containerRelativeFrame(.horizontal) { width, _ in max(220, (width - 40) * 0.82) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).scrollClipDisabled()
        } else {
            ForEach(docs) { doc in DocSheetCard(doc: doc, large: large) { drop(doc) } }
        }
    }

    private func drop(_ gone: DocAttachment) {
        let index = docs.firstIndex { $0.id == gone.id } ?? 0, before = draft, files = docs
        docs.removeAll { $0.id == gone.id }
        NikaEyes.shared.forget(gone.id)
        UndoCenter.shared.offer("Документ убран", undo: putBack(before, files) {
            var gone = gone
            gone.name = DocDraft.free(gone.name, among: docs.map(\.name))
            docs.insert(gone, at: min(index, docs.count))
            show(gone)
        })
    }

    /// Ещё файл, лист камерой или фото — одной кнопкой.
    private var addMore: some View {
        Menu {
            Button { importing = true } label: { Label("Файл", systemImage: "folder") }
            if Self.hasCamera { Button { shoot() } label: { Label("Снять лист", systemImage: "camera") } }
            Button { gallery = true } label: { Label("Из галереи", systemImage: "photo.on.rectangle") }
        } label: {
            MaketButtonFace(title: reading ? "Читаем файлы…" : "Добавить ещё", icon: "plus", kind: .second)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(reading)
    }

    private var reading: Bool { busy && launched == nil && quote == nil }

    /// Вид определяется сам; поменять его и посмотреть, что ИИ прочитает и где ловушки, можно здесь.
    private func kindRow(_ doc: Binding<DocAttachment>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(doc.wrappedValue.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            HStack(spacing: 8) {
                Text("Что это").font(.subheadline).foregroundStyle(Theme.muted)
                Picker("Что это", selection: doc.kind) { ForEach(DocKind.allCases) { Text($0.title.tr).tag($0) } }
                    .labelsHidden().tint(Theme.accent)
                Spacer(minLength: 0)
                MaketInfoButton("Что такое АР, КР и ТЗ", text: docTermsText)
            }
            DocReadingCard(doc: doc)
        }
    }

    // MARK: Задание

    /// Файл уже видно — теперь слова человека; дальше начинаем с ними.
    @ViewBuilder private var taskCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AITaskCard(task: task, title: brief == nil ? "Скажите, что сделать" : "Поправить", note: "голосом или текстом", example: "Например: посчитай только материалы, кухню не трогай", large: true,
                       ready: brief == nil ? ["Посчитай всё", "Только материалы", "Только работы"] : [], asks: brief.map { asks($0).map { $0.question.tr } } ?? []) { heard() }
            DisclosureGroup(isExpanded: $worksOpen) {
                workField.padding(.top, 10)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добавить работы, которых нет в файле").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if !worksOpen, !words.isEmpty { Text(verbatim: words).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            .tint(Theme.ink)
        }
        .padding(14).softCard()
    }

    /// Задание сказано — сразу читаем файл и отвечаем, как поняли: это бесплатно. Расчёт — только по кнопке.
    private func heard() {
        guard problem == nil else { return }
        Task { await count() }
    }

    /// «Вижу в файле…», «Сделаю так…» — до оплаты; не так — поправить голосом.
    private func briefCard(_ brief: DocBrief) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !brief.seen.isEmpty {
                Label("Вижу в файле", systemImage: "eye").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                Text(verbatim: brief.seen).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if !brief.plan.isEmpty {
                Text("Сделаю так").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ForEach(brief.plan, id: \.self) { briefLine($0, "checkmark", Theme.success) }
            }
            ForEach(brief.cannot, id: \.self) { briefLine($0, "exclamationmark.triangle", Theme.warning) }
            if !replies.isEmpty { briefLine(replies, "checkmark.circle", Theme.success) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .transition(.opacity)
    }

    // MARK: Два вопроса

    /// Задание вместе с ответами — таким оно уходит на сервер.
    private var wish: String { [task.words, replies].filter { !$0.isEmpty }.joined(separator: ". ") }

    /// Что спросить: вопросы ИИ и главное, о чём человек ещё не сказал. Ответили — второй раз не спрашиваем.
    private func asks(_ brief: DocBrief) -> [DocAsk] {
        guard replies.isEmpty, !picked.keys.contains("done") else { return [] }
        return DocAsk.list(questions: brief.questions, answers: brief.answers, wish: task.words)
    }

    private func asksCard(_ list: [DocAsk]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(list.count == 1 ? "Один вопрос, и считаю" : "Два вопроса, и считаю").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            ForEach(list) { ask in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: ask.question.tr).font(.headline.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if ask.answers.isEmpty {
                        Text("Ответьте голосом или текстом ниже.").font(.subheadline).foregroundStyle(Theme.muted)
                    } else {
                        FlowLayout(spacing: 8) {
                            ForEach(Array(ask.answers.enumerated()), id: \.offset) { index, answer in
                                GlassChip(answer.title, selected: picked[ask.id] == index) { reply(to: ask, index, of: list) }
                            }
                        }
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .transition(.opacity)
    }

    /// Ответили на всё — читаем ещё раз уже с ответами (бесплатно). Ответы ничего не меняют — можно сразу считать.
    private func reply(to ask: DocAsk, _ index: Int, of list: [DocAsk]) {
        withAnimation(.snappy) { picked[ask.id] = index }
        guard DocAsk.isDone(list, picked) else { return }
        let words = DocAsk.words(list, picked) { $0.tr }
        picked["done"] = 0
        guard !words.isEmpty else { return }
        rereading = true
        replies = words
        Task { await count(); rereading = false }
    }

    private func briefLine(_ text: String, _ symbol: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(color).frame(width: 20).accessibilityHidden(true)
            Text(verbatim: text).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Через Нику

    /// Документ на экране — Ника видит его содержимое.
    private func show(_ doc: DocAttachment) {
        NikaEyes.shared.saw(file: doc.name, note: doc.summary, text: doc.words, picture: doc.preview, id: doc.id, screen: Self.screen)
    }

    /// Сначала читаем бесплатно; прочитали — цена сметы.
    private var voicePrice: AIPrice? {
        guard let quote, quoteID != nil else { return .free }
        if billing.me?.enabled == false { return .free }
        return quote.packCredits == 0 ? .pack(after: 0) : .credits(quote.agreed, .upTo)
    }

    private func startByVoice() -> AssistantOutcome {
        guard quote != nil, quoteID != nil else {
            byVoice = true
            Task { await count() }
            return AssistantScreenText.done("Читаю файл и разбираю задание".tr, detail: task.words.isEmpty ? nil : task.words)
        }
        Task { await confirm() }
        return AssistantScreenText.done("Начинаю расчёт".tr)
    }

    private var workListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeader("Или расскажите словами", inCard: true)
                    Text("Нет файла — скажите или напишите, что нужно сделать.").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DictateButton(text: $text)
            }
            workField
        }
        .padding(16).softCard()
    }

    private var workField: some View {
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

    private var proCard: some View {
        DisclosureGroup(isExpanded: $proOpen) {
            VStack(alignment: .leading, spacing: 12) {
                if !docs.isEmpty { ForEach(rows: $docs) { $doc in kindRow($doc) } }
                Text("Как назвать смету").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                TextField("Например: дом 10×12", text: $title).padding(14).fieldSurface(14)
                SmetaTaxRow(tax: tax) { tax = $0 }
                Toggle("Доставка — % от материалов", isOn: $deliveryPercent.animation())
                if deliveryPercent {
                    Stepper(String(format: "Доставка материалов: %lld %%".tr, Int(delivery)), value: $delivery, in: 0...15)
                } else {
                    Text("Технику считаем по аренде, доставку — рейсами по закупке. Доставка из ваших документов второй раз не прибавится.")
                        .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Stepper(String(format: "Непредвиденные: %lld %%".tr, Int(contingency)), value: $contingency, in: 0...20)
                NavigationLink { DocDecoderView() } label: {
                    MaketActionRowLabel(symbol: "character.book.closed", title: "Непонятные сокращения", detail: "ГКЛ, ППС, п.м. — переведём на простой язык", separator: false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .font(.subheadline).foregroundStyle(Theme.ink).padding(.top, 10)
        } label: { SmetaFoldLabel(symbol: "percent", title: "Название и налоги — можно не трогать", detail: "доставка, запас, сокращения") }
            .disclosureCard()
    }

    /// Всё, от чего зависит цена на сервере (документы, текст, город и настройки сметы).
    private var quoteInputs: String {
        let numbers = "\(deliveryPercent)|\(delivery)|\(contingency)"
        return [filesKey, wish, title, store.priceCity.city, tax.rawValue, numbers].joined(separator: "|")
    }

    /// Файлы и список работ: пока они те же, сервер помнит их сам.
    private var filesKey: String { docs.map { "\($0.id)\($0.kind.rawValue)" }.joined(separator: ",") + "|" + text }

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
            if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
            if counting {
                HStack(spacing: 10) { ProgressView(); Text(docs.isEmpty ? "Считаем позиции…" : "Читаем файл и разбираем задание…").font(.subheadline).foregroundStyle(Theme.muted) }.frame(minHeight: 44)
            } else if let quote, quoteID != nil {
                if let price = priceText(quote) { Text(price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center) }
                if needsTopUp { PlaceLink(place: .credits) { MaketButtonFace(title: "Пополнить", icon: "plus.circle", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98)) }
                PrimaryButton(title: busy ? "Запускаем…" : "Начать расчёт", icon: "sparkles") { Task { await confirm() } }.maketDisabled(busy ? "Запускаем…" : startProblem, dims: false)
                cityLink
            } else {
                Text(docs.isEmpty ? "Сначала посчитаем позиции и покажем цену — это бесплатно" : "Сначала прочитаем файл и скажем, как поняли, — это бесплатно").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                PrimaryButton(title: docs.isEmpty ? "Посчитать" : "Прочитать файл", icon: docs.isEmpty ? "function" : "eye") { Task { await count() } }.maketDisabled(busy ? "Читаем файлы…" : problem, dims: false)
                if hasInput, problem != nil { cityLink }
            }
        }
    }

    @ViewBuilder private var cityLink: some View {
        if store.priceCity.searchBlock != nil {
            PlaceLink(place: .city) { Text("Выбрать город").font(.subheadline.weight(.semibold)).maketWordLink() }.frame(minHeight: 44)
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

    /// Что вышло из выбранных файлов: чего не прочитали и почему, что сказано в голосовых.
    private struct Taken {
        var refused: [String] = []
        var said: [String] = []
        mutating func refuse(_ why: String) { if !refused.contains(why) { refused.append(why) } }
    }

    private func add(_ urls: [URL]) async {
        busy = true; defer { busy = false }
        error = nil
        var taken = Taken()
        await take(urls, into: &taken)
        if !taken.said.isEmpty {
            let words = DocDraft.heard(taken.said.joined(separator: ". "), text: text, wish: task.words, hasDocs: !docs.isEmpty)
            text = words.text
            task.wish = words.wish
            Haptics.success()
        }
        if !taken.refused.isEmpty { error = taken.refused.joined(separator: "\n") }
    }

    private func take(_ urls: [URL], into taken: inout Taken) async {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if url.pathExtension.lowercased() == "zip" { await unzip(url, into: &taken) } else if AudioWords.reads(url) {
                do { taken.said.append(try await AudioWords.read(url)) } catch {
                    taken.refuse(String(format: "Голос из «%@» не разобрали. Скажите то же самое по микрофону.".tr, url.lastPathComponent))
                }
            } else if let why = await read(url) { taken.refuse(why) }
        }
    }

    /// Один файл — на экран; не прочитался — почему. Чтение и отрисовка листов — вне главного потока: большой PDF не замораживает экран.
    private func read(_ url: URL) async -> String? {
        let ext = url.pathExtension.lowercased(), type = UTType(filenameExtension: ext), name = url.deletingPathExtension().lastPathComponent
        let closed = String(format: "«%@» не открылся: он пустой, повреждён или закрыт паролем.".tr, name)
        if ext == "xls" { return String(format: "«%@» — старый формат .xls. Сохраните его в Excel как .xlsx и загрузите снова.".tr, name) }
        if ["doc", "numbers", "pages", "ods", "odt"].contains(ext) {
            return String(format: "«%@» — сохраните его как PDF, Word (.docx) или Excel (.xlsx) и загрузите снова.".tr, name)
        }
        guard !docs.isFull else { return Self.tooMany.tr }
        let kind = DocKind.guess(name)
        if type?.conforms(to: .pdf) == true {
            let room = DocAttachment.maxPages - pages, bytes = DocAttachment.maxBytes - docs.weight
            guard let doc = await Task.detached(priority: .userInitiated, operation: { DocAttachment.fromPDF(url, pageBudget: room, byteBudget: bytes) }).value else { return closed }
            return await append(doc) ? nil : closed
        }
        if type?.conforms(to: .image) == true {
            guard let image = await Task.detached(priority: .userInitiated, operation: { HouseBuildBox(value: (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))) }).value.value,
                  await addSheet(image, name: name, kind: kind) else { return String(format: "Не удалось открыть «%@».".tr, name) }
            return nil
        }
        let isTable = ext == "xlsx" || ext == "xlsm"
        guard isTable || ["docx", "rtf", "txt", "csv", "md", "json", "xml", "tsv", ""].contains(ext) || type?.conforms(to: .text) == true else {
            return String(format: "«%@» — формат не поддерживается. Подойдут PDF, Excel (.xlsx), Word (.docx), фото и текст.".tr, name)
        }
        guard let data = try? Data(contentsOf: url), data.count < 25_000_000 else { return String(format: "Не удалось открыть «%@» (файл больше 25 МБ?).".tr, name) }
        if isTable {
            guard docs.weight + data.count <= DocAttachment.maxBytes else { return Self.tooMany.tr }
            return await append(DocAttachment(name: name, kind: kind == .other ? .smeta : kind, xlsx: data)) ? nil : closed
        }
        guard let words = FileWords.words(data, ext: ["docx", "rtf"].contains(ext) ? ext : "txt") else {
            return ext == "docx" || ext == "rtf" ? closed : String(format: "«%@» не читается. Сохраните его как Excel (.xlsx) или CSV UTF‑8 и загрузите снова.".tr, name)
        }
        return await append(DocAttachment(name: name, kind: ext == "docx" && kind == .other ? .tz : kind, text: String(words.prefix(SheetText.limit)))) ? nil : closed
    }

    /// Архив с проектом: всё, что умеем читать, — отдельными документами; чего не умеем — скажем.
    private func unzip(_ url: URL, into taken: inout Taken) async {
        let name = url.lastPathComponent, word = "Файл".tr
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zip-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let unpacked = await Task.detached(priority: .userInitiated) { () -> (files: [URL], lost: [String])? in
            guard let data = try? Data(contentsOf: url), data.count < 80_000_000, let zip = try? ZipFile(data) else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var files: [URL] = [], lost = ProjectZip.skipped(zip.names).enumerated().map { ProjectZip.title($0.element, $0.offset, word: word) }
            for (index, file) in ProjectZip.files(zip.names).enumerated() {
                let title = ProjectZip.title(file, index, word: word)
                var target = folder.appendingPathComponent(title)
                // «Лист 1.pdf» бывает в каждой папке проекта.
                if FileManager.default.fileExists(atPath: target.path) { target = folder.appendingPathComponent("\(index + 1) " + title) }
                if index < DocAttachment.maxDocs, let bytes = try? zip.file(file, limit: 60_000_000), (try? bytes.write(to: target)) != nil { files.append(target) } else { lost.append(title) }
            }
            return (files, lost)
        }.value
        guard let unpacked else { taken.refuse(String(format: "Не удалось открыть «%@».".tr, name)); return }
        guard !unpacked.files.isEmpty else { taken.refuse(String(format: "В архиве «%@» нет файлов, которые мы читаем: PDF, Excel, Word, фото.".tr, name)); return }
        await take(unpacked.files, into: &taken)
        guard !unpacked.lost.isEmpty else { return }
        let some = unpacked.lost.prefix(3).joined(separator: ", ") + (unpacked.lost.count > 3 ? "…" : "")
        taken.refuse(String(format: "Из архива не прочитали файлов: %lld (%@). Подойдут PDF, Excel (.xlsx), Word (.docx), фото и текст.".tr, unpacked.lost.count, some))
    }

    /// Документ прочитали, определили вид, показали человеку и Нике. Внутри ничего нет — false.
    private func append(_ doc: DocAttachment) async -> Bool {
        var ready = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: doc.read()) }.value.value
        guard !ready.isBlank else { return false }
        ready.name = DocDraft.free(ready.name, among: docs.map(\.name))
        docs.append(ready)
        show(ready)
        return true
    }

    private static let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)

    private static let tooMany = "Больше за раз не прочитать. Уберите лишние листы или посчитайте их отдельной сметой."

    /// Бумажный чертёж — прямо с объекта, лист за листом.
    private func shoot() {
        if docs.isFull {
            error = Self.tooMany
        } else if MaketCamera.blocked {
            error = "Камера выключена. Разрешите её в «Настройках» iPhone или возьмите фото из галереи."
        } else {
            error = nil
            camera = true
        }
    }

    private static let badPhoto = "Фото не открылось. Снимите лист ещё раз."

    private func addShot(_ image: UIImage) async {
        busy = true; defer { busy = false }
        error = await addSheet(image) ? nil : Self.badPhoto
    }

    /// Фото листа: надписи читает iPhone — по ним видно, чертёж это или смета; Ника видит, что на нём.
    private func addSheet(_ image: UIImage, name: String? = nil, kind: DocKind = .other) async -> Bool {
        let taken = docs.map(\.name), name = name.map { DocDraft.free($0, among: taken) } ?? DocDraft.numbered("Фото листа %lld".tr, among: taken)
        let parsed = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<DocAttachment?> in
            var doc = DocAttachment.fromImage(image, name: name, kind: kind)
            doc?.words = PaperMarks.rows(PaperReading.pieces(image)).map(\.text).joined(separator: "\n")
            return HouseBuildBox(value: doc?.read())
        }.value.value
        guard let parsed else { return false }
        docs.append(parsed)
        NikaEyes.shared.saw(photo: image, name: parsed.name, id: parsed.id, screen: Self.screen)
        return true
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        busy = true; defer { busy = false; photos = [] }
        error = nil
        for item in items {
            guard !docs.isFull else { error = Self.tooMany; return }
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data), await addSheet(image) else { error = Self.badPhoto; continue }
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
        guard !counting else { again = true; return }
        counting = true; error = nil; needsTopUp = false
        defer {
            counting = false
            if again { again = false; Task { await count() } }
        }
        let asked = quoteInputs, files = filesKey
        askedCity = store.priceCity.city
        do {
            let answer = try await DocEstimateCenter.shared.quote(title: title.trimmingCharacters(in: .whitespaces), city: store.priceCity.city, text: text, wish: wish,
                                                                  docs: docs, options: options, from: known?.files == files ? known?.id : nil)
            switch answer {
            case .quoted(let id, let found, let understood):
                known = (id, files)
                // Пока читали, задание, документы или настройки поменяли: ответ — уже не для них, читаем ещё раз.
                guard asked == quoteInputs else { again = problem == nil; return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { quote = found; quoteID = id; brief = understood }
                // Номер — в черновик сразу, до «Сделать смету»: по нему смета найдёт свои документы.
                saveDraft()
                Haptics.tap()
                if byVoice {
                    byVoice = false
                    let price = [startProblem?.tr, priceText(found)].compactMap { $0 }.joined(separator: ". ")
                    VoiceAssistantModel.shared.askTask((understood?.spoken ?? String(format: "Нашли позиций: %lld".tr, found.positions) + ".") + " " + price, detail: price) { Task { await confirm() } }
                }
            case .started(let id):
                ProposalProfileStore.shared.profile.taxMode = tax
                keeper.launched()
                Haptics.success()
                launched = id
            }
        } catch {
            byVoice = false
            self.error = error.localizedDescription
            HelperCenter.shared.noted(error, action: "Посчитать позиции в документах")
        }
    }

    /// «Сделать смету»: списывается оценка (итог — по факту, не больше потолка), смета считается в фоне.
    private func confirm() async {
        guard let quoteID, let agreed = quote?.agreed else { return }
        if let reason = startProblem { error = reason; Haptics.warning(); return }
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
                quote = nil; self.quoteID = nil; brief = nil; known = nil
                HelperCenter.shared.noted(failure, action: "Запустить смету по документам")
            }
        } catch let declined as AIConsentDeclined {
            // «Не сейчас» в окне согласия: смета не запущена, ничего не списано, оценка остаётся.
            self.error = declined.localizedDescription
        } catch {
            // Ответ не дошёл (обрыв связи): сервер мог уже запустить смету. Номер задания запомнен, оценка остаётся —
            // повторное нажатие второй раз не спишет, а запущенная смета появится в «Считается».
            self.error = "Нет ответа от сервера. Проверьте интернет и нажмите «Начать расчёт» ещё раз — второй раз не спишем."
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
        for section in r.forMasters.sections where DocEstimateResult.isCrewSection(section.title) {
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
