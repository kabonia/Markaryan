import SwiftUI

// MARK: - «Пример» в «Объектах»
// «Дом в соснах» — не объект, а место, где каждая функция уже сработала: смотри и пробуй бесплатно, своё не меняется. Что готово у
// каждой функции — Core/LiveCatalog.swift, где человек в примере — Core/ExampleHouse.swift.

/// Под своими объектами: дом и несколько функций с готовыми результатами.
struct ExampleShelf: View {
    @Environment(\.openPlace) private var open
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Пример").sectionTitleStyle().padding(.top, 14)
            Button { Haptics.tap(); open(.example) } label: { ExampleCover(note: "Все функции уже готовы, пробуйте бесплатно") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            LiveGrid(cards: LiveCatalog.taste.compactMap { LiveCatalog.card($0) }, whole: store.wholeTitle, example: true) { card in
                Haptics.tap()
                ExampleHouse.shared.open(card)
            }
            Button { Haptics.tap(); open(.example) } label: {
                SecondaryActionLabel(title: String(format: "Все %lld на примере".tr, LiveCatalog.cards.count), icon: "chevron.right")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }
}

/// Пустая вкладка: как она выглядит, когда ремонт идёт, — на примере.
struct ExampleHint: View {
    let places: [AppPlace]
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Пример").sectionTitleStyle().padding(.top, 14)
            LiveGrid(cards: places.compactMap { LiveCatalog.card($0) }, whole: store.wholeTitle, example: true) { card in
                Haptics.tap()
                ExampleHouse.shared.open(card)
            }
        }
        .padding(.bottom, 8)
    }
}

/// Дом вечером во всю ширину и одна строка, зачем он здесь.
private struct ExampleCover: View {
    let note: LocalizedStringKey
    @ScaledMetric(relativeTo: .title3) private var tall: CGFloat = 216

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return Color.clear.frame(maxWidth: .infinity).frame(height: min(tall, 320))
            .overlay { Image("house-lit").resizable().scaledToFill() }
            .clipped()
            .overlay { LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.35), .init(color: Color.black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(DemoVilla.name.tr).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.6)
                    Text(note).font(.body)
                }
                .foregroundStyle(Theme.onScene)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(18)
            }
            .overlay(alignment: .topLeading) { MaketTag("Пример, бесплатно", kind: .photo).padding(14) }
            .clipShape(shape).contentShape(shape)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Все функции на примере

struct ExampleView: View {
    @EnvironmentObject private var store: AppStore
    @State private var section: LiveSection?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(LiveSection.allCases) { part in
                    VStack(alignment: .leading, spacing: 12) {
                        if part == .measure { ExampleCover(note: "Всё уже сделано. Нажимайте и пробуйте").padding(.bottom, 8) }
                        Text(part.title.tr).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        LiveGrid(cards: LiveCatalog.cards(part), whole: store.wholeTitle, example: true) { card in
                            Haptics.tap()
                            ExampleHouse.shared.open(card)
                        }
                    }
                    .id(part)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollPosition(id: $section, anchor: .top)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            LiveSectionChips(section: $section).padding(.vertical, 8).background { Theme.background.ignoresSafeArea(edges: .top) }
        }
        .screenBackground()
        .pageTitle("Пример")
        .helperScreen("Пример «Дом в соснах»")
    }
}

// MARK: - Готовый результат

/// Функция уже сработала на «Доме в соснах»: что вышло и «Сделать у себя».
struct ExampleResultPage: View {
    /// Ключ места функции (`LiveCard.id`).
    let key: String

    private var card: LiveCard? { LiveCatalog.cards.first { $0.id == key } }

    var body: some View {
        if let card, let item = AppCatalog.function(card.place) {
            VStack(spacing: 0) {
                LiveFace(face: card.face)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    MaketTag("Пример, бесплатно", kind: .action)
                    Text(card.value.tr).maketFont(46, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.6).foregroundStyle(Theme.accent)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                    Text(card.line.tr).font(.title3).foregroundStyle(Theme.inkSecondary)
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 18)
            }
            .padding(.horizontal, 20).padding(.top, 8)
            .readableWidth(720)
            .screenBackground()
            .maketPinned { PrimaryButton(title: "Сделать у себя", icon: "arrow.right") { ExampleHouse.shared.own(card.place) } }
            .pageTitle(item.title)
            .helperScreen(item.title)
        } else {
            ExampleView()
        }
    }
}
