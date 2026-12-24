import SwiftUI

// MARK: - «Все функции»: один каталог с ценами и роликами
// Имена, места и цены — Core/AppCatalog, поиск — Core/AppSearch. Касание строки открывает функцию, «Пример» — её ролик.
// Отсюда же список берут «Помощь» и поддержка.

struct AllFunctionsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var query = ""
    /// Один раздел; nil — все подряд.
    @State private var section: AppFunction.Section?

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
        .navigationTitle("Все функции")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Все функции")
    }

    // MARK: По разделам

    @ViewBuilder private var catalog: some View {
        chips
        if section == nil {
            MaketActionGroup {
                MaketActionRow(symbol: "play.rectangle", title: "Смотреть все ролики", detail: String(format: "%lld подряд, без звука".tr, AppCatalog.reel(pro: pro).count),
                               clip: "reel") { open(.clips()) }
            }
        }
        ForEach(section.map { [$0] } ?? AppFunction.Section.allCases) { part in
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(part.title)
                rows(AppCatalog.items(part, pro: pro))
            }
            .padding(.top, 8)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                GlassChip("Все", selected: section == nil) { pick(nil) }
                ForEach(AppFunction.Section.allCases) { part in
                    GlassChip(part.title, selected: section == part) { pick(part) }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func pick(_ part: AppFunction.Section?) {
        Haptics.selection()
        withAnimation(.snappy) { section = part }
    }

    private func rows(_ items: [AppFunction]) -> some View {
        MaketActionGroup {
            ForEach(items) { item in
                AllFunctionsRow(item: item, title: item.shownTitle(whole: store.wholeTitle), needsPro: item.needsPro && !pro, query: asked,
                                last: item.id == items.last?.id)
            }
        }
    }

    // MARK: Нашли по слову

    @ViewBuilder private var found: some View {
        let result = AppSearch.shared.functions(asked)
        if result.items.isEmpty {
            MaketEmptyState.nothingFound(query)
            Text("Частые дела").sectionTitleStyle().padding(.top, 8)
            rows(AppSearch.popular.compactMap { AppCatalog.function($0) })
        } else {
            if result.similar { Text("Точно такого нет. Похожее:").captionStyle() }
            rows(result.items)
        }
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
