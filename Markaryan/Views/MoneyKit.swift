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
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 40)
                .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketHeader { MaketTopBar(title: title.tr, subtitle: subtitle, back: { dismiss() }) { menu } }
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

/// Сумма крупно по центру, под ней с чем сравниваем, линейка с отметкой «по графику к сегодняшнему дню» и вывод.
struct MoneyGaugeCard: View {
    let gauge: MoneyGauge

    private var isBad: Bool {
        switch gauge.verdict {
        case .over, .estimateOver: return true
        case .unknown, .ahead, .fits: return false
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Text("Потрачено").font(.body).foregroundStyle(Theme.muted)
            Text(verbatim: CalculationEngine.money(gauge.spent))
                .maketFont(58, .light, relativeTo: .largeTitle, digits: true).tracking(-2.6).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.4)
                .contentTransition(.numericText(value: gauge.spent))
            if gauge.cap > 0 {
                cap
                ruler.padding(.vertical, 12)
                verdict.font(.subheadline.weight(.semibold))
            }
            if let text = gauge.scheduleText { Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var ruler: some View {
        MaketRuler(progress: gauge.share, over: isBad)
            .overlay {
                if let mark = gauge.scheduleShare {
                    GeometryReader { box in
                        Rectangle().fill(Theme.ink).frame(width: 3, height: box.size.height + 8)
                            .position(x: min(max(box.size.width * mark, 2), box.size.width - 2), y: box.size.height / 2)
                    }
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var verdict: some View {
        if let text = gauge.verdictText { Text(text).foregroundStyle(isBad ? Theme.danger : Theme.accent) }
    }

    @ViewBuilder private var cap: some View {
        if let text = gauge.capText { Text(text).font(.body).foregroundStyle(Theme.muted) }
    }
}

// MARK: - Крупное число вверху страницы

/// «283,5 тыс. ₽» и под ним — что это: «впереди, платежей: 5».
struct MoneyBigSum: View {
    /// Уже переведены.
    let sum: String
    let note: String
    var isBad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: sum).maketFont(44, .light, relativeTo: .largeTitle, digits: true).tracking(-1.9).foregroundStyle(isBad ? Theme.danger : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Цвета долей на круге и полосе: первый — жёлтый, дальше спокойные.
enum MoneyShareTint {
    static func color(_ index: Int, dark: Bool) -> Color {
        let list: [UInt32] = dark ? [0xFFC400, 0xEAE4D8, 0xB98A55, 0x77777C] : [0xFFC400, 0x2B2D31, 0xB98A55, 0xA3A3A8]
        return Theme.rgb(list[index % list.count])
    }
}

/// Круг «на что ушло»: в середине сумма, справа статьи — сколько ушло и сколько по плану.
struct MoneyDonut: View {
    let spent: Double
    let shares: [MoneyLedger.Share]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
        layout {
            ring.frame(width: 156, height: 156)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Circle().fill(MoneyShareTint.color(index, dark: scheme == .dark)).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: share.item?.displayTitle ?? "Остальное".tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(verbatim: MoneyText.short(share.actual)).font(.headline.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(share.planned > 0 && share.actual > share.planned + 1 ? Theme.danger : Theme.ink)
                                if share.planned > 0 {
                                    Text(verbatim: String(format: "из %@".tr, MoneyText.short(share.planned))).font(.footnote).foregroundStyle(Theme.muted)
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
    }

    private var ring: some View {
        let total = max(shares.reduce(0) { $0 + $1.actual }, 1), gap = shares.count > 1 ? 0.012 : 0
        var start = 0.0
        let arcs = shares.map { share -> (from: Double, to: Double) in
            let from = start
            start += share.actual / total
            return (from + gap / 2, max(from + gap / 2 + 0.002, start - gap / 2))
        }
        return ZStack {
            ForEach(arcs.indices, id: \.self) { index in
                Circle().trim(from: arcs[index].from, to: arcs[index].to)
                    .stroke(MoneyShareTint.color(index, dark: scheme == .dark), style: StrokeStyle(lineWidth: 24, lineCap: .butt))
            }
            .rotationEffect(.degrees(-90)).padding(12)
            Text(verbatim: MoneyText.short(spent)).maketFont(22, .regular, relativeTo: .title3, digits: true).tracking(-0.7).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6).padding(30)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Потрачено".tr + " " + CalculationEngine.money(spent)))
    }
}

// MARK: - Поле суммы

/// Крупное поле суммы по центру со знаком валюты. Читает `MoneyText.input`: копейки, «12,500», «120 тыс».
struct MoneySumField: View {
    @Binding var text: String
    /// Русский ключ — для озвучивания экрана.
    var label = "Сумма"
    var isRefund = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if isRefund { Text(verbatim: "−").maketFont(48, .light, relativeTo: .largeTitle).foregroundStyle(Theme.ink) }
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .maketFont(52, .light, relativeTo: .largeTitle, digits: true).tracking(-2.2)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.trailing)
                .minimumScaleFactor(0.5)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(Text(label.tr))
            Text(verbatim: CalculationEngine.currencySymbol).maketFont(30, .light, relativeTo: .title).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .contentShape(Rectangle())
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
            if fix != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning).accessibilityHidden(true) }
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
