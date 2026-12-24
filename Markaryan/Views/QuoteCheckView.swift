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
        .pageTitle("Проверить смету мастера")
        .toolbar { if let record { ToolbarItem(placement: .topBarTrailing) { menu(record) } } }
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
            ShareLink(item: record.report(.app) + "\n\n" + Brand.shareFooter) { MaketButtonFace(title: "Отправить мастеру", icon: "paperplane") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            AIGateBox(.quoteCheck, items: FoundPrices.batch, verb: "Проверить", blocked: city == nil ? "Выберите город: цены ищем в нём" : nil) { _ in
                await begin(pages, instead: replacing)
            }
        }
    }

    private func begin(_ picked: [PickedPhoto], instead: UUID?) async {
        guard let id = await checks.start(picked.map(\.image), object: store.activeProjectID, city: city, store: store, instead: instead) else { return }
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
                        Text("Снимите смету — скажем, что дороже обычного и что забыли.").wholeWords("Снимите смету — скажем, что дороже обычного и что забыли.".tr).font(.body).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    MaketInfoButton("Как проверяем", text: "ИИ читает строки сметы и ищет в вашем городе такие же материалы и работы. Рядом с ценой — ссылка на предложение. Это ориентир: цена мастера зависит от сложности, срока и гарантии.")
                }
                SourcePicker(camera: "Снять смету", limit: QuoteReading.maxPages, files: true, pick: add)
            }
            .padding(16).softCard()
            past
        } else {
            VStack(alignment: .leading, spacing: 12) {
                PageStrip(images: pages.map(\.image)) { index in withAnimation(.snappy) { _ = pages.remove(at: index) } }
                if pages.count < QuoteReading.maxPages {
                    SourcePicker(camera: "Снять", limit: QuoteReading.maxPages - pages.count, files: true, more: "Добавить страницу", pick: add)
                } else {
                    Text("Четыре страницы — больше за раз не берём.").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .padding(16).softCard()
            PriceCityRow()
            if let stuck { FailureNote(stuck) }
        }
    }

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
            if !record.isDraft { QuoteResult(record: record) } else { PageStrip(images: images(record)) }
        } else if record.isDraft {
            unread(record)
        } else {
            if let failure = checks.failures[record.id] { FailureNote(failure) }
            QuoteResult(record: record)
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
                SourcePicker(camera: "Снять ещё раз", gallery: "Другие фото", limit: QuoteReading.maxPages, files: true) { picked in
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

/// Вывод, суммы и строки: дорогие сразу, обычные и несверенные — по касанию. Тот же вид — в «Удалённых» истории кредитов.
struct QuoteResult: View {
    let record: QuoteCheckRecord
    @State private var opened: Set<Int> = []

    var body: some View {
        let ranked = record.ranked
        VStack(alignment: .leading, spacing: 14) {
            summary
            part(0, "Дороже обычного", ranked.filter { $0.level == .over }, fold: false)
            part(1, "Подозрительно дёшево", ranked.filter { $0.level == .cheap }, fold: false, note: "Уточните, что входит в цену: материалы, вывоз, гарантия.")
            forgotten
            part(2, "Цена обычная", ranked.filter { $0.level == .fair }, fold: true)
            part(3, "Цену не нашли или не сверяли", ranked.filter { [.unknown, .skipped, .blank].contains($0.level) }, fold: true)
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
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: record.title(.app)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(verbatim: record.headline(.app)).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: sums).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if let progress = record.progress(.app) {
                Text(verbatim: progress).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var sums: String {
        let whole = CalculationEngine.money(record.quoteTotal)
        guard record.comparedCount > 0 else { return String(format: "В смете %@".tr, whole) }
        return String(format: "В смете %@, обычно %@".tr, whole, CalculationEngine.money(record.usualTotal))
    }

    @ViewBuilder private func part(_ id: Int, _ title: String, _ rows: [QuoteVerdict], fold: Bool, note: String? = nil) -> some View {
        if !rows.isEmpty {
            let shown = !fold || opened.contains(id)
            VStack(alignment: .leading, spacing: 0) {
                if fold {
                    Button { Haptics.selection(); withAnimation(.snappy) { opened.formSymmetricDifference([id]) } } label: { head(title, rows.count, open: shown) }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text(shown ? "Свернуть" : "Показать"))
                } else {
                    head(title, rows.count, open: nil)
                }
                if let note { Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted).padding(.bottom, 8).fixedSize(horizontal: false, vertical: true) }
                if shown { LazyVStack(spacing: 0) { ForEach(rows) { QuoteVerdictRow(verdict: $0) } } }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .softCard()
        }
    }

    private func head(_ title: String, _ count: Int, open: Bool?) -> some View {
        HStack(spacing: 8) {
            Text(title.tr).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            Text(verbatim: "\(count)").font(.headline).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            if let open { Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).rotationEffect(.degrees(open ? 180 : 0)) }
        }
        .frame(minHeight: 48).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var forgotten: some View {
        if let missing = record.reading?.possiblyMissing, !missing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Возможно, забыли").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ForEach(missing, id: \.self) { item in
                    Label { Text(verbatim: item).foregroundStyle(Theme.ink) } icon: { Image(systemName: "plus.circle").foregroundStyle(Theme.warning) }.font(.body)
                }
                Text("Спросите мастера: входит в цену или попросит доплату потом.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }
}

private struct QuoteVerdictRow: View {
    let verdict: QuoteVerdict

    private var kind: StatusTag.Kind {
        switch verdict.level {
        case .over: return .danger
        case .cheap: return .warning
        case .fair: return .success
        case .unknown, .skipped, .blank: return .neutral
        }
    }

    private var price: String {
        let line = verdict.line
        let count = CalculationEngine.format(line.quantity) + (line.unit.isEmpty ? "" : " " + line.unit)
        var text = count + " × " + CalculationEngine.money(line.price)
        if let usual = verdict.marketUnit { text += " · " + String(format: "обычно %@".tr, CalculationEngine.money(usual)) }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: verdict.line.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: price).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                StatusTag(verdict.label(.app), kind: kind)
                if verdict.overpay > 0 {
                    Text(verbatim: "+" + CalculationEngine.money(verdict.overpay)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.danger)
                }
            }
            if verdict.marketUnit != nil { PriceSourceLinks(sources: verdict.market?.sources ?? [], hasPrice: true) }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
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
            Text(verbatim: result.headline(.app)).font(.title3.weight(.semibold)).foregroundStyle(result.difference > 0 && !result.rows.isEmpty ? Theme.danger : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(all ? result.rows : Array(result.rows.prefix(12))) { CompareRow(row: $0) }
            if result.rows.count > 12, !all {
                MaketLink(String(format: "Показать все строки: %lld".tr, result.rows.count)) { withAnimation(.snappy) { all = true } }
            }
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

private struct CompareRow: View {
    let row: QuoteComparison.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: row.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                side("Смета мастера", row.theirs, more: row.morePercent, dearer: row.dearerPercent)
                side("В вашей смете", row.mine)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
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
    }

    private func plus(_ percent: Int?) -> String { percent.map { $0 > 0 ? " (+\($0) %)" : "" } ?? "" }
}
