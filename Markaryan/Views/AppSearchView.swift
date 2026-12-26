import SwiftUI

// MARK: - «Чем помочь?»: страница за шаром Ники — спросить или найти
// Без запроса — поле, «Поговорить с Никой», примеры, полки инструментов и «Все функции»: каждая плитка сразу открывает своё место.
// С запросом — функции и калькуляторы (Core/AppSearch), свои записи во всех объектах (Core/RecordSearch) и файлы
// (Core/FilesLibrary); что раньше чего — Core/SearchBoard. Внизу — «Спросить Нику» с этими же словами.

struct AppSearchView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var finder = RecordFinder()
    @StateObject private var files = FilesCenter()
    @StateObject private var voice = VoiceCommandRecognizer()
    /// Цены на полках приходят с сервера.
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared
    @AppStorage(AppSearchRecents.key) private var recentRaw = ""
    @Environment(\.openPlace) private var open
    @FocusState private var focused: Bool
    @State private var query = AppSearchView.startQuery
    @State private var filter: SearchBoard.Block?
    /// Запись из архивного объекта: сначала спросить.
    @State private var archived: SearchTarget?

    /// Запрос для снимка «нашлось»; в жизни поле пустое.
    #if DEBUG
    static var startQuery = ""
    #else
    private static let startQuery = ""
    #endif

    private var topic: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { focused || !topic.isEmpty || voice.listening }

    /// Строка поиска. В UI‑прогоне (`-qaPerf YES`) каждое нажатие — замер «search».
    private var text: Binding<String> {
        Binding(get: { query }, set: { value in
            if value != query { QAPerf.step("search") }
            query = value
        })
    }

    var body: some View {
        // Поле одно на оба вида: строка поиска не теряет фокус, когда пустой поиск сменяется найденным.
        VStack(spacing: 0) {
            header
            ZStack { if topic.isEmpty { idle } else { results } }
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .screenBackground()
        .pageTitle("Чем помочь?")
        .toolbar(.hidden, for: .navigationBar)
        .maketStatusBarPlate()
        .helperScreen("Чем помочь?")
        .animation(.snappy(duration: 0.25), value: searching)
        .onAppear {
            finder.load(store)
            files.load(store)
            if !query.isEmpty { finder.search(query) }
        }
        .onDisappear { voice.stop() }
        .onChange(of: query) { _, new in
            finder.search(new)
            filter = nil
        }
        .onChange(of: voice.text) { _, said in if !said.isEmpty { query = said } }
        .confirmationDialog(archivedTitle, isPresented: Binding(get: { archived != nil }, set: { if !$0 { archived = nil } }), titleVisibility: .visible) {
            Button("Вернуть из архива") {
                guard let target = archived, let object = target.object else { return }
                archived = nil
                MaketObjectArchive.shared.restore(object)
                show(target)
            }
            Button("Отмена", role: .cancel) { archived = nil }
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !searching { MaketTabHeader(tab: .search).transition(.opacity) }
            HStack(spacing: 10) {
                SearchField(text: text, focused: $focused, listening: voice.listening, onSubmit: remember, onMic: dictate)
                if searching {
                    Button("Отмена") { cancel() }
                        .font(.headline).buttonStyle(.quiet).fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            if let problem = voice.problem {
                Text(verbatim: problem).font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 4)
        .readableWidth()
    }

    // MARK: Без запроса

    private var idle: some View {
        let recents = AppSearchRecents.list(recentRaw)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { Haptics.tap(); AssistantBus.shared.listen() } label: { MaketButtonFace(title: "Поговорить с Никой", icon: "mic.fill", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98)).padding(.top, 6)
                if recents.isEmpty { examples } else { recentRow(recents) }
                MaketGlassShelf(title: "Инструменты", items: .shelf(AppCatalog.tools, open: open)).padding(.top, 8)
                MaketGlassShelf(title: "Калькуляторы", items: calculators).padding(.top, 8)
                MaketActionGroup { PlaceRow(.allFunctions, "square.grid.2x2", "Все функции", "с ценами и роликами", clip: "magic", last: true) }
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var calculators: [MaketGlassFunction] {
        let own = AppCatalog.calculatorShelf.map { item -> MaketGlassFunction in
            MaketGlassFunction(id: "calc-" + item.clip, icon: item.clip, title: item.title, note: "") { open(.calculator(item.kind.rawValue)) }
        }
        return own + [MaketGlassFunction(id: "calc-all", icon: "calc", title: "Все", note: "") { open(.calculators) }]
    }

    /// Примеры — пока человек ещё ничего не искал: каждый что‑то находит и на новом телефоне.
    private var examples: some View {
        chipRow {
            ForEach(AppSearch.examples, id: \.self) { sample in
                Button { Haptics.selection(); query = sample.tr } label: {
                    Label(sample.tr, systemImage: "magnifyingglass").modifier(SearchChipFace())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityHint(Text("Пример запроса"))
            }
        }
    }

    private func recentRow(_ recents: [String]) -> some View {
        chipRow {
            ForEach(recents, id: \.self) { recent in
                HStack(spacing: 0) {
                    Button { Haptics.selection(); query = recent; remember() } label: {
                        Text(verbatim: recent).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            .padding(.leading, 14).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Недавние"))
                    Button { withAnimation(.snappy) { recentRaw = AppSearchRecents.removing(recent, from: recentRaw) } } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            .frame(width: 40, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Убрать".tr + ": " + recent))
                }
                .glassPanel(in: MaketPlate(), chip: true)
            }
        }
    }

    private func chipRow<Chips: View>(@ViewBuilder _ chips: () -> Chips) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { chips() }.padding(.horizontal, 20) }
            .padding(.horizontal, -20)
    }

    // MARK: Найденное

    /// Всё, что нашли по этим словам.
    private struct Found {
        var functions: [AppFunction] = []
        var calculators: [CalculationKind] = []
        var records: [FoundRecord.Section: [FoundRecord]] = [:]
        var files: [FileEntry] = []
        var board: SearchBoard
    }

    private var found: Found {
        let functions = AppSearch.shared.functions(topic), calculators = AppSearch.shared.calculators(topic)
        let sections = finder.found.sections
        // Фото с подписью уже среди записей — второй раз файлом не показываем.
        let known = Set(finder.found.records.filter { $0.kind == .photo }.compactMap { record -> String? in
            if case .file(let key) = record.open { return key }
            return nil
        })
        let things = topic.count < 2 ? [] : FilesLibrary.list(files.entries, scope: .all, search: topic).filter { !known.contains($0.id) }
        let board = SearchBoard(functions: Self.hit(functions.items.count, functions.match), calculators: Self.hit(calculators.items.count, calculators.match),
                                records: sections.map { ($0.section, $0.records.count) }, recordsTypo: finder.found.typo, files: things.count)
        return Found(functions: functions.items, calculators: calculators.items,
                     records: Dictionary(sections.map { ($0.section, $0.records) }, uniquingKeysWith: { a, _ in a }), files: things, board: board)
    }

    private static func hit<Item>(_ count: Int, _ match: AppSearch.Result<Item>.Match) -> SearchBoard.Hit {
        switch match {
        case .exact: return SearchBoard.Hit(count: count, rank: 0)
        case .typo: return SearchBoard.Hit(count: count, rank: 1)
        case .similar: return SearchBoard.Hit(count: count, rank: 2)
        }
    }

    private var results: some View {
        let found = self.found
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if found.board.isEmpty {
                    nothing
                } else {
                    if found.board.blocks.count > 1 { filters(found.board) }
                    if found.board.onlySimilar { Text("Точно такого нет. Похожее:").captionStyle() }
                    ForEach(found.board.shown(filter), id: \.self) { block in section(block, found) }
                }
                SearchAskRow(topic: topic) { ask() }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var nothing: some View {
        MaketEmptyState(symbol: "magnifyingglass", title: String(format: "Нет ничего про «%@»".tr, topic), text: "Попробуйте другими словами или спросите Нику.", plain: true)
        SectionHeader("Частые дела")
        MaketActionGroup {
            ForEach(AppSearch.popular.compactMap { AppCatalog.function($0) }) { item in functionRow(item, last: item.spot == AppSearch.popular.last) }
        }
    }

    /// «Все 14 · Функции 3 · Люди 1 · Деньги 4» — только то, что нашлось.
    private func filters(_ board: SearchBoard) -> some View {
        chipRow {
            GlassChip(count("Все", board.total), selected: filter == nil) { pick(nil) }
            ForEach(board.blocks, id: \.self) { block in
                GlassChip(count(Self.title(block), board.counts[block] ?? 0), selected: filter == block) { pick(block) }
            }
        }
    }

    private func count(_ title: String, _ number: Int) -> String { title.tr + " · \(number)" }

    private func pick(_ block: SearchBoard.Block?) {
        Haptics.selection()
        withAnimation(.snappy) { filter = block }
    }

    /// Русский ключ.
    private static func title(_ block: SearchBoard.Block) -> String {
        switch block {
        case .functions: return "Функции"
        case .calculators: return "Калькуляторы"
        case .files: return "Файлы"
        case .records(let section): return section.title
        }
    }

    private func section(_ block: SearchBoard.Block, _ found: Found) -> some View {
        let limit = found.board.limit(block, filter: filter), all = found.board.counts[block] ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            if all > limit {
                SectionHeader(Self.title(block), actionTitle: String(format: "Все · %lld".tr, all)) { pick(block) }
            } else {
                SectionHeader(Self.title(block))
            }
            rows(block, found, limit: limit)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func rows(_ block: SearchBoard.Block, _ found: Found, limit: Int) -> some View {
        switch block {
        case .functions:
            let items = Array(found.functions.prefix(limit))
            MaketActionGroup { ForEach(items) { item in functionRow(item, last: item.id == items.last?.id) } }
        case .calculators:
            let items = Array(found.calculators.prefix(limit))
            MaketActionGroup {
                ForEach(items, id: \.self) { kind in
                    SearchRow(symbol: kind.icon, title: kind.title.tr, detail: kind.summary.tr, query: topic, last: kind == items.last) {
                        go(SearchTarget(object: nil, open: .calculator(kind.rawValue)))
                    }
                }
            }
        case .files:
            let items = Array(found.files.prefix(limit))
            MaketActionGroup { ForEach(items) { item in fileRow(item, last: item.id == items.last?.id) } }
        case .records(.photos):
            photos(found.records[.photos] ?? [], limit: limit)
        case .records(let section):
            let items = Array((found.records[section] ?? []).prefix(limit))
            MaketActionGroup { ForEach(items) { item in recordRow(item, last: item.id == items.last?.id) } }
        }
    }

    private func functionRow(_ item: AppFunction, last: Bool) -> some View {
        // Выключено на сервере — видно до касания: «временно не работает» вместо обещания.
        let detail = item.isOff ? "временно не работает" : item.note
        return SearchRow(clip: item.clip, symbol: "gearshape", title: item.shownTitle(whole: store.wholeTitle).tr, detail: detail.tr, query: topic, last: last) {
            go(SearchTarget(object: nil, open: item.spot))
        }
    }

    private func recordRow(_ item: FoundRecord, last: Bool) -> some View {
        let detail = [item.detail, item.objectName ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return SearchRow(clip: item.kind.clip, symbol: "doc", title: item.title, detail: detail, query: topic, phone: item.phone, last: last) {
            go(SearchTarget(object: item.object, open: item.open))
        }
    }

    private func fileRow(_ item: FileEntry, last: Bool) -> some View {
        let home = item.objects.contains { $0 == store.activeProjectID } ? nil : item.objects.first
        let detail = [item.note, home.flatMap { store.objectName($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return SearchRow(picture: item.preview, symbol: "doc", title: item.title, detail: detail, query: topic, last: last) {
            go(SearchTarget(object: home, open: .file(item.id)))
        }
    }

    /// Фото — картинками: по подписи снимок не вспомнить.
    private func photos(_ items: [FoundRecord], limit: Int) -> some View {
        let shown = Array(items.prefix(limit))
        let pictures = Dictionary(files.entries.map { ($0.id, $0.preview) }, uniquingKeysWith: { a, _ in a })
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(shown) { item in
                Button { go(SearchTarget(object: item.object, open: item.open)) } label: {
                    Theme.panelRaised.aspectRatio(1, contentMode: .fit)
                        .overlay { if let url = Self.picture(item, pictures) { LocalThumbnail(url: url, maxPixel: 300) } }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(verbatim: [item.title, item.detail].filter { !$0.isEmpty }.joined(separator: ", ")))
            }
        }
    }

    private static func picture(_ item: FoundRecord, _ pictures: [String: URL?]) -> URL? {
        guard case .file(let key) = item.open else { return nil }
        return pictures[key] ?? nil
    }

    // MARK: Действия

    private var archivedTitle: String {
        String(format: "«%@» в архиве. Вернуть?".tr, store.objectName(archived?.object) ?? "Объект".tr)
    }

    private func go(_ target: SearchTarget) {
        Haptics.tap()
        remember()
        voice.stop()
        if let object = target.object, object != store.activeProjectID, MaketObjectArchive.shared.contains(object) { archived = target; return }
        show(target)
    }

    /// Запись другого объекта: сначала он становится открытым, потом открываем её саму.
    private func show(_ target: SearchTarget) {
        if let object = target.object, object != store.activeProjectID { store.selectProject(object) }
        open(target.open)
    }

    private func dictate() {
        Haptics.tap()
        if voice.listening { voice.stop(); return }
        focused = false
        Task { await voice.start() }
    }

    private func ask() {
        Haptics.tap()
        remember()
        focused = false
        VoiceAssistantModel.shared.ask(String(format: "Что по объекту есть про «%@»?".tr, topic))
    }

    private func cancel() {
        Haptics.tap()
        voice.stop()
        voice.problem = nil
        query = ""
        focused = false
    }

    private func remember() { recentRaw = AppSearchRecents.adding(query, to: recentRaw) }
}

/// Что открыть и чьё это.
private struct SearchTarget {
    let object: UUID?
    let open: AppPlace
}

// MARK: - Что искали

/// Недавние запросы: последние шесть, новые первыми. Хранятся только на этом iPhone (строкой через перевод строки).
private enum AppSearchRecents {
    static let key = "search.recent"
    static let limit = 6

    static func list(_ raw: String) -> [String] { raw.split(separator: "\n").map { String($0) } }

    /// Запрос — первым; такой же (без учёта регистра) уходит из середины.
    static func adding(_ query: String, to raw: String) -> String {
        let clean = String(query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(60))
        guard clean.count >= 2 else { return raw }
        let rest = list(raw).filter { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }
        return ([clean] + rest).prefix(limit).joined(separator: "\n")
    }

    static func removing(_ query: String, from raw: String) -> String {
        list(raw).filter { $0 != query }.joined(separator: "\n")
    }
}

/// Последний разобранный запрос: подсветка спрашивает его для каждой строки.
@MainActor enum AppSearchMatch {
    private static var last: (needle: String, query: SearchQuery)?

    static func query(_ needle: String) -> SearchQuery {
        if let last, last.needle == needle { return last.query }
        _ = AppSearch.shared // ставит перевод подписей для сравнения
        let query = SearchQuery(needle)
        last = (needle, query)
        return query
    }
}

// MARK: - Детали

/// Поле поиска: лупа, слова, крестик или микрофон — он пишет сказанное сюда же.
private struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let listening: Bool
    let onSubmit: () -> Void
    let onMic: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(text: $text, prompt: Text(listening ? "Говорите…" : "Плитка, Олег, договор, рулетка").foregroundColor(Theme.muted)) { Text("Поиск") }
                .font(.body).foregroundStyle(Theme.ink).tint(Theme.accent)
                .focused(focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
            if !text.isEmpty, !listening {
                key("xmark", "Очистить поиск") { Haptics.tap(); text = ""; focused.wrappedValue = true }
            } else {
                key(listening ? "stop.fill" : "mic", listening ? "Остановить" : "Сказать голосом", on: listening, action: onMic)
            }
        }
        .padding(.leading, 15).padding(.trailing, 4)
        .frame(minHeight: 52)
        .glassPanel(in: MaketPlate(), chip: true)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }

    private func key(_ symbol: String, _ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline.weight(.semibold)).foregroundStyle(on ? Theme.onAccent : Theme.ink)
                .frame(width: 44, height: 44)
                .background { if on { MaketPlate().fill(Theme.fill) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label.tr))
    }
}

private struct SearchChipFace: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .glassPanel(in: MaketPlate(), chip: true)
            .contentShape(Rectangle())
    }
}

/// Строка найденного: ролик или картинка, название с подсветкой, пояснение; у человека справа — «Позвонить».
private struct SearchRow: View {
    var picture: URL? = nil
    var clip: String? = nil
    let symbol: String
    /// Уже переведено.
    let title: String
    let detail: String
    let query: String
    var phone: String? = nil
    let last: Bool
    let action: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            Button { action() } label: { face }.buttonStyle(PressScaleStyle(scale: 0.98))
            if let call {
                Button { Haptics.tap(); openURL(call) } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(Theme.ink)
                        .frame(width: 48, height: 48).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(verbatim: "Позвонить".tr + ": " + title))
            }
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private var call: URL? {
        let digits = (phone ?? "").filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        return digits.count >= 5 ? URL(string: "tel:" + digits) : nil
    }

    private var face: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(SearchMark.text(title, query: query)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if !detail.isEmpty { Text(SearchMark.text(detail, query: query)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if call == nil {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        if let picture {
            LocalThumbnail(url: picture, maxPixel: 200).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        } else if let clip {
            MaketShelfClipIcon(name: clip, size: 46)
        } else {
            GradientIconTile(symbol, size: 46)
        }
    }
}

/// «Спросить Нику про плитку · бесплатно» — тем, что в поле.
private struct SearchAskRow: View {
    let topic: String
    let action: () -> Void
    @ObservedObject private var consent = AIConsent.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var billing = BillingCenter.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                NikaOrb(size: 34, isOff: consent.record?.granted == false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: String(format: words.tr, topic)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if let price { Text(verbatim: price).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .softCard()
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .padding(.top, 4)
    }

    /// Имя помощника склоняется, поэтому три фразы.
    private var words: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Спросить Нику про «%@»"
        case .max: return "Спросить Макса про «%@»"
        case .custom: return "Спросить помощника про «%@»"
        }
    }

    private var price: String? {
        let price = billing.price(.question)
        switch price {
        case .free, .credits, .pack: return price.text
        case .loading, .failed, .atLaunch: return nil
        }
    }
}
