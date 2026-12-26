import SwiftUI

// MARK: - Вкладка «Главная»
// Всегда одна и та же — у новичка и в разгар ремонта: живой дом с окнами, одно жёлтое дело и живые карточки. Начатое, задачи и
// напоминания сюда не попадают: они в «Объектах», «Деньгах» и «Мастерах». Сам дом — HomeHouseScene.swift.

struct HomeRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.scenePhase) private var phase
    /// «Простой вид» — включают в «Профиле»: одно дело, четыре большие кнопки и ничего больше.
    @AppStorage(HomeSimple.key) private var simple = false
    @State private var peek: HomePeek?
    /// Окно, к которому подлетает снимок, пока открывается ролик.
    @State private var zoom: Int?

    var body: some View {
        PhotoTabPage(tab: .home, shows: !simple) {
            HomeHouse(zoom: zoom, active: phase == .active && peek == nil && zoom == nil) { fly(to: $0) }
        } column: {
            if simple {
                HomeSimple(choice: NextStep.active(store)) { withAnimation(.snappy) { simple = false } }
            } else {
                HomeDeals { present(HomePeek(window: $0)) }
            }
        }
        // Пока открыт ролик, карточки под ним стоят: плееров на телефоне не бесконечно.
        .environment(\.clipsPaused, peek != nil)
        .helperScreen("Главная")
        // «Дальше», число у «Мастеров» и «пуст ли объект» знают о покупках только отсюда: список лежит файлом.
        .task(id: store.activeProjectID) { await PurchaseFacts.shared.refresh(store) }
        .fullScreenCover(item: $peek) { item in
            HomePeekView(start: item) { leave(to: $0) }.presentationBackground(.clear)
        }
        #if DEBUG
        .onAppear { if let window = HomeDemo.open { HomeDemo.open = nil; present(HomePeek(window: window)) } }
        #endif
    }

    // MARK: Окно

    /// Камера подлетает к окну, и за ним открывается ролик.
    private func fly(to window: Int) {
        guard peek == nil, zoom == nil else { return }
        Haptics.tap()
        guard !UIAccessibility.isReduceMotionEnabled else { return present(HomePeek(window: window)) }
        withAnimation(.easeInOut(duration: 0.55)) { zoom = window }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            present(HomePeek(window: window))
        }
    }

    /// Ролик проявляется сам, без выезда снизу.
    private func present(_ next: HomePeek?) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { peek = next }
    }

    private func leave(to place: AppPlace?) {
        present(nil)
        withAnimation(.easeInOut(duration: 0.45)) { zoom = nil }
        guard let place else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            open(place)
        }
    }
}

// MARK: - Под домом

/// Одно жёлтое дело и живые карточки в ряд; последняя — «Все функции».
private struct HomeDeals: View {
    /// Показать ролик за этим окном.
    let look: (Int) -> Void
    @Environment(\.openPlace) private var open
    /// Карточка растёт вместе со шрифтом.
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 148
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.heroShort) private var short

    /// Низ карточки уходит под вкладки — подпись стоит сверху, чтобы её было видно без прокрутки.
    private var high: Bool { short || type.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 14) {
            Text(verbatim: "Что сделаем сегодня?".tr.held).maketFont(31, .semibold, relativeTo: .largeTitle).tracking(-1.05).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            start
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(HomeWindow.cards, id: \.window) { card in
                        Button { Haptics.tap(); look(card.window) } label: { live(HomeWindow.all[card.window].clip, card.title) }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                    Button { Haptics.tap(); open(.allFunctions) } label: { all }.buttonStyle(PressScaleStyle(scale: 0.96))
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
            .padding(.top, 4)
        }
    }

    /// Жёлтая кнопка в две строки: что сделать и сколько это займёт.
    private var start: some View {
        Button { Haptics.tap(); open(AppPlace(FirstRun.advised(.this))) } label: {
            VStack(spacing: 1) {
                Text("Снять комнату").maketFont(20, .semibold, relativeTo: .title3).tracking(-0.4)
                Text("2 минуты, бесплатно").font(.subheadline.weight(.medium))
            }
            .padding(.vertical, 9)
            .maketButtonPlate(.primary)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func live(_ clip: String, _ title: String) -> some View {
        Color.clear.frame(width: side, height: side * 1.24)
            .overlay { HomeWindowClip(clip: clip) }
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.42), .init(color: Color.black.opacity(0.8), location: 1)],
                               startPoint: high ? .bottom : .top, endPoint: high ? .top : .bottom)
            }
            .overlay(alignment: high ? .topLeading : .bottomLeading) {
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.leading)
                    .lineLimit(3).minimumScaleFactor(0.8).padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .combine)
    }

    private var all: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.grid.2x2").font(.title2.weight(.medium)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text("Все функции").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(width: side, height: side * 1.24)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
