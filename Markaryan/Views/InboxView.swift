import SwiftUI

// MARK: - «Сообщения»: что ждёт вашего решения и что просто знать
// Дела — те же, что «Ждут вас» в «Работах» (Core/WorksWaiting.swift), новости — «Пока вас не было» (Core/HomeHouse.swift) за
// неделю. «Разобрать за минуту» показывает дела по одному на весь экран: сделать сейчас или отложить.

struct InboxView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var items: [WaitingItem] = []
    @State private var sorting = false

    private static let span: TimeInterval = 7 * 86_400

    private var news: [HomeStory] {
        HomeStory.list(store.objectWorks, tasks: store.projectTasks, since: Date().addingTimeInterval(-Self.span))
    }

    var body: some View {
        let news = self.news
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if items.isEmpty, news.isEmpty {
                    MaketEmptyState(symbol: "checkmark", title: "Всё разобрано", text: "Просьбы мастеров, платежи и сроки появятся здесь.")
                }
                if items.count > 1 { sortCard }
                if !items.isEmpty { questions }
                if !news.isEmpty {
                    SectionHeader("Просто знать").padding(.top, 8)
                    MaketActionGroup { ForEach(news) { row($0, last: $0.id == news.last?.id) } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle(Text("Сообщения"))
        .helperScreen("Сообщения")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptics.tap(); open(.notifications) } label: { Image(systemName: "gearshape").font(.body.weight(.semibold)).foregroundStyle(Theme.ink) }
                    .accessibilityLabel(Text("Уведомления"))
            }
        }
        .task(id: store.activeProjectID) { await load() }
        .fullScreenCover(isPresented: $sorting, onDismiss: { Task { await load() } }) {
            InboxDeck(items: items) { place in
                sorting = false
                guard let place else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(420))
                    open(place)
                }
            }
        }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "deck" { Task { await load(); HomeDemo.sheet = nil; sorting = true } } }
        #endif
    }

    private func load() async {
        await PurchaseFacts.shared.refresh(store)
        items = store.waiting(purchase: PurchaseFacts.shared.waiting(store.activeProjectID ?? AppStore.looseWorkID))
    }

    /// Стопка снимков и слова: разобрать всё подряд, не ища по списку.
    private var sortCard: some View {
        Button { Haptics.tap(); sorting = true } label: {
            HStack(spacing: 18) {
                ZStack {
                    ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                        InboxPicture(item: item, playing: false).frame(width: 78, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .rotationEffect(.degrees(Double(index) * 7 - 5)).offset(x: CGFloat(index) * 7)
                            .shadow(color: Color.black.opacity(0.35), radius: 6, y: 2)
                    }
                }
                .frame(width: 104, height: 100)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Разобрать за минуту").maketFont(22, .semibold, relativeTo: .title3).tracking(-0.6).foregroundStyle(Theme.ink)
                    Text(verbatim: String(format: "дел: %lld, по одному".tr, items.count)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var stacked: Bool { typeSize.isBig }

    private func button(_ item: WaitingItem) -> some View {
        Text(verbatim: item.button).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1).fixedSize()
    }

    private var questions: some View {
        MaketActionGroup {
            ForEach(items) { item in
                PlaceLink(place: AppPlace(item.target)) {
                    HStack(spacing: 12) {
                        InboxPicture(item: item, playing: false).frame(width: 50, height: 50).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(stacked ? 4 : 3)
                            if !item.subtitle.isEmpty {
                                Text(verbatim: item.subtitle).font(.subheadline).foregroundStyle(item.urgency == .overdue ? Theme.danger : Theme.muted).lineLimit(stacked ? 4 : 2)
                            }
                            // Крупный шрифт: кнопка справа оставляла названию полслова — ставим её под ним.
                            if stacked { button(item).padding(.top, 4) }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !stacked { button(item) }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { if item.id != items.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    private func row(_ item: HomeStory, last: Bool) -> some View {
        MaketActionRow(symbol: item.clip == "crew" ? "checkmark" : "bubble.left", title: item.title,
                       detail: [item.who, item.date.formatted(.dateTime.day().month().hour().minute())].filter { !$0.isEmpty }.joined(separator: " · "),
                       separator: !last, clip: item.clip) { open(item.open) }
    }
}

/// Снимок дела: свой, если мастер его прислал, иначе ролик про это дело.
private struct InboxPicture: View {
    let item: WaitingItem
    var playing = true
    @EnvironmentObject private var store: AppStore

    private var photo: UUID? {
        let works = store.objectWorks
        switch item.target {
        case .remark(let id): return works.remark(id).flatMap { $0.afterPhoto ?? $0.beforePhoto }
        case .report(let id): return works.reports.first { $0.id == id }?.photos.first
        case .work(let id), .task(let id): return works.handover(id)?.photos.first
        default: return nil
        }
    }

    private var clip: String {
        switch item.kind {
        case .payment: return "home-receipt"
        case .act, .contract: return "home-contract"
        case .offers: return "home-smeta"
        case .event, .purchase: return "home-cart"
        case .acceptance: return "home-tape"
        default: return "home-crew"
        }
    }

    var body: some View {
        if let photo {
            Color.clear.overlay { ProjectPhotoByID(id: photo, maxPixel: playing ? 1400 : 300) }.clipped()
        } else {
            Color.clear.overlay { MaketClipPicture(clip: clip, playing: playing) }.clipped()
        }
    }
}

// MARK: - По одному делу на весь экран

/// Смахнули влево — «Позже», вправо или кнопка — открыть и решить. Дошли до конца — «Всё разобрано».
private struct InboxDeck: View {
    let items: [WaitingItem]
    let close: (AppPlace?) -> Void
    @State private var index = 0
    @State private var shift: CGFloat = 0
    /// Карточка ещё улетает: второе касание «Позже» пролистнуло бы дело, которого не видели.
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                CircleGlassButton("xmark", label: "Закрыть") { close(nil) }
                HStack(spacing: 5) {
                    ForEach(items.indices, id: \.self) { Capsule().fill($0 < index ? Theme.fill : Theme.track).frame(height: 4) }
                }
                .accessibilityHidden(true)
            }
            if items.indices.contains(index) {
                card(items[index]).id(items[index].id)
                    .offset(x: shift).rotationEffect(.degrees(Double(shift) / 26))
                    .gesture(DragGesture(minimumDistance: 12).onChanged { shift = $0.translation.width }.onEnded { drag in
                        if drag.translation.width < -110 { later() } else if drag.translation.width > 110 { decide(items[index]) } else { withAnimation(.snappy) { shift = 0 } }
                    })
                    .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                HStack(spacing: 10) {
                    MaketButton(title: "Позже", primary: false, fill: true) { later() }
                    Button { Haptics.tap(); decide(items[index]) } label: { MaketButtonFace(title: items[index].button, kind: .primary) }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                }
            } else {
                MaketEmptyState(symbol: "checkmark", title: "Всё разобрано", text: "Отложенное ждёт на вкладке «Мастера».", button: "Готово", icon: "checkmark", plain: true) { close(nil) }
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .readableWidth(560)
        .background { Theme.background.ignoresSafeArea() }
        .accessibilityAction(.escape) { close(nil) }
    }

    private func card(_ item: WaitingItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        return Color.clear
            .overlay { InboxPicture(item: item) }
            .overlay { LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.4), .init(color: Color.black.opacity(0.88), location: 0.85)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if item.urgency == .overdue {
                        Text("Срок прошёл").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneDanger)
                    } else if item.urgency == .today {
                        Text("Сейчас").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent)
                    }
                    Text(verbatim: item.title).maketFont(30, .semibold, relativeTo: .title).tracking(-0.9).lineLimit(3).minimumScaleFactor(0.7)
                    if !item.subtitle.isEmpty { Text(verbatim: item.subtitle).font(.body).opacity(0.85).lineLimit(4) }
                }
                .foregroundStyle(Theme.onScene).padding(24)
            }
            .clipShape(shape).contentShape(shape)
            .accessibilityElement(children: .combine)
    }

    private func later() {
        guard !moving else { return }
        moving = true
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.18)) { shift = -500 }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 180))
            shift = 0
            withAnimation(.snappy) { index += 1 }
            moving = false
        }
    }

    private func decide(_ item: WaitingItem) { close(AppPlace(item.target)) }
}
