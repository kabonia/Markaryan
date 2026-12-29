import SwiftUI

// MARK: - «Проверить смету мастера»
// Снимок или PDF → ИИ читает строки → сверяет цены с городом. Чтение и поиск живут в `QuoteChecks` (Core/SavedResults+App.swift):
// ушли с экрана — допишется само и лежит в «Прошлых проверках» и в «Фото и файлах». Правила сверки — Core/QuoteCheck.swift,
// сравнение со своей сметой — Core/QuoteCompare.swift.

struct QuoteCheckView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var checks = QuoteChecks.shared
    @State private var current: UUID?
    /// Выбранные, но ещё не отправленные страницы.
    @State private var pages: [PickedPhoto] = []
    /// Начать не вышло (кончилось место): текст рядом с кнопкой, страницы остаются.
    @State private var stuck: SavedFailure?
    /// Прошлые снимки не прочитались, выбрали другие: новая проверка встанет на место прежней.
    @State private var replacing: UUID?
    @State private var letter = false
    /// Пришли из своей сметы: сравнение с ней раскрыто сразу.
    private let against: String?

    init(open: UUID? = nil, against: String? = nil) {
        _current = State(initialValue: open)
        self.against = against
    }

    private var record: QuoteCheckRecord? { current.flatMap { checks.record($0) } }
    private var city: String? { store.projectCityOrNil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let record { saved(record) } else { start }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth()
        }
        .screenBackground()
        .modifier(PinnedBar(shown: hasBar) { bar })
        .pageTitle(record == nil ? "Проверить смету мастера" : "Смета мастера")
        .toolbar { if let record { ToolbarItem(placement: .topBarTrailing) { menu(record) } } }
        .sheet(isPresented: $letter) { if let record { QuoteLetterSheet(record: record) } }
        .helperScreen("Проверить смету мастера")
        .hidesFloatingTabBar()
        .showsResult(current.map { ResultAddress(.saved, id: FileEntry.id(.savedResult, SavedResultKind.quote.key($0))) })
    }

    private func menu(_ record: QuoteCheckRecord) -> some View {
        Menu {
            Button { another() } label: { Label("Проверить другую смету", systemImage: "plus") }
            Button(role: .destructive) { remove(record.id) } label: { Label("Удалить проверку", systemImage: "trash") }
        } label: { Text("Ещё").font(.callout.weight(.semibold)).frame(minWidth: 44, minHeight: 44) }
    }

    private func another() {
        Haptics.tap()
        current = nil
        pages = []
        stuck = nil
        replacing = nil
    }

    private func remove(_ id: UUID) {
        guard let record = checks.record(id) else { return }
        if current == id { current = nil }
        if replacing == id { replacing = nil }
        SavedRemoval.remove(.quote, id, title: record.title(.app)) { checks.delete(id) }
    }

    // MARK: Низ

    private var hasBar: Bool {
        guard let record else { return !pages.isEmpty }
        return checks.stages[record.id] == nil && !record.isDraft
    }

    @ViewBuilder private var bar: some View {
        if let record {
            if record.letter(.app) != nil {
                Button { Haptics.tap(); letter = true } label: { MaketButtonFace(title: "Письмо мастеру", icon: "paperplane") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            } else {
                ShareLink(item: record.report(.app) + "\n\n" + Brand.shareFooter) { MaketButtonFace(title: "Отправить мастеру", icon: "paperplane") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        } else {
            AIGateBox(.quoteCheck, items: FoundPrices.batch, verb: "Проверить", blocked: city == nil ? "Выберите город: цены ищем в нём" : nil) { _ in
                await begin(pages, instead: replacing)
            }
        }
    }

    private func begin(_ picked: [PickedPhoto], instead: UUID?) async {
        guard let id = await checks.start(picked.map(\.image), words: picked.compactMap(\.words).joined(separator: "\n\n"), object: store.activeProjectID, city: city, store: store, instead: instead) else { return }
        guard checks.record(id) != nil else {
            stuck = checks.failures[id]
            return
        }
        stuck = nil
        pages = []
        replacing = nil
        withAnimation(.snappy) { current = id }
    }

    // MARK: Начало

    @ViewBuilder private var start: some View {
        if pages.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    MaketShelfClipIcon(name: "quotecheck", size: 84, playing: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Не переплатите").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: "Снимите смету — скажем, что дороже обычного и что забыли.".tr).wholeWords("Снимите смету — скажем, что дороже обычного и что забыли.".tr).font(.body).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    MaketInfoButton("Как проверяем", text: "ИИ читает строки сметы и ищет в вашем городе такие же материалы и работы. Рядом с ценой — ссылка на предложение. Это ориентир: цена мастера зависит от сложности, срока и гарантии.")
                }
                SourcePicker(camera: "Снять смету", limit: QuoteReading.maxPages, files: true, tables: true, pick: add)
            }
            .padding(16).softCard()
            past
        } else {
            VStack(alignment: .leading, spacing: 12) {
                PageStrip(images: pages.map(\.image)) { index in withAnimation(.snappy) { _ = pages.remove(at: index) } }
                    .photoQuality(pages.map(\.image), paper: true) { bad, fresh in
                        pages.removeAll { page in bad.contains { $0 === page.image } }
                        add(fresh)
                    }
                if pages.count < QuoteReading.maxPages {
                    SourcePicker(camera: "Снять", limit: QuoteReading.maxPages - pages.count, files: true, tables: true, more: "Добавить страницу", pick: add)
                } else if left == 0 {
                    Text("Четыре страницы — больше за раз не берём.").font(.subheadline).foregroundStyle(Theme.muted)
                }
                if left > 0 {
                    Label(String(format: "Взяли страниц: %lld из %lld. Остальные проверьте отдельно.".tr, pages.count, pages.count + left), systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).softCard()
            PriceCityRow()
            if let stuck { FailureNote(stuck) }
        }
    }

    /// Сколько страниц выбранных файлов не вошло.
    private var left: Int { pages.reduce(0) { $0 + $1.left } }

    private func add(_ picked: [PickedPhoto]) {
        withAnimation(.snappy) { pages = Array((pages + picked).prefix(QuoteReading.maxPages)) }
    }

    @ViewBuilder private var past: some View {
        let list = checks.list(object: store.activeProjectID)
        if !list.isEmpty {
            SectionHeader("Прошлые проверки")
            SavedList(items: list.map { record in
                SavedList.Item(id: record.id, title: record.title(.app), note: record.headline(.app), date: record.createdAt,
                               picture: record.pages.first.map { SavedResults.file($0, .quote, record.id) }, busy: checks.stages[record.id] != nil)
            }, open: { current = $0 }, remove: remove)
        }
    }

    // MARK: Одна проверка

    @ViewBuilder private func saved(_ record: QuoteCheckRecord) -> some View {
        if let stage = checks.stages[record.id] {
            AIWaitCard(.quoteCheck, stage: words(stage), startedAt: checks.began[record.id])
            if !record.isDraft { QuoteResult(record: record) { letter = true } } else { PageStrip(images: images(record)) }
        } else if record.isDraft {
            unread(record)
        } else {
            if let failure = checks.failures[record.id] { FailureNote(failure) }
            if let gap = record.gap { MismatchNote(gap: gap, marked: !record.doubtful.isEmpty) { another() } }
            QuoteResult(record: record) { letter = true }
            more(record)
            QuoteCompareSection(record: record, against: against)
        }
    }

    private func words(_ stage: QuoteChecks.Stage) -> String {
        switch stage {
        case .reading: return "Читаем смету…".tr
        case .prices(let count): return String(format: "Сверяем позиций: %lld".tr, count)
        }
    }

    private func images(_ record: QuoteCheckRecord) -> [UIImage] { record.pages.compactMap { SavedResults.image($0, .quote, record.id) } }

    /// Чтение прервалось или не вышло: страницы на месте, снимать заново не нужно.
    @ViewBuilder private func unread(_ record: QuoteCheckRecord) -> some View {
        let failure = checks.failures[record.id]
        VStack(alignment: .leading, spacing: 14) {
            Text("Смету ещё не прочитали").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            PageStrip(images: images(record))
            if let failure { FailureNote(failure) }
            if failure?.needsNewPhotos == true {
                SourcePicker(camera: "Снять ещё раз", gallery: "Другие фото", limit: QuoteReading.maxPages, files: true, tables: true) { picked in
                    replacing = record.id
                    withAnimation(.snappy) { pages = Array(picked.prefix(QuoteReading.maxPages)); current = nil }
                }
            }
            AIGateBox(.quoteCheck, items: FoundPrices.batch, verb: failure?.needsNewPhotos == true ? "Попробовать ещё раз" : "Продолжить",
                      secondary: failure?.needsNewPhotos == true) { _ in checks.resume(record.id, city: city, store: store) }
        }
        .padding(16).softCard()
    }

    /// Не всё сверили или цены старые: что ещё можно сделать и сколько это стоит.
    @ViewBuilder private func more(_ record: QuoteCheckRecord) -> some View {
        let waiting = record.waiting.count
        if record.outcome == .unchecked {
            VStack(alignment: .leading, spacing: 12) {
                Text("Смета прочитана. Осталось сверить цены.").font(.cardTitle).foregroundStyle(Theme.ink)
                PriceCityRow(plain: true)
                AIGateBox(.materialPrices, items: min(waiting, FoundPrices.batch), verb: "Сверить цены", blocked: city == nil ? "Выберите город: цены ищем в нём" : nil) { _ in
                    checks.resume(record.id, city: city, store: store)
                }
            }
            .padding(16).softCard()
        } else if waiting > 0 {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: "Не сверены позиции подешевле: %lld".tr, waiting)).font(.cardTitle).foregroundStyle(Theme.ink)
                AIGateBox(.materialPrices, items: min(waiting, FoundPrices.batch),
                          verb: String(format: "Сверить ещё %lld".tr, min(waiting, FoundPrices.batch)), secondary: true) { _ in
                    checks.searchNext(record.id, city: city, store: store)
                }
            }
            .padding(16).softCard()
        } else if let since = record.prices?.since() {
            PriceAgeCard(since: since, city: record.prices?.city ?? "", items: record.refreshBatch(city: city).count) {
                checks.refresh(record.id, city: city, store: store)
            }
        }
    }
}

// MARK: - Итог проверки

/// Смета мастера на его же снимке: завышенные строки красные прямо на бумаге; списком — тоже можно. Касание строки — почему и три
/// цены рядом. Под листом два числа и забытое с ценами.
private struct QuoteResult: View {
    let record: QuoteCheckRecord
    /// Спросить мастера словами: готовое письмо.
    let ask: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var openPlace
    @State private var opened: Int?
    @State private var all = false
    @State private var photo = QuotePhoto()
    @State private var onPaper = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summary
            if !photo.marks.isEmpty {
                PillSegmented(selection: $onPaper.animation(.snappy), segments: [PillSegment("Снимок", value: true), PillSegment("Списком", value: false)], style: .neutral)
            }
            if onPaper { QuotePhotoPages(record: record, photo: photo, opened: $opened) } else { paper }
            sums
            forgotten
        }
        .task(id: "\(record.id)-\(record.count(.over))-\(record.count(.cheap))-\(record.count(.odd))") { await mark() }
    }

    /// iPhone находит строки на снимке за пару секунд. Человек уже читает список — не перескакиваем.
    private func mark() async {
        let next = await QuotePhoto.read(record)
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) {
            photo = next
            onPaper = !next.marks.isEmpty && opened == nil && !all && record.doubtful.isEmpty
        }
    }

    private var ink: Color {
        switch record.outcome {
        case .over: return Theme.danger
        case .fair: return Theme.success
        default: return Theme.ink
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: record.headline(.app)).maketFont(26, .semibold, relativeTo: .title).tracking(-0.7).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let progress = record.progress(.app) {
                Text(verbatim: progress).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let notes = record.reading?.notes, !notes.isEmpty {
                Text(verbatim: notes).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let partial = record.partial {
                Label(partial.tr, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Лист

    private var paper: some View {
        let rows = record.sheet(all: all), count = record.lines.count
        return PaperCard {
            Text(verbatim: record.title(.app)).maketFont(19, .bold, relativeTo: .title3).tracking(-0.3).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { ForEach(rows) { row($0) } }.padding(.horizontal, -8)
            if rows.count < count {
                Button { Haptics.selection(); withAnimation(.snappy) { all = true } } label: {
                    Text(verbatim: String(format: "Показать все строки: %lld".tr, count)).font(.subheadline.weight(.semibold)).foregroundStyle(PaperTone.ink)
                        .underline().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            PaperTotal(title: "Итого", sum: CalculationEngine.money(record.quoteTotal)).padding(.top, 8)
        }
    }

    private func row(_ verdict: QuoteVerdict) -> some View {
        let open = opened == verdict.id, doubt = record.doubtful.contains(verdict.id)
        return VStack(spacing: 0) {
            PaperLine()
            Button { Haptics.selection(); withAnimation(.snappy) { opened = open ? nil : verdict.id } } label: { QuotePaperLine(verdict: verdict, doubt: doubt) }
                .buttonStyle(.plain)
                .accessibilityHint(Text(open ? "Свернуть" : "Показать, почему"))
            if open { QuoteReason(verdict: verdict).padding(.horizontal, 8).padding(.bottom, 12).transition(.opacity) }
        }
        .background(verdict.level == .over ? PaperTone.redTint : doubt || verdict.level == .cheap || verdict.level == .odd ? PaperTone.amberTint : .clear)
    }

    // MARK: Числа и забытое

    @ViewBuilder private var sums: some View {
        if record.overpay > 0 {
            HStack(spacing: 10) {
                number("лишнее", record.overpay, tint: Theme.dangerTint, ink: Theme.danger)
                number("без лишнего", record.usualTotal, tint: Theme.panel, ink: Theme.ink)
            }
            Text("Коснитесь красной строки, чтобы узнать почему.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func number(_ title: String, _ value: Double, tint: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            Text(verbatim: CalculationEngine.money(value)).maketFont(22, .semibold, relativeTo: .title2, digits: true).tracking(-0.6).foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Чего в смете нет, а понадобится: сразу с ценой и одной кнопкой в договор — «вдруг» уже не попросят.
    @ViewBuilder private var forgotten: some View {
        let items = missing
        if !items.isEmpty {
            let inObject = store.inObject
            ForgottenWorksPanel(title: "Что забыли вписать", note: "Спросите сейчас: иначе доплата всплывёт в конце.", items: items,
                                button: inObject ? "Внести в договор" : "Спросить мастера", icon: inObject ? "signature" : "paperplane") { inObject ? write(items) : ask() }
        }
    }

    private var missing: [ForgottenWorks.Priced] {
        func volumes(_ lines: [QuoteLine]) -> WorkVolumes { WorkVolumes(lines.map { (($0.what ?? "") + " " + $0.name, $0.unit, $0.quantity) }) }
        // Материалы — та же площадь второй раз: объёмы берём по работам, а без их площадей — по всем строкам.
        let works = volumes(record.lines.filter { $0.kind == "work" })
        let city = record.prices.map(\.city).flatMap { $0.isEmpty ? nil : $0 } ?? store.projectCityOrNil
        let factor = RegionPriceFactor.factor(regionName: store.userRegion?.region, city: city)
        return ForgottenWorks.list(record.reading?.possiblyMissing ?? [], works: record.reading?.missingWorks ?? [], volumes: works.area > 0 ? works : volumes(record.lines),
                                   tier: store.objectPriceSettings.tier ?? .standard, factor: factor, materials: RegionPriceFactor.materials(regionName: store.userRegion?.region, city: city), overrides: WorkPriceOverrides.all)
    }

    private func write(_ items: [ForgottenWorks.Priced]) {
        let lines = record.lines.map { ContractQuote.Line(title: $0.name, isWork: $0.kind == "work", quantity: $0.quantity, unit: $0.unit, sum: $0.total) }
        let quote = ContractQuote(contractor: record.reading?.contractor ?? "", lines: lines, total: record.quoteTotal, forgotten: items.map { ($0.title, $0.sum) })
        guard let made = store.writeForgotten(quote) else { return }
        Haptics.success()
        UndoCenter.shared.offer("Внесено в договор", undo: made.undo)
        openPlace(.contract(made.id))
    }
}

/// Одна строка листа: название, объём, сумма. Цвет — не единственный знак: у обычной галочка, у завышенной — на сколько.
private struct QuotePaperLine: View {
    let verdict: QuoteVerdict
    /// Строки не сошлись с итогом, а эту прочитали по‑разному.
    var doubt = false

    private var amount: String {
        CalculationEngine.format(verdict.line.quantity) + (verdict.line.unit.isEmpty ? "" : "\u{00A0}" + verdict.line.unit)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(verbatim: verdict.line.name).font(.subheadline.weight(.medium)).foregroundStyle(PaperTone.ink)
                    if verdict.level == .fair {
                        Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(PaperTone.green).accessibilityLabel(Text("цена обычная"))
                    }
                }
                if [.over, .cheap, .odd].contains(verdict.level) {
                    Text(verbatim: verdict.label(.app)).font(.footnote.weight(.semibold)).foregroundStyle(verdict.level == .over ? PaperTone.red : PaperTone.ink)
                }
                if doubt { Text("проверьте сумму").font(.footnote.weight(.semibold)).foregroundStyle(PaperTone.ink) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Text(verbatim: amount).font(.footnote).foregroundStyle(PaperTone.muted).lineLimit(1).fixedSize()
            Text(verbatim: CalculationEngine.format(verdict.line.total.rounded())).font(.subheadline.weight(.bold)).monospacedDigit()
                .foregroundStyle(verdict.level == .over ? PaperTone.red : PaperTone.ink).lineLimit(1).fixedSize()
                .frame(minWidth: 62, alignment: .trailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 11)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Письмо мастеру

/// Готовые слова мастеру с цифрами: по делу, мягче или короче. Текст можно поправить перед отправкой.
private struct QuoteLetterSheet: View {
    let record: QuoteCheckRecord
    @State private var tone = QuoteCheckRecord.Tone.plain
    @State private var text = ""

    var body: some View {
        MaketFitSheet(guess: 560) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Письмо мастеру").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                PillSegmented(selection: $tone, segments: [PillSegment("По делу", value: .plain), PillSegment("Мягче", value: .soft), PillSegment("Короче", value: .short)], style: .neutral)
                TextField("Письмо мастеру", text: $text, axis: .vertical)
                    .font(.body).foregroundStyle(Theme.ink).lineLimit(6...16)
                    .padding(14).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                ShareLink(item: text) { MaketButtonFace(title: "Отправить", icon: "paperplane") }
                    .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(text.isEmpty)
                ShareLink(item: record.report(.app) + "\n\n" + Brand.shareFooter) {
                    Text("Отправить разбор со ссылками на цены").font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 12)
        }
        .presentationDragIndicator(.visible)
        .onAppear { write() }
        .onChange(of: tone) { _, _ in write() }
    }

    private func write() { text = record.letter(.app, tone: tone) ?? "" }
}

// MARK: - Против своей сметы

/// «Сравнить со своей сметой»: в два столбца — объём, цена и сумма у мастера и у вас. Рынок не ищем, это бесплатно.
private struct QuoteCompareSection: View {
    let record: QuoteCheckRecord
    let against: String?
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared
    @State private var opened = false
    @State private var chosen: String?
    @State private var result: QuoteComparison?
    @State private var all = false
    @State private var onlyDifferent = true

    init(record: QuoteCheckRecord, against: String?) {
        self.record = record
        self.against = against
        _opened = State(initialValue: against != nil)
        _chosen = State(initialValue: against)
    }

    /// Сметы этого объекта, свежие первыми; пришли из своей сметы — она среди них всегда.
    private var mine: [(id: String, title: String)] {
        let own = store.activeProjectID.map { object in Set(ObjectLinks.shared.items(in: object, kind: .docEstimate).map(\.itemID)) } ?? []
        return center.saved.filter { own.contains($0.id) || $0.id == against }.map { ($0.id, $0.title) }
    }

    private var picked: String? { chosen ?? mine.first?.id }

    var body: some View {
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button { Haptics.selection(); withAnimation(.snappy) { opened.toggle() } } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Сравнить со своей сметой").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                            Text("объёмы, цены и чего не хватает — бесплатно").font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).rotationEffect(.degrees(opened ? 180 : 0))
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if opened { inside }
            }
            .padding(16).softCard()
            .task(id: "\(picked ?? "")|\(opened)|\(record.lines.count)") { await compare() }
        }
    }

    @ViewBuilder private var inside: some View {
        if mine.count > 1 {
            HStack(spacing: 8) {
                Text("С какой сметой сравнить").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 4)
                Picker("С какой сметой сравнить", selection: Binding(get: { picked ?? "" }, set: { chosen = $0 })) {
                    ForEach(mine, id: \.id) { Text(verbatim: $0.title).tag($0.id) }
                }
                .pickerStyle(.menu).labelsHidden()
            }
        }
        if let result {
            let rows = onlyDifferent ? result.rows.filter(\.differs) : result.rows
            let top = result.rows.map { max($0.theirs.total, $0.mine.total) }.max() ?? 0
            if result.mySum > 0 {
                HStack(spacing: 10) {
                    side("Ваша", result.mySum, dot: Theme.fill)
                    side("Мастера", result.theirSum, dot: Theme.faint)
                }
            }
            Text(verbatim: result.headline(.app)).font(.title3.weight(.semibold)).foregroundStyle(result.difference > 0 && !result.rows.isEmpty ? Theme.danger : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if result.rows.contains(where: { !$0.differs }), result.rows.contains(where: \.differs) {
                Toggle("Только разница", isOn: $onlyDifferent.animation(.snappy)).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 44)
            }
            VStack(spacing: 0) { ForEach(all ? rows : Array(rows.prefix(12))) { CompareRow(row: $0, top: top) } }
            if rows.count > 12, !all {
                MaketLink(String(format: "Показать все строки: %lld".tr, rows.count)) { withAnimation(.snappy) { all = true } }
            }
            if let biggest = result.biggest { note(biggest) }
            if let own = result.ownMaterials {
                note(String(format: "Материалов у мастера нет — в вашей смете их на %@".tr, CalculationEngine.money(own)))
            }
            list("Чего нет у мастера", result.missing.map { $0.name + " · " + CalculationEngine.format($0.quantity) + " " + $0.unit })
            list("Чего нет в вашей смете", result.extra.map { $0.total > 0 ? $0.name + " · " + CalculationEngine.money($0.total) : $0.name })
            if let questions = result.questions(.app) {
                ShareLink(item: questions) { SecondaryActionLabel(title: "Отправить мастеру вопросы", icon: "questionmark.bubble") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Сравниваем строки…").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 60)
        }
    }

    private func side(_ title: String, _ sum: Double, dot: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            Text(verbatim: CalculationEngine.money(sum)).maketFont(20, .semibold, relativeTo: .title3, digits: true).tracking(-0.5).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Где разница больше всего и из‑за чего: объём или цена.
    private func note(_ row: QuoteComparison.Row) -> some View {
        let more = row.morePercent ?? 0, dearer = row.dearerPercent ?? 0
        let why: String
        if row.gap < 0 { why = "У мастера дешевле. Уточните, всё ли входит.".tr }
        else if more > QuoteComparison.muchMore, more >= dearer { why = String(format: "Объём у мастера больше на %lld %%. Спросите, как считали.".tr, more) }
        else if dearer > 0 { why = String(format: "Цена за единицу выше на %lld %%.".tr, dearer) }
        else { why = String(format: "Разница %@.".tr, CalculationEngine.money(abs(row.gap))) }
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(format: "Главная разница — %@".tr, row.title.prefix(1).lowercased() + row.title.dropFirst())).font(.cardTitle).foregroundStyle(Theme.ink)
            Text(verbatim: why).font(.subheadline).foregroundStyle(Theme.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
    }

    @ViewBuilder private func list(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: "• " + line).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// В сметах по 200–300 строк: считаем один раз и не на главном потоке.
    private func compare() async {
        guard opened, let picked else { return }
        result = nil
        guard let own = center.chosenResult(picked)?.ownLines else { result = QuoteComparison(quote: record.lines, mine: []); return }
        let quote = record.lines
        let made = await Task.detached(priority: .userInitiated) { QuoteComparison(quote: quote, mine: own) }.value
        guard !Task.isCancelled else { return }
        result = made
    }
}

/// Одно дело двумя полосками: жёлтая — ваша, серая — мастера. Касание — объём и цена с обеих сторон.
private struct CompareRow: View {
    let row: QuoteComparison.Row
    /// Самая большая сумма среди строк: полоски в одном масштабе.
    let top: Double
    @State private var opened = false

    private var gap: (text: String, ink: Color) {
        guard row.differs, row.mine.total > 0 else { return ("—", Theme.muted) }
        return ((row.gap > 0 ? "+" : "−") + CalculationEngine.money(abs(row.gap)), row.gap > 0 ? Theme.danger : Theme.success)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.selection(); withAnimation(.snappy) { opened.toggle() } } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: row.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Text(verbatim: gap.text).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(gap.ink).lineLimit(1).fixedSize()
                    }
                    bar(row.mine.total, Theme.fill)
                    bar(row.theirs.total, Theme.faint)
                }
                .padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: row.title + ", " + gap.text))
            .accessibilityHint(Text(opened ? "Свернуть" : "Показать объём и цену"))
            if opened {
                HStack(alignment: .top, spacing: 12) {
                    side("В вашей смете", row.mine)
                    side("Смета мастера", row.theirs, more: row.morePercent, dearer: row.dearerPercent)
                }
                .padding(.bottom, 12).transition(.opacity)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func bar(_ value: Double, _ color: Color) -> some View {
        GeometryReader { box in
            Capsule().fill(color).frame(width: value > 0 && top > 0 ? max(6, box.size.width * value / top) : 0)
        }
        .frame(height: 7).accessibilityHidden(true)
    }

    private func side(_ title: String, _ value: QuoteComparison.Side, more: Int? = nil, dearer: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            if let quantity = value.quantity {
                Text(verbatim: CalculationEngine.format(quantity) + " " + row.unit + plus(more)).font(.subheadline.weight(.semibold))
                    .foregroundStyle((more ?? 0) > QuoteComparison.muchMore ? Theme.danger : Theme.inkSecondary)
            }
            if let price = value.price {
                Text(verbatim: CalculationEngine.money(price) + (row.unit.isEmpty ? "" : "/" + row.unit) + plus(dearer)).font(.subheadline.weight(.semibold))
                    .foregroundStyle((dearer ?? 0) > QuoteComparison.muchDearer ? Theme.danger : Theme.inkSecondary)
            }
            Text(verbatim: value.total > 0 ? CalculationEngine.money(value.total) : "—").font(.headline).foregroundStyle(Theme.ink)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func plus(_ percent: Int?) -> String { percent.map { $0 > 0 ? " (+\($0) %)" : "" } ?? "" }
}
