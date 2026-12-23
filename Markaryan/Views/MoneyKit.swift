import SwiftUI

// MARK: - Общее для экранов «Денег»: страница с шапкой, карточка «Потрачено», поле суммы, выбор статьи, напоминание
// Счёт и слова — Core (MoneyLedger+App.swift, PaymentMoments.swift): здесь только вид.

/// Страница «Денег»: шапка не уезжает с прокруткой — «Назад» и «Ещё» всегда под рукой. Главную кнопку экран ставит снаружи,
/// `.maketPinned`. `title` — русский ключ (или уже переведённое «Платёж 2»), `subtitle` — уже переведённая строка.
struct MoneyPage<Menu: View, Content: View>: View {
    private let title: String
    private let subtitle: String
    private let menu: Menu
    private let content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, subtitle: String = "", @ViewBuilder menu: () -> Menu, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.menu = menu()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 40)
                .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            MaketTopBar(title: title.tr, subtitle: subtitle, back: { dismiss() }) { menu }
                .padding(.horizontal, 16).padding(.bottom, 4)
                .readableWidth()
                .background { Theme.background.ignoresSafeArea(edges: .top) }
        }
        .screenBackground()
        .navigationTitle(title.tr)
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen(title)
    }
}

extension MoneyPage where Menu == EmptyView {
    init(_ title: String, subtitle: String = "", @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, menu: { EmptyView() }, content: content)
    }
}

// MARK: - «Потрачено 412 000 ₽ из 1 200 000 ₽»

/// Тёмная карточка: сумма целиком, линейка с отметкой «по графику к сегодняшнему дню», вывод слева и с чем сравниваем справа.
struct MoneyGaugeCard: View {
    let gauge: MoneyGauge
    /// Карточка нажимается — видно по стрелке.
    var chevron = false

    private var isBad: Bool {
        switch gauge.verdict {
        case .over, .estimateOver: return true
        case .unknown, .ahead, .fits: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Потрачено").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                Spacer(minLength: 8)
                if chevron { Image(systemName: "chevron.right").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onHeroMuted).accessibilityHidden(true) }
            }
            Text(verbatim: CalculationEngine.money(gauge.spent))
                .maketFont(40, .black, relativeTo: .largeTitle, digits: true).tracking(-1.6).foregroundStyle(Theme.onHero)
                .lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText(value: gauge.spent))
            if gauge.cap > 0 {
                ruler
                words
            }
            if let text = gauge.scheduleText { Text(text).font(.subheadline).foregroundStyle(Theme.onHeroMuted).fixedSize(horizontal: false, vertical: true) }
        }
        .maketHero()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var ruler: some View {
        MaketRuler(progress: gauge.share, over: isBad)
            .overlay {
                if let mark = gauge.scheduleShare {
                    GeometryReader { box in
                        Rectangle().fill(Theme.onHero).frame(width: 3, height: box.size.height + 8)
                            .position(x: min(max(box.size.width * mark, 2), box.size.width - 2), y: box.size.height / 2)
                    }
                }
            }
            .accessibilityHidden(true)
    }

    private var words: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { verdict; Spacer(minLength: 8); cap }
            VStack(alignment: .leading, spacing: 2) { verdict; cap }
        }
        .font(.subheadline.weight(.bold))
    }

    @ViewBuilder private var verdict: some View {
        if let text = gauge.verdictText { Text(text).foregroundStyle(isBad ? Theme.danger : Theme.accent).multilineTextAlignment(.leading) }
    }

    @ViewBuilder private var cap: some View {
        if let text = gauge.capText { Text(text).foregroundStyle(Theme.onHeroMuted) }
    }
}

// MARK: - Поле суммы

/// Крупное поле суммы со знаком валюты. Читает `MoneyText.input`: копейки, «12,500», «120 тыс».
struct MoneySumField: View {
    @Binding var text: String
    /// Русский ключ — для озвучивания экрана.
    var label = "Сумма"
    var isRefund = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if isRefund { Text(verbatim: "−").maketFont(36, .black, relativeTo: .largeTitle).foregroundStyle(Theme.ink) }
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .maketFont(36, .black, relativeTo: .largeTitle, digits: true).tracking(-1)
                .foregroundStyle(Theme.ink)
                .accessibilityLabel(Text(label.tr))
            Text(verbatim: CalculationEngine.currencySymbol).maketFont(28, .heavy, relativeTo: .title).foregroundStyle(Theme.muted)
        }
        .frame(minHeight: 56)
    }
}

/// Низ окна: одна жёлтая кнопка и причина над ней, пока нажать нельзя.
struct MoneySaveBar: View {
    var title = "Сохранить"
    var icon = "checkmark"
    /// Русский ключ.
    var reason: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reason { MaketDisabledReason(reason) }
            PrimaryButton(title: title, icon: icon, action: action).disabled(reason != nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Статья расходов кнопками

/// «Куда записать»: подсказка и последние выбранные — первыми, остальные — под «Все статьи». Ничего не выбрано заранее: раньше
/// чек молча уходил в первую статью списка.
struct ArticleChips: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selected: String?
    /// Название статьи, на которую похожа покупка.
    var suggested: String?
    @State private var showsAll = false
    @State private var naming = false
    @State private var newTitle = ""

    private static let short = 6

    private var choices: [ProjectBudgetItem] {
        var list = store.articleChoices(suggested: suggested)
        // Правят трату из выключенной статьи: своя статья видна всё равно.
        if let selected, !list.contains(where: { $0.id == selected }), let own = store.ledger.item(selected) { list.insert(own, at: 0) }
        return list
    }

    var body: some View {
        let all = choices
        let isLong = !showsAll && all.count > Self.short + 1
        let shown = isLong ? Array(all.prefix(Self.short)) + all.dropFirst(Self.short).filter { $0.id == selected } : all
        ContractFlow {
            ForEach(shown) { chip($0) }
            if isLong {
                ContractChip("Все статьи", icon: "chevron.down") { withAnimation(.snappy) { showsAll = true } }
            } else {
                ContractChip("Новая статья", icon: "plus") { newTitle = ""; naming = true }
            }
        }
        .alert("Новая статья", isPresented: $naming) {
            TextField("Например, кухня", text: $newTitle)
            Button("Добавить") { add() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func chip(_ item: ProjectBudgetItem) -> some View {
        ContractChip(item.displayTitle, selected: item.id == selected) { selected = item.id }
    }

    private func add() {
        guard let id = store.changeMoney({ $0.addItem(newTitle) }) else { return }
        selected = id
        Haptics.success()
    }
}

// MARK: - Придёт ли напоминание

/// Строка про напоминание: что будет на самом деле, а если что‑то мешает — стрелка и касание, которое это исправляет.
struct ReminderLine: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    let text: String
    let fix: ReminderFix?
    /// Разрешение изменилось — экран считает состояние заново.
    let changed: (Bool?) -> Void

    var body: some View {
        if let fix {
            Button { Haptics.tap(); run(fix) } label: { face }.buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            face
        }
    }

    private var face: some View {
        HStack(spacing: 8) {
            Text(text).font(.subheadline.weight(fix == nil ? .regular : .semibold))
                .foregroundStyle(fix == nil ? Theme.muted : Theme.warning)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if fix != nil { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.warning).accessibilityHidden(true) }
        }
        .frame(minHeight: fix == nil ? 0 : 44)
        .contentShape(Rectangle())
    }

    private func run(_ fix: ReminderFix) {
        switch fix {
        case .ask:
            Task {
                changed(await MoneyReminders.ask())
                store.syncMoneyReminders()
            }
        case .phoneSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .appSettings: open(.notifications)
        }
    }
}

private struct ReminderPermission: ViewModifier {
    @Binding var allowed: Bool?
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .task { allowed = await MoneyReminders.allowed() }
            // Вернулись из настроек iPhone.
            .onChange(of: phase) { _, now in
                guard now == .active else { return }
                Task { allowed = await MoneyReminders.allowed() }
            }
    }
}

extension View {
    /// Держать `allowed` свежим: разрешены ли уведомления (nil — ещё не спрашивали).
    func tracksReminders(_ allowed: Binding<Bool?>) -> some View { modifier(ReminderPermission(allowed: allowed)) }
}

extension Date {
    /// «22 дек.».
    var moneyDay: String { formatted(.dateTime.day().month(.abbreviated)) }
}
