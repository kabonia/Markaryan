import SwiftUI

// MARK: - «Все функции»: один каталог с ценами, шагами и роликами
// Имена, места и цены — Core/AppCatalog, поиск — Core/AppSearch, «Что мне сейчас нужно?» — Core/FunctionAdvice.
// Касание плитки: у функции есть три шага — карточка с шагами, ценой и «Попробовать»; нет — сразу её экран.

struct AllFunctionsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var query = ""
    @State private var filter = Filter.all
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

    private enum Filter: Hashable {
        case all, free, section(AppFunction.Section)
    }

    private var pro: Bool { RoomScanView.lidarAvailable }
    private var asked: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                FunctionSearchField(text: $query)
                if asked.isEmpty { catalog } else { found }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .pageTitle("Все функции")
        .helperScreen("Все функции")
        .sheet(item: $card, onDismiss: go) { item in
            FunctionCard(item: item, title: item.shownTitle(whole: store.wholeTitle), needsPro: item.needsPro && !pro) { next = $0; card = nil }
        }
        .sheet(isPresented: $advising, onDismiss: go) {
            FunctionAdviceSheet(pro: pro) { next = $0; advising = false }
        }
    }

    private func go() {
        guard let place = next else { return }
        next = nil
        open(place)
    }

    /// Есть чему научить — карточка с шагами, иначе сразу экран.
    private func pick(_ item: AppFunction) {
        Haptics.tap()
        if item.lesson == nil { open(item.spot) } else { card = item }
    }

    // MARK: По разделам

    @ViewBuilder private var catalog: some View {
        chips
        if filter == .all { advice }
        switch filter {
        case .all:
            ForEach(AppFunction.Section.allCases) { part in
                SectionHeader(part.title, actionTitle: "Что для чего") { withAnimation(.snappy) { filter = .section(part) } }.padding(.top, 8)
                grid(AppCatalog.items(part, pro: pro))
            }
        // Раздел — строками: у каждой функции сказано, зачем она.
        case .free: rows(AppFunction.Section.allCases.flatMap { AppCatalog.items($0, pro: pro) }.filter(\.isFree))
        case .section(let part): rows(AppCatalog.items(part, pro: pro))
        }
        if filter == .all {
            HowItWorksCard().padding(.top, 8)
            MaketActionGroup {
                MaketActionRow(symbol: "play.rectangle", title: "Смотреть все ролики", detail: String(format: "%lld подряд, без звука".tr, AppCatalog.reel(pro: pro).count),
                               clip: "reel") { open(.clips()) }
            }
            .padding(.top, 8)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все", .all)
                chip("Бесплатные", .free)
                ForEach(AppFunction.Section.allCases) { part in chip(part.title, .section(part)) }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func chip(_ title: String, _ value: Filter) -> some View {
        GlassChip(title, selected: filter == value) { withAnimation(.snappy) { filter = value } }
    }

    private var advice: some View {
        Button { Haptics.tap(); advising = true } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Что мне сейчас нужно?").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Два вопроса — три функции").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .padding(16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func grid(_ items: [AppFunction]) -> some View {
        FunctionGrid(items: items, whole: store.wholeTitle, pro: pro, pick: pick)
    }

    // MARK: Нашли по слову

    @ViewBuilder private var found: some View {
        let result = AppSearch.shared.functions(asked)
        if result.items.isEmpty {
            MaketEmptyState.nothingFound(query)
            Text("Частые дела").sectionTitleStyle().padding(.top, 8)
            grid(AppSearch.popular.compactMap { AppCatalog.function($0) })
        } else {
            if result.similar { Text("Точно такого нет. Похожее:").captionStyle() }
            rows(result.items)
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

extension AppFunction {
    /// Три шага функции — из её ролика; у вкладок, списков и настроек их нет.
    var lesson: ShowcaseItem? { showcase.flatMap { id in ShowcaseItem.all.first { $0.id == id } } }
    /// Не тратит кредиты никогда: ни сразу, ни «цена перед запуском».
    var isFree: Bool { price == nil }
}

// MARK: - Сетка

/// Плитки функций по четыре в ряд: ролик, имя, цена. На крупном шрифте — по две, на iPad — по шесть.
private struct FunctionGrid: View {
    let items: [AppFunction]
    let whole: String
    let pro: Bool
    let pick: (AppFunction) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width

    private var perRow: Int { typeSize > .xLarge ? 2 : (width == .regular ? 6 : 4) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .top), count: perRow), spacing: 16) {
            ForEach(items) { item in
                Button { pick(item) } label: { cell(item) }.buttonStyle(PressScaleStyle(scale: 0.95))
            }
        }
    }

    private func cell(_ item: AppFunction) -> some View {
        let title = item.shownTitle(whole: whole).tr
        return VStack(spacing: 0) {
            FunctionPicture(item: item, radius: 20)
            VStack(spacing: 2) {
                Text(title).maketFont(13, .semibold, relativeTo: .footnote).tracking(-0.3).foregroundStyle(Theme.ink)
                    .lineLimit(title.wordLines == 1 ? 1 : 3).minimumScaleFactor(0.8)
                FunctionPriceWord(item: item, needsPro: item.needsPro && !pro)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 7).padding(.horizontal, -3)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(item.note.tr))
    }
}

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

/// Цена функции одним словом под именем: «бесплатно» — тихо, кредиты — жёлтым.
private struct FunctionPriceWord: View {
    let item: AppFunction
    let needsPro: Bool
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared

    var body: some View {
        let (text, paid) = word
        Text(verbatim: text).font(.caption.weight(.semibold)).foregroundStyle(paid ? Theme.accent : Theme.muted)
            .lineLimit(2).minimumScaleFactor(0.75)
    }

    private var word: (String, Bool) {
        if needsPro { return ("нужен iPhone Pro".tr, false) }
        if item.isOff { return ("временно не работает".tr, false) }
        if item.isPricedAtLaunch { return ("за кредиты".tr, true) }
        guard let work = item.work else { return ("бесплатно".tr, false) }
        switch billing.price(work) {
        case .free: return ("бесплатно".tr, false)
        case .loading, .failed, .atLaunch: return ("за кредиты".tr, true)
        case let price: return (price.text, true)
        }
    }
}

// MARK: - Карточка функции

/// Что это, сколько стоит и три шага. Снизу — «Попробовать» и ролик.
private struct FunctionCard: View {
    let item: AppFunction
    /// Русский ключ.
    let title: String
    let needsPro: Bool
    let open: (AppPlace) -> Void

    var body: some View {
        MaketFitSheet(guess: 620) {
            VStack(spacing: 14) {
                FunctionPicture(item: item, radius: 38, playing: true).frame(width: 148, height: 148)
                VStack(spacing: 4) {
                    Text(title.tr).maketFont(30, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(item.note.tr).font(.body).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if needsPro { MaketTag("нужен iPhone Pro", kind: .quiet) }
                    FunctionPriceTag(item: item)
                }
                if let lesson = item.lesson { FunctionSteps(steps: lesson.steps) }
                if item.price != nil {
                    Text("Не получится — кредиты вернутся").font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                VStack(spacing: 8) {
                    PrimaryButton(title: "Попробовать", icon: "arrow.right") { open(item.spot) }
                    if let clip = item.showcase {
                        Button { Haptics.tap(); open(.clips(clip)) } label: { SecondaryActionLabel(title: "Посмотреть ролик", icon: "play.fill") }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 16)
            .readableWidth(560)
        }
        .presentationDragIndicator(.visible)
        .helperScreen(title)
    }
}

/// Шаги функции строками: номер в жёлтом круге и что сделать.
struct FunctionSteps: View {
    let steps: [String]

    var body: some View {
        MaketActionGroup {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 14) {
                    Text(verbatim: String(index + 1)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 30).background(Theme.accentTint, in: Circle())
                    Text(step.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 13)
                .overlay(alignment: .bottom) { if index < steps.count - 1 { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                .accessibilityElement(children: .combine)
            }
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
private struct FunctionSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("Найти функцию", text: $text)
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
