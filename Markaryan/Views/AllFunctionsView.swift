import SwiftUI

// MARK: - «Все функции»: живые карточки по семи разделам
// Разделы и картинки — Core/LiveCatalog, имена, места и цены — Core/AppCatalog, поиск — Core/AppSearch, «Что мне сейчас нужно?» —
// Core/FunctionAdvice. Касание карточки: у платной и той, где есть чему научить, — большая картинка, цена и «Начать»; иначе сразу её экран.

struct AllFunctionsView: View {
    /// С какого раздела открыть: «Измерить: ещё 9» на «Главной».
    static var wish: LiveSection?

    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var query = ""
    @State private var section: LiveSection?
    /// Разделы, где развернули остальное.
    @State private var unfolded: Set<LiveSection> = []
    @State private var card: AppFunction?
    @State private var advising = AllFunctionsView.startsAdvising
    /// Что открыть, когда окно карточки или подбора закроется.
    @State private var next: AppPlace?

    /// Подбор открыт сразу — для снимка; в жизни закрыт.
    #if DEBUG
    static var startsAdvising = false
    #else
    private static let startsAdvising = false
    #endif

    private var pro: Bool { RoomScanView.lidarAvailable }
    private var asked: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if asked.isEmpty {
                    ForEach(LiveSection.allCases) { part in block(part).id(part) }
                    last
                } else {
                    VStack(alignment: .leading, spacing: 14) { found }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollPosition(id: $section, anchor: .top)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .screenBackground()
        .pageTitle("Все функции")
        .helperScreen("Все функции")
        .sheet(item: $card, onDismiss: go) { item in
            FunctionCard(item: item, title: item.shownTitle(whole: store.wholeTitle), needsPro: item.needsPro && !pro) { next = $0; card = nil }
        }
        .sheet(isPresented: $advising, onDismiss: go) {
            FunctionAdviceSheet(pro: pro) { next = $0; advising = false }
        }
        .task {
            guard let wish = Self.wish else { return }
            Self.wish = nil
            // Разделы ещё не разложены — прокрутка с первого кадра промахнётся.
            try? await Task.sleep(for: .milliseconds(60))
            section = wish
        }
    }

    private func go() {
        guard let place = next else { return }
        next = nil
        open(place)
    }

    /// Есть чему научить — карточка с картинкой и ценой, иначе сразу экран.
    private func pick(_ item: AppFunction) {
        Haptics.tap()
        if item.lesson == nil && item.isFree { open(item.spot) } else { card = item }
    }

    /// Поиск и разделы — всегда под рукой.
    private var top: some View {
        VStack(spacing: 10) {
            FunctionSearchField(text: $query).padding(.horizontal, 20).readableWidth()
            if asked.isEmpty { LiveSectionChips(section: $section) }
        }
        .padding(.vertical, 8)
        .background { Theme.background.ignoresSafeArea(edges: .top) }
    }

    // MARK: По разделам

    private func block(_ part: LiveSection) -> some View {
        let rest = LiveCatalog.rest(part)
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: part.name).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            LiveGrid(cards: LiveCatalog.cards(part), whole: store.wholeTitle, example: false) { card in
                if let item = AppCatalog.function(card.place) { pick(item) }
            }
            if !rest.isEmpty {
                if unfolded.contains(part) {
                    rows(rest)
                } else {
                    Button { Haptics.tap(); withAnimation(.snappy) { _ = unfolded.insert(part) } } label: {
                        SecondaryActionLabel(title: String(format: "Ещё в разделе: %lld".tr, rest.count), icon: "chevron.down")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
    }

    private var last: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "questionmark.circle", title: "Что мне сейчас нужно?", detail: "два вопроса — три функции", clip: "magic") { advising = true }
            MaketActionRow(symbol: "play.rectangle", title: "Смотреть все ролики", detail: String(format: "%lld подряд, без звука".tr, AppCatalog.reel(pro: pro).count),
                           clip: "reel") { open(.clips()) }
        }
    }

    // MARK: Нашли по слову

    @ViewBuilder private var found: some View {
        let result = AppSearch.shared.functions(asked), sums = AppSearch.shared.calculators(asked).items
        if result.items.isEmpty, sums.isEmpty {
            MaketEmptyState.nothingFound(query)
            Text("Частые дела").sectionTitleStyle().padding(.top, 8)
            LiveGrid(cards: AppSearch.popular.compactMap { LiveCatalog.card($0) }, whole: store.wholeTitle, example: false) { card in
                if let item = AppCatalog.function(card.place) { pick(item) }
            }
        } else {
            // Сами слова сказаны о калькуляторе, а функции лишь похожи — калькуляторы первыми.
            if result.match != .exact { calculators(sums) }
            if !result.items.isEmpty {
                if result.similar { Text("Точно такого нет. Похожее:").captionStyle() }
                rows(result.items)
            }
            if result.match == .exact { calculators(sums) }
        }
    }

    @ViewBuilder private func calculators(_ kinds: [CalculationKind]) -> some View {
        if !kinds.isEmpty {
            SectionHeader("Калькуляторы")
            MaketActionGroup {
                ForEach(kinds, id: \.self) { kind in
                    PlaceRow(.calculator(kind.rawValue), kind.icon, kind.title, kind.summary, last: kind == kinds.last)
                }
            }
        }
    }

    private func rows(_ items: [AppFunction]) -> some View {
        MaketActionGroup {
            ForEach(items) { item in
                AllFunctionsRow(item: item, title: item.shownTitle(whole: store.wholeTitle), needsPro: item.needsPro && !pro, query: asked,
                                last: item.id == items.last?.id)
            }
        }
    }
}

/// Разделы в ряд: касание прокручивает к разделу, прокрутка сама отмечает, где вы.
struct LiveSectionChips: View {
    @Binding var section: LiveSection?

    var body: some View {
        ScrollViewReader { line in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LiveSection.allCases) { part in
                        GlassChip(part.name, selected: part == (section ?? .measure)) { go(part) }.id(part)
                    }
                }
                .padding(.horizontal, 20)
            }
            // На iPad колонка уже экрана: ряд уходит за неё, а не обрывается посреди плашки.
            .scrollClipDisabled()
            .onChange(of: section) { _, now in withAnimation(.snappy) { line.scrollTo(now ?? .measure, anchor: .center) } }
        }
        .readableWidth()
    }

    /// Раздел, в котором уже стоим, — к его началу: то же значение прокрутку не двинет.
    private func go(_ part: LiveSection) {
        guard section == part else { return withAnimation(.easeInOut(duration: 0.45)) { section = part } }
        section = nil
        DispatchQueue.main.async { withAnimation(.easeInOut(duration: 0.45)) { section = part } }
    }
}

// MARK: - Живая карточка

/// Картинка функции на всю отведённую площадь: ролик или снимок.
struct LiveFace: View {
    let face: LiveCard.Face
    var playing = true

    var body: some View {
        switch face {
        case .clip(let name): MaketShelfClipFace(name: name, playing: playing)
        case .photo(let name): CarouselPhoto(name: name, maxPixel: 900)
        }
    }
}

/// Карточки функций по две в ряд, на iPad — до четырёх, ряды полные. `example` — под именем то, что уже готово в примере.
struct LiveGrid: View {
    let cards: [LiveCard]
    let whole: String
    let example: Bool
    let pick: (LiveCard) -> Void
    @Environment(\.horizontalSizeClass) private var width
    @ScaledMetric(relativeTo: .headline) private var tall: CGFloat = 172

    var body: some View {
        if width == .regular {
            VStack(spacing: 12) {
                ForEach(rows, id: \.first?.id) { row in HStack(spacing: 12) { buttons(row) } }
            }
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) { buttons(cards) }
        }
    }

    private func buttons(_ cards: [LiveCard]) -> some View {
        ForEach(cards) { card in
            Button { pick(card) } label: { face(card) }.buttonStyle(PressScaleStyle(scale: 0.96))
        }
    }

    /// Поровну: десять — 4, 3 и 3, шесть — 3 и 3.
    private var rows: [[LiveCard]] {
        let count = (cards.count + 3) / 4
        return (0..<count).map { Array(cards[(($0 * cards.count + count - 1) / count)..<((($0 + 1) * cards.count + count - 1) / count)]) }
    }

    private func face(_ card: LiveCard) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let item = AppCatalog.function(card.place)
        let title = item?.shownTitle(whole: whole).tr ?? ""
        return Color.clear.frame(maxWidth: .infinity).frame(height: min(tall, 260))
            .overlay { LiveFace(face: card.face) }
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.4), .init(color: Color.black.opacity(0.86), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .lineLimit(title.wordLines).minimumScaleFactor(0.75)
                    if example { Text(card.value.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent).lineLimit(1).minimumScaleFactor(0.7) }
                }
                .multilineTextAlignment(.leading)
                .padding(14)
            }
            // Самоцвета нет — функция бесплатная; на примере бесплатно всё.
            .overlay(alignment: .topTrailing) { if !example, let item { CreditBadge(item: item).padding(10) } }
            .clipShape(shape).contentShape(shape)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text((example ? card.line : item?.note ?? "").tr))
    }
}

extension AppFunction {
    /// Три шага функции — из её ролика; у вкладок, списков и настроек их нет.
    var lesson: ShowcaseItem? { showcase.flatMap { id in ShowcaseItem.all.first { $0.id == id } } }
    /// Не тратит кредиты никогда: ни сразу, ни «цена перед запуском».
    var isFree: Bool { price == nil }
}

// MARK: - Картинка и цена

/// Кадр функции квадратом; нет ролика — значок.
private struct FunctionPicture: View {
    let item: AppFunction
    var radius: CGFloat = 14
    var playing = false

    var body: some View {
        if let clip = item.clip {
            MaketShelfClipTile(name: clip, playing: playing, radius: radius)
        } else {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { Image(systemName: "gearshape").font(.title3.weight(.medium)).foregroundStyle(Theme.accent) }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

// MARK: - Карточка функции

/// Большая живая картинка, что это, сколько стоит и «Начать».
private struct FunctionCard: View {
    let item: AppFunction
    /// Русский ключ.
    let title: String
    let needsPro: Bool
    let open: (AppPlace) -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared

    private var face: LiveCard.Face { LiveCatalog.card(item.spot)?.face ?? .clip(item.clip ?? "magic") }
    /// «Начать · 4 кредита» — цена уже на кнопке, второй раз её не пишем.
    private var start: String { billing.priced("Начать", item) }

    var body: some View {
        MaketFitSheet(guess: 620) {
            VStack(spacing: 14) {
                Color.clear.frame(height: 300)
                    .overlay { picture }
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(title.tr).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(item.note.tr).font(.title3).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if needsPro { MaketTag("нужен iPhone Pro", kind: .quiet) }
                    if start == "Начать".tr { FunctionPriceTag(item: item) }
                }
                if item.price != nil {
                    Text("Не получится — кредиты вернутся").font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                Button { Haptics.tap(); open(item.spot) } label: { MaketButtonFace(title: start) }.buttonStyle(PressScaleStyle(scale: 0.98))
                if let clip = item.showcase { MaketLink("Как это работает") { open(.clips(clip)) } }
            }
            .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 16)
            .readableWidth(560)
        }
        .presentationDragIndicator(.visible)
        .helperScreen(title)
    }

    /// Ролик-значок (192 точки) во всю ширину размылся бы: берём похожий крупный, а нет его — значок в свою величину.
    @ViewBuilder private var picture: some View {
        if case .clip(let name) = face {
            let small = "shelf-" + name, large = LiveClips.large(small)
            if large == small { MaketShelfClipFace(name: name).frame(width: 200, height: 200).clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous)) } else { MaketClipPicture(clip: large) }
        } else {
            LiveFace(face: face)
        }
    }
}

// MARK: - «Что мне сейчас нужно?»

/// Два вопроса по одному, потом три функции: с какой начать и что дальше.
private struct FunctionAdviceSheet: View {
    @EnvironmentObject private var store: AppStore
    let pro: Bool
    let open: (AppPlace) -> Void
    @State private var stage: FunctionAdvice.Stage?
    @State private var worry: FunctionAdvice.Worry?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if stage == nil {
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                } else {
                    CircleGlassButton("chevron.left", label: "Назад") { withAnimation(.snappy) { if worry != nil { worry = nil } else { stage = nil } } }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 16)
            ScrollView {
                content.padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 24).readableWidth(560)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .screenBackground()
        .presentationDetents([.large])
        .helperScreen("Что мне сейчас нужно?")
    }

    @ViewBuilder private var content: some View {
        if let stage, let worry {
            result(FunctionAdvice.functions(stage, worry, pro: pro))
        } else if stage == nil {
            question(1, "Где вы сейчас?", FunctionAdvice.Stage.allCases.map { step in (step.title, { stage = step }) })
        } else {
            question(2, "Что беспокоит?", FunctionAdvice.Worry.allCases.map { step in (step.title, { worry = step }) })
        }
    }

    private func question(_ number: Int, _ title: String, _ answers: [(String, () -> Void)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "%lld из %lld".tr, number, 2)).font(.headline).foregroundStyle(Theme.accent)
            Text(title.tr).maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.1).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ForEach(answers, id: \.0) { answer in
                Button { Haptics.selection(); withAnimation(.snappy) { answer.1() } } label: {
                    Text(answer.0.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 31, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(number)
        .transition(.opacity)
    }

    private func result(_ items: [AppFunction]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Вам сейчас").maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.1).foregroundStyle(Theme.ink)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { Haptics.tap(); open(item.spot) } label: { face(item, order: ["Первым делом", "Потом", "И ещё"][min(index, 2)]) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if let first = items.first {
                PrimaryButton(title: "Начать с первого", icon: "arrow.right") { open(first.spot) }.padding(.top, 10)
            }
            Button { Haptics.tap(); withAnimation(.snappy) { stage = nil; worry = nil } } label: { SecondaryActionLabel(title: "Другие ответы", icon: "arrow.counterclockwise") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }

    private func face(_ item: AppFunction, order: String) -> some View {
        HStack(spacing: 14) {
            FunctionPicture(item: item, radius: 22, playing: true).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 2) {
                Text(order.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(item.shownTitle(whole: store.wholeTitle).tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(item.note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .softCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension AppFunction {
    /// «Вся квартира» у дома — «Весь дом»: на строке то же слово, что в заголовке экрана.
    func shownTitle(whole: String) -> String { spot == .objectMap ? whole : title }
}

/// Строка каталога: ролик, имя, зачем это, цена и «Пример».
private struct AllFunctionsRow: View {
    let item: AppFunction
    /// Русский ключ.
    let title: String
    /// На этом iPhone не работает.
    let needsPro: Bool
    let query: String
    let last: Bool
    @Environment(\.openPlace) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Haptics.tap(); open(item.spot) } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            foot.padding(.leading, 68)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    /// Метки и «Пример» в строку; не помещаются — метки столбиком, с крупным шрифтом столбиком всё: строка не шире карточки.
    private var foot: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { tags; Spacer(minLength: 0); example }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) { tags }
                Spacer(minLength: 0)
                example
            }
            VStack(alignment: .leading, spacing: 6) { tags; example }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var tags: some View {
        if needsPro { MaketTag("нужен iPhone Pro", kind: .quiet) }
        FunctionPriceTag(item: item)
    }

    @ViewBuilder private var example: some View {
        if let clip = item.showcase {
            Button { Haptics.tap(); open(.clips(clip)) } label: {
                Label("Пример", systemImage: "play.fill").font(.subheadline.weight(.semibold))
                    .lineLimit(1).fixedSize()
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .accessibilityLabel(Text(verbatim: "Пример".tr + ": " + title.tr))
        }
    }

    private var face: some View {
        HStack(alignment: .center, spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(SearchMark.text(title.tr, query: query)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(item.note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        if let clip = item.clip {
            MaketShelfClipIcon(name: clip, size: 56)
        } else {
            GradientIconTile("gearshape", size: 56)
        }
    }
}

/// Поле «Найти функцию» над каталогом.
struct FunctionSearchField: View {
    @Binding var text: String
    var prompt: LocalizedStringKey = "Найти функцию"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .font(.body).foregroundStyle(Theme.ink).tint(Theme.accent)
                .focused($focused).submitLabel(.search).autocorrectionDisabled()
            if !text.isEmpty {
                Button { Haptics.tap(); text = "" } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить поиск"))
            }
        }
        .padding(.leading, 15).padding(.trailing, 4)
        .frame(minHeight: 52)
        .fieldSurface()
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// Подсветка найденного — как маркером: все совпавшие слова, а не один кусок строки.
enum SearchMark {
    @MainActor static func text(_ title: String, query: String) -> AttributedString {
        var out = AttributedString(title)
        guard !query.isEmpty else { return out }
        for range in AppSearchMatch.query(query).highlights(in: title) {
            guard let from = AttributedString.Index(range.lowerBound, within: out), let to = AttributedString.Index(range.upperBound, within: out) else { continue }
            let mark: Color = Theme.fill.opacity(0.35)
            out[from..<to].backgroundColor = mark
        }
        return out
    }
}
