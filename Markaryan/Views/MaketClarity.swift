import SwiftUI

// MARK: - «Набор понятности»
// Общие детали, которыми по всему приложению заменяются спрятанные и неподписанные кнопки: выбор варианта с пояснением,
// переключатель режима с подписью, кнопка инструмента «значок + слово», строка действия вместо пункта меню «…»,
// закрываемая подсказка, «i» у непонятного слова, блок «Что дальше» и причина под недоступной кнопкой.
// Строки — русские ключи: компоненты переводят их сами (`.tr`), снаружи пишут обычный литерал без `.tr`
// (уже переведённая строка тоже годится — лишний перевод её не меняет). Отклик Haptics компоненты дают сами.
// Цвета — только токены `Theme`: «Шёлк» и «Эспрессо» переключаются сами. Зона касания везде не меньше 44 pt.

// MARK: - Тон: где стоит компонент

/// Где стоит компонент — от этого зависят подложка и цвет текста.
enum MaketClarityTone {
    /// На странице и в листах: карточки и цвета `Theme`.
    case page
    /// Поверх 3D, фото и видео: светлое стекло и тёмный текст — как рельс студии и подсказки скана.
    case overlay
    /// Поверх камеры рядом с тёмными кнопками (`CircleGlassButton(…, tone: .dark)`): тёмное стекло и светлый текст.
    case overlayDark
}

fileprivate extension MaketClarityTone {
    /// Тон стекла подложки.
    var glass: GlassTone { self == .overlayDark ? GlassTone.dark : GlassTone.light }
    /// Цвет пояснений: на странице — `muted`, на стекле — плотнее, чтобы читалось на любом фоне.
    var detailInk: Color { self == .page ? Theme.muted : Theme.inkSecondary }
}

/// Тёмный тон: содержимое берёт «вечерние» значения токенов `Theme` (светлый текст, мятный акцент) — на тёмном стекле
/// оно читается в обеих темах. У остальных тонов тема экрана остаётся как есть.
private struct MaketClarityScheme: ViewModifier {
    let tone: MaketClarityTone
    @Environment(\.colorScheme) private var scheme

    init(tone: MaketClarityTone) {
        self.tone = tone
    }

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, tone == .overlayDark ? ColorScheme.dark : scheme)
    }
}

/// Подложка карточки по тону: на странице — обычная карточка, поверх 3D и камеры — стекло с размытием.
private struct MaketClarityCard: ViewModifier {
    let radius: CGFloat
    let tone: MaketClarityTone

    @ViewBuilder func body(content: Content) -> some View {
        if tone == .page {
            content.softCard(radius: radius)
        } else {
            content.glassCard(radius: radius, tone: tone.glass)
        }
    }
}

/// Подложка мелкой плашки (кнопка инструмента, рельс, переключатель): на странице — стеклянная панель с волосяной
/// линией, поверх 3D и камеры — стекло с размытием. `shown: false` — без подложки (деталь стоит внутри общей плашки).
private struct MaketClarityChipPlate: ViewModifier {
    let radius: CGFloat
    let tone: MaketClarityTone
    var shown = true

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if !shown {
            content
        } else if tone == .page {
            content
                .glassPanel(in: shape, chip: true)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        } else {
            content.glassSurface(in: shape, tone: tone.glass)
        }
    }
}

fileprivate extension StatusTag.Kind {
    /// Цвет текста метки и значения справа.
    var clarityInk: Color {
        switch self {
        case .accent: return Theme.accentDeep
        case .success: return Theme.success
        case .warning: return Theme.warning
        case .danger: return Theme.danger
        case .info: return Theme.sky
        case .neutral: return Theme.muted
        case .assistant: return Theme.assistant
        }
    }

    /// Подложка метки.
    var clarityFill: Color {
        switch self {
        case .accent: return Theme.accentTint
        case .assistant: return Theme.assistantTint
        case .neutral: return Theme.panelRaised
        case .success: return Theme.success.opacity(0.12)
        case .warning: return Theme.warning.opacity(0.12)
        case .danger: return Theme.danger.opacity(0.12)
        case .info: return Theme.sky.opacity(0.12)
        }
    }
}

/// Короткая метка у названия: «Советуем», «бесплатно», «2 кредита», «нужен iPhone Pro». В одну строку; не влезает
/// (очень крупный шрифт) — мельчает, а не вылезает за карточку.
private struct MaketClarityBadge: View {
    let title: String
    let kind: StatusTag.Kind

    var body: some View {
        Text(title.tr)
            .font(.caption.weight(.bold))
            .foregroundStyle(kind.clarityInk)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(kind.clarityFill, in: Capsule())
    }
}

/// Название и метка в строку; не влезают (длинный язык, крупный шрифт) — метка под названием.
private struct MaketClarityTitle: View {
    let title: String
    let badge: String?
    let badgeKind: StatusTag.Kind
    let ink: Color

    var body: some View {
        if let badge, !badge.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleText
                    MaketClarityBadge(title: badge, kind: badgeKind).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                    MaketClarityBadge(title: badge, kind: badgeKind)
                }
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(title.tr)
            .font(.headline)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Причина «почему недоступно»: замок и текст вместо пояснения.
private struct MaketClarityReason: View {
    let text: String
    let tone: MaketClarityTone
    var symbol = "lock.fill"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
            Text(text.tr)
                .font(.footnote.weight(.medium))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone.detailInk)
    }
}

// MARK: - 1. Выбор варианта

/// Один вариант: способ, режим или путь. Все строки — русские ключи.
struct MaketChoice<ID: Hashable>: Identifiable {
    let id: ID
    /// SF Symbol.
    let symbol: String
    /// Название — одно‑три слова.
    let title: String
    /// Одна‑две строки: что даёт и когда выбирать.
    let detail: String
    /// Метка у названия: «Советуем», «бесплатно», «2 кредита», «нужен iPhone Pro».
    var badge: String?
    /// Цвет метки: `.accent` — совет, `.success` — бесплатно, `.assistant` — платно или ИИ, `.neutral` — требование.
    var badgeKind: StatusTag.Kind
    /// Почему вариант недоступен и что сделать; nil — доступен. Показывается вместо пояснения.
    var disabledReason: String?
    /// Ключ цены `BillingCenter` («vision», «imageEdit», «smeta»…): под пояснением появится цена с сервера.
    var priceKind: String?
    /// Цвет значка.
    var palette: IconPalette

    init(id: ID, symbol: String, title: String, detail: String, badge: String? = nil, badgeKind: StatusTag.Kind = .accent,
         disabledReason: String? = nil, priceKind: String? = nil, palette: IconPalette = .green) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.badge = badge
        self.badgeKind = badgeKind
        self.disabledReason = disabledReason
        self.priceKind = priceKind
        self.palette = palette
    }
}

/// Что стоит справа в карточке варианта.
private enum MaketChoiceMark {
    /// Отметка выбора: галочка у выбранного, пустой кружок у остальных.
    case radio(Bool)
    /// Замок — вариант недоступен.
    case locked
    /// Стрелка — нажатие сразу открывает.
    case chevron
}

/// Карточка варианта: значок в плитке, название с меткой, пояснение (или причина) и отметка справа.
private struct MaketChoiceBody: View {
    let symbol: String
    let title: String
    let detail: String
    let badge: String?
    let badgeKind: StatusTag.Kind
    let disabledReason: String?
    let priceKind: String?
    let palette: IconPalette
    let tone: MaketClarityTone
    let mark: MaketChoiceMark

    private var locked: Bool { disabledReason != nil }

    private var selected: Bool {
        if case .radio(true) = mark { return true }
        return false
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile(symbol, palette: palette, size: 46)
                .saturation(locked ? 0 : 1)
                .opacity(locked ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 4) {
                MaketClarityTitle(title: title, badge: badge, badgeKind: badgeKind, ink: locked ? Theme.muted : Theme.ink)
                caption
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            markView
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .modifier(MaketClarityCard(radius: 20, tone: tone))
        .overlay {
            if selected { shape.strokeBorder(Theme.accent, lineWidth: 2) }
        }
        .contentShape(shape)
        .modifier(MaketClarityScheme(tone: tone))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var caption: some View {
        if let disabledReason {
            MaketClarityReason(text: disabledReason, tone: tone)
        } else {
            if !detail.isEmpty {
                Text(detail.tr)
                    .font(.subheadline)
                    .foregroundStyle(tone.detailInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let priceKind {
                HubPriceCaption(kind: priceKind).padding(.top, 1)
            }
        }
    }

    /// Отметка справа стоит по центру значка (значок 46 pt).
    @ViewBuilder private var markView: some View {
        switch mark {
        case .radio(let on):
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.title3.weight(.semibold))
                .foregroundStyle(on ? Theme.accent : Theme.faint.opacity(0.6))
                .frame(minWidth: 26, minHeight: 46)
                .accessibilityHidden(true)
        case .locked:
            Image(systemName: "lock.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.faint)
                .frame(minWidth: 26, minHeight: 46)
                .accessibilityHidden(true)
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.faint)
                .frame(minWidth: 14, minHeight: 46)
                .accessibilityHidden(true)
        }
    }
}

/// Список карточек выбора: все варианты видны сразу, у каждого — что он даёт; выбранный — в акцентной рамке с галочкой,
/// недоступный — приглушён и с причиной вместо пояснения (нажатие на него ничего не выбирает).
/// `onPick` — после касания доступного варианта (уже выбранного — тоже).
struct MaketChoiceList<ID: Hashable>: View {
    private let choices: [MaketChoice<ID>]
    @Binding private var selection: ID
    private let tone: MaketClarityTone
    private let onPick: ((ID) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ choices: [MaketChoice<ID>], selection: Binding<ID>, tone: MaketClarityTone = .page, onPick: ((ID) -> Void)? = nil) {
        self.choices = choices
        self._selection = selection
        self.tone = tone
        self.onPick = onPick
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(choices) { choice in
                row(choice)
            }
        }
    }

    private func row(_ choice: MaketChoice<ID>) -> some View {
        let on: Bool = choice.id == selection
        let mark: MaketChoiceMark = choice.disabledReason != nil ? MaketChoiceMark.locked : MaketChoiceMark.radio(on)
        return Button {
            pick(choice)
        } label: {
            MaketChoiceBody(symbol: choice.symbol, title: choice.title, detail: choice.detail, badge: choice.badge,
                            badgeKind: choice.badgeKind, disabledReason: choice.disabledReason, priceKind: choice.priceKind,
                            palette: choice.palette, tone: tone, mark: mark)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: on)
    }

    private func pick(_ choice: MaketChoice<ID>) {
        guard choice.disabledReason == nil else {
            Haptics.warning()
            return
        }
        Haptics.selection()
        selection = choice.id
        onPick?(choice.id)
    }
}

/// Вид карточки «нажал — сразу открылось» (стрелка справа, без отметки выбора) — для `NavigationLink`, `Menu`, `ShareLink`.
/// С причиной `disabledReason` карточка приглушена, вместо стрелки — замок.
struct MaketChoiceCardLabel: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let badge: String?
    private let badgeKind: StatusTag.Kind
    private let disabledReason: String?
    private let priceKind: String?
    private let palette: IconPalette
    private let tone: MaketClarityTone

    init(symbol: String, title: String, detail: String, badge: String? = nil, badgeKind: StatusTag.Kind = .accent,
         disabledReason: String? = nil, priceKind: String? = nil, palette: IconPalette = .green,
         tone: MaketClarityTone = .page) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.badge = badge
        self.badgeKind = badgeKind
        self.disabledReason = disabledReason
        self.priceKind = priceKind
        self.palette = palette
        self.tone = tone
    }

    var body: some View {
        MaketChoiceBody(symbol: symbol, title: title, detail: detail, badge: badge, badgeKind: badgeKind,
                        disabledReason: disabledReason, priceKind: priceKind, palette: palette, tone: tone,
                        mark: disabledReason == nil ? MaketChoiceMark.chevron : MaketChoiceMark.locked)
    }
}

/// Карточка‑кнопка варианта «нажал — сразу действие»: значок, название, пояснение, стрелка. Для экранов, где у функции
/// несколько путей («Скан камерой», «По фото», «По размерам») и каждый открывается сразу.
/// С причиной `disabledReason` действие не вызывается — причина написана в самой карточке.
struct MaketChoiceCard: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let badge: String?
    private let badgeKind: StatusTag.Kind
    private let disabledReason: String?
    private let priceKind: String?
    private let palette: IconPalette
    private let tone: MaketClarityTone
    private let action: () -> Void

    init(symbol: String, title: String, detail: String, badge: String? = nil, badgeKind: StatusTag.Kind = .accent,
         disabledReason: String? = nil, priceKind: String? = nil, palette: IconPalette = .green,
         tone: MaketClarityTone = .page, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.badge = badge
        self.badgeKind = badgeKind
        self.disabledReason = disabledReason
        self.priceKind = priceKind
        self.palette = palette
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button {
            if disabledReason == nil {
                Haptics.tap()
                action()
            } else {
                Haptics.warning()
            }
        } label: {
            MaketChoiceCardLabel(symbol: symbol, title: title, detail: detail, badge: badge, badgeKind: badgeKind,
                                 disabledReason: disabledReason, priceKind: priceKind, palette: palette, tone: tone)
        }
        .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 4))
    }
}

// MARK: - 2. Переключатель режима

/// Переключатель режима «на месте» (режим камеры, вида, скана): 2–4 сегмента «значок + слово» и под ними строка‑пояснение
/// выбранного режима (`detail` варианта). Режим с `disabledReason` виден, но приглушён и с замком: касание показывает
/// причину на месте пояснения и ничего не переключает. Метка `badge` в сегментах не показывается.
/// На стекле (`.overlay`, `.overlayDark`) сегменты и пояснение стоят на одной плашке — читается на любом фоне.
/// `onPick` — после смены режима.
struct MaketModeSwitch<ID: Hashable>: View {
    private let modes: [MaketChoice<ID>]
    @Binding private var selection: ID
    private let tone: MaketClarityTone
    private let onPick: ((ID) -> Void)?
    @Namespace private var pill
    /// Недоступный режим, которого только что коснулись: его причина временно стоит на месте пояснения.
    @State private var refused: ID? = nil
    /// Счётчик отказов — перезапускает таймер, который возвращает пояснение выбранного режима.
    @State private var refusedTick: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ modes: [MaketChoice<ID>], selection: Binding<ID>, tone: MaketClarityTone = .page, onPick: ((ID) -> Void)? = nil) {
        self.modes = modes
        self._selection = selection
        self.tone = tone
        self.onPick = onPick
    }

    /// Значок над словом: когда сегментов четыре или шрифт крупный — иначе слова не помещаются в строку.
    private var stacked: Bool { modes.count >= 4 || typeSize >= DynamicTypeSize.xxLarge }
    private var trackRadius: CGFloat { stacked ? 18 : 26 }
    private var shownID: ID { refused ?? selection }

    var body: some View {
        VStack(alignment: .leading, spacing: tone == .page ? 8 : 6) {
            track
            captions
        }
        .padding(tone == .page ? 0 : 6)
        .modifier(MaketClarityChipPlate(radius: trackRadius + 6, tone: tone, shown: tone != .page))
        .modifier(MaketClarityScheme(tone: tone))
        .accessibilityElement(children: .contain)
        .onChange(of: selection) { _, _ in refused = nil }
        .task(id: refusedTick) {
            guard refused != nil else { return }
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            refused = nil
        }
    }

    private var track: some View {
        let shape = RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
        return HStack(spacing: 2) {
            ForEach(modes) { mode in
                segment(mode)
            }
        }
        .padding(4)
        .background {
            // На стекле дорожка — лёгкое затемнение внутри общей плашки.
            if tone != .page { shape.fill(Theme.ink.opacity(0.07)) }
        }
        .modifier(MaketClarityChipPlate(radius: trackRadius, tone: MaketClarityTone.page, shown: tone == .page))
    }

    private func segment(_ mode: MaketChoice<ID>) -> some View {
        let on: Bool = mode.id == selection
        let locked: Bool = mode.disabledReason != nil
        let ink: Color = on ? Theme.onAccent : (locked ? Theme.faint : Theme.ink)
        let layout: AnyLayout = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        let textFont: Font = stacked ? Font.caption.weight(.semibold) : Font.subheadline.weight(.semibold)
        let hint: String = (mode.disabledReason ?? mode.detail).tr
        return Button {
            pick(mode)
        } label: {
            layout {
                Image(systemName: mode.symbol)
                    .font(.subheadline.weight(.semibold))
                    .overlay(alignment: .topTrailing) {
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8, weight: .bold))
                                .offset(x: 7, y: -4)
                        }
                    }
                    .accessibilityHidden(true)
                Text(mode.title.tr)
                    .font(textFont)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: stacked ? 50 : 44)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: trackRadius - 4, style: .continuous)
                        .fill(Theme.accentGradient)
                        .shadow(color: Theme.accent.opacity(0.3), radius: 6, x: 0, y: 3)
                        .matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(mode.title.tr))
        .accessibilityValue(Text(verbatim: locked ? "Недоступно".tr : ""))
        .accessibilityHint(Text(hint))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Пояснения всех режимов лежат стопкой, видно одно: высота блока не прыгает при переключении.
    private var captions: some View {
        ZStack(alignment: .topLeading) {
            ForEach(modes) { mode in
                caption(mode)
                    .opacity(mode.id == shownID ? 1 : 0)
                    .accessibilityHidden(mode.id != shownID)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, tone == .page ? 4 : 8)
        .padding(.bottom, tone == .page ? 0 : 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: shownID)
    }

    @ViewBuilder private func caption(_ mode: MaketChoice<ID>) -> some View {
        if let reason = mode.disabledReason {
            MaketClarityReason(text: reason, tone: tone)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(mode.detail.tr)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(tone.detailInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let priceKind = mode.priceKind {
                    HubPriceCaption(kind: priceKind)
                }
            }
        }
    }

    private func pick(_ mode: MaketChoice<ID>) {
        if mode.disabledReason != nil {
            Haptics.warning()
            refused = mode.id
            refusedTick += 1
            return
        }
        refused = nil
        guard mode.id != selection else { return }
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { selection = mode.id }
        onPick?(mode.id)
    }
}

// MARK: - 3. Кнопка инструмента «значок + слово»

/// Размеры кнопки инструмента и рельса — чтобы экран мог оставить под них место.
enum MaketToolMetrics {
    /// Кнопка: 58 × 52 pt.
    static let width: CGFloat = 58
    static let height: CGFloat = 52
    /// Поля рельса вокруг кнопок и зазор между кнопками.
    static let railPadding: CGFloat = 4
    static let railSpacing: CGFloat = 2
    /// Ширина вертикального рельса: 66 pt.
    static let railWidth: CGFloat = 66
    /// Высота горизонтального ряда: 60 pt.
    static let rowHeight: CGFloat = 60

    /// Высота вертикального рельса из `count` кнопок.
    static func railHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * height + CGFloat(max(0, count - 1)) * railSpacing + railPadding * 2
    }

    /// Ширина горизонтального ряда из `count` кнопок.
    static func rowWidth(_ count: Int) -> CGFloat {
        CGFloat(count) * width + CGFloat(max(0, count - 1)) * railSpacing + railPadding * 2
    }
}

/// Вид кнопки инструмента без самой кнопки: значок сверху, короткое слово снизу — для `Menu { } label: { }`,
/// `NavigationLink` и `ShareLink` на рельсах и панелях поверх камеры и 3D.
/// `active` — инструмент включён (на стекле — акцентная заливка, на странице — мятная подложка);
/// `enabled: false` — приглушён; `standalone` — своя стеклянная плашка (кнопка стоит одна, не в `MaketToolRail`).
struct MaketToolLabel: View {
    private let symbol: String
    private let title: String
    private let active: Bool
    private let enabled: Bool
    private let tone: MaketClarityTone
    private let standalone: Bool
    /// Подпись 10,5 pt; с крупным шрифтом системы растёт до 12,5 pt — кнопка остаётся того же размера.
    @ScaledMetric(relativeTo: .caption2) private var captionSize: CGFloat = 10.5

    init(symbol: String, title: String, active: Bool = false, enabled: Bool = true, tone: MaketClarityTone = .overlay,
         standalone: Bool = false) {
        self.symbol = symbol
        self.title = title
        self.active = active
        self.enabled = enabled
        self.tone = tone
        self.standalone = standalone
    }

    private var ink: Color {
        if !enabled { return Theme.faint.opacity(0.75) }
        if active { return tone == .page ? Theme.accentDeep : Theme.onAccent }
        return Theme.ink
    }

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(height: 24)
                .accessibilityHidden(true)
            Text(title.tr)
                .font(.system(size: min(captionSize, 12.5), weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 3)
        .frame(width: MaketToolMetrics.width, height: MaketToolMetrics.height)
        .background { activeFill }
        .modifier(MaketClarityChipPlate(radius: 16, tone: tone, shown: standalone))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .modifier(MaketClarityScheme(tone: tone))
    }

    @ViewBuilder private var activeFill: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        if active && enabled {
            if tone == .page {
                shape.fill(Theme.accentTint)
            } else {
                shape.fill(Theme.accentGradient)
            }
        }
    }
}

/// Кнопка инструмента «значок сверху, слово снизу» — вместо кнопки с одним значком на рельсах и панелях поверх камеры и 3D.
/// `enabled: false` — приглушена и не нажимается; с `onDisabledTap` остаётся нажимаемой и вызывает его вместо действия
/// (покажите тост «почему недоступно»).
struct MaketToolButton: View {
    private let symbol: String
    private let title: String
    private let active: Bool
    private let enabled: Bool
    private let tone: MaketClarityTone
    private let standalone: Bool
    private let onDisabledTap: (() -> Void)?
    private let action: () -> Void

    init(symbol: String, title: String, active: Bool = false, enabled: Bool = true, tone: MaketClarityTone = .overlay,
         standalone: Bool = false, onDisabledTap: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.active = active
        self.enabled = enabled
        self.tone = tone
        self.standalone = standalone
        self.onDisabledTap = onDisabledTap
        self.action = action
    }

    var body: some View {
        Button {
            if enabled {
                Haptics.tap()
                action()
            } else if let onDisabledTap {
                Haptics.warning()
                onDisabledTap()
            }
        } label: {
            MaketToolLabel(symbol: symbol, title: title, active: active, enabled: enabled, tone: tone, standalone: standalone)
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .disabled(!enabled && onDisabledTap == nil)
        .accessibilityLabel(Text(title.tr))
        .accessibilityValue(Text(verbatim: enabled ? "" : "Недоступно".tr))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Рельс инструментов: общая стеклянная плашка для `MaketToolButton` и `MaketToolLabel` — столбиком (справа над 3D)
/// или в ряд (внизу над камерой). Размеры — в `MaketToolMetrics`. Кнопкам внутри задайте тот же `tone`.
struct MaketToolRail<Content: View>: View {
    private let axis: Axis
    private let tone: MaketClarityTone
    private let content: Content

    init(_ axis: Axis = .vertical, tone: MaketClarityTone = .overlay, @ViewBuilder content: () -> Content) {
        self.axis = axis
        self.tone = tone
        self.content = content()
    }

    private var railLayout: AnyLayout {
        if axis == .vertical { return AnyLayout(VStackLayout(spacing: MaketToolMetrics.railSpacing)) }
        return AnyLayout(HStackLayout(spacing: MaketToolMetrics.railSpacing))
    }

    var body: some View {
        railLayout {
            content
        }
        .padding(MaketToolMetrics.railPadding)
        .modifier(MaketClarityChipPlate(radius: 20, tone: tone))
        .modifier(MaketClarityScheme(tone: tone))
    }
}

// MARK: - 4. Строка действия

/// Вид строки действия без кнопки — для `NavigationLink`, `Menu` и `ShareLink`. Что есть что — см. `MaketActionRow`.
struct MaketActionRowLabel: View {
    private let symbol: String
    private let title: String
    private let detail: String?
    private let value: String?
    private let valueKind: StatusTag.Kind
    private let enabled: Bool
    private let disabledReason: String?
    private let priceKind: String?
    private let palette: IconPalette
    private let destructive: Bool
    private let chevron: Bool
    private let separator: Bool
    private let tone: MaketClarityTone

    init(symbol: String, title: String, detail: String? = nil, value: String? = nil, valueKind: StatusTag.Kind = .neutral,
         enabled: Bool = true, disabledReason: String? = nil, priceKind: String? = nil, palette: IconPalette = .green,
         destructive: Bool = false, chevron: Bool = true, separator: Bool = false, tone: MaketClarityTone = .page) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.value = value
        self.valueKind = valueKind
        self.enabled = enabled
        self.disabledReason = disabledReason
        self.priceKind = priceKind
        self.palette = palette
        self.destructive = destructive
        self.chevron = chevron
        self.separator = separator
        self.tone = tone
    }

    private var off: Bool { !enabled || disabledReason != nil }

    private var titleInk: Color {
        if off { return Theme.muted }
        return destructive ? Theme.danger : Theme.ink
    }

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr)
                    .font(.headline)
                    .foregroundStyle(titleInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                caption
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 11)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) {
            if separator {
                Rectangle().fill(Theme.hairline).frame(height: 0.75).padding(.leading, 52)
            }
        }
        .contentShape(Rectangle())
        .modifier(MaketClarityScheme(tone: tone))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        if destructive {
            MWCircleIcon(symbol: symbol, tint: off ? Theme.faint : Theme.danger, size: 40)
        } else {
            GradientIconTile(symbol, palette: palette, size: 40)
                .saturation(off ? 0 : 1)
                .opacity(off ? 0.55 : 1)
        }
    }

    @ViewBuilder private var caption: some View {
        if let disabledReason {
            MaketClarityReason(text: disabledReason, tone: tone)
        } else {
            if let detail, !detail.isEmpty {
                Text(detail.tr)
                    .font(.subheadline)
                    .foregroundStyle(tone.detailInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let priceKind {
                HubPriceCaption(kind: priceKind).padding(.top, 1)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if let value, !value.isEmpty {
            Text(value.tr)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(off ? Theme.faint : valueKind.clarityInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else if chevron && !off {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.faint)
                .accessibilityHidden(true)
        }
    }
}

/// Строка действия — то, что раньше пряталось в меню «…» или под «Поделиться»: значок, название, пояснение мелким
/// и справа значение (`value`: «PDF», «бесплатно», цена) или стрелка. Строки кладут в `MaketActionGroup`.
/// `disabledReason` — строка приглушена и не нажимается, причина стоит вместо пояснения; `enabled: false` — просто приглушена.
/// `priceKind` — цена с сервера под пояснением; `destructive` — красная («Удалить»); `chevron: false` — без стрелки
/// (действие выполняется сразу, никуда не ведёт); `separator` — волосяная линия снизу (у всех строк группы, кроме последней).
struct MaketActionRow: View {
    private let symbol: String
    private let title: String
    private let detail: String?
    private let value: String?
    private let valueKind: StatusTag.Kind
    private let enabled: Bool
    private let disabledReason: String?
    private let priceKind: String?
    private let palette: IconPalette
    private let destructive: Bool
    private let chevron: Bool
    private let separator: Bool
    private let tone: MaketClarityTone
    private let action: () -> Void

    init(symbol: String, title: String, detail: String? = nil, value: String? = nil, valueKind: StatusTag.Kind = .neutral,
         enabled: Bool = true, disabledReason: String? = nil, priceKind: String? = nil, palette: IconPalette = .green,
         destructive: Bool = false, chevron: Bool = true, separator: Bool = false, tone: MaketClarityTone = .page,
         action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.value = value
        self.valueKind = valueKind
        self.enabled = enabled
        self.disabledReason = disabledReason
        self.priceKind = priceKind
        self.palette = palette
        self.destructive = destructive
        self.chevron = chevron
        self.separator = separator
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            MaketActionRowLabel(symbol: symbol, title: title, detail: detail, value: value, valueKind: valueKind,
                                enabled: enabled, disabledReason: disabledReason, priceKind: priceKind, palette: palette,
                                destructive: destructive, chevron: chevron, separator: separator, tone: tone)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(!enabled || disabledReason != nil)
    }
}

/// Группа строк действий на одной подложке: на странице — карточка, поверх 3D и камеры — стекло.
/// Линии между строками — параметр `separator: true` у строк (или `MWDivider()` между ними).
struct MaketActionGroup<Content: View>: View {
    private let tone: MaketClarityTone
    private let content: Content

    init(tone: MaketClarityTone = .page, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 14).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .modifier(MaketClarityCard(radius: 22, tone: tone))
        .modifier(MaketClarityScheme(tone: tone))
    }
}

// MARK: - 5. Подсказка

/// Память закрытых подсказок `MaketHint`: ключи «hint.closed.<key>» в UserDefaults.
enum MaketHintStore {
    static let keyPrefix = "hint.closed."

    static func isClosed(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: keyPrefix + key)
    }

    static func close(_ key: String) {
        UserDefaults.standard.set(true, forKey: keyPrefix + key)
    }

    /// Показать одну подсказку заново.
    static func reset(_ key: String) {
        UserDefaults.standard.removeObject(forKey: keyPrefix + key)
    }

    /// Показать все подсказки заново (для «Профиль → Как пользоваться → Показать подсказки заново»).
    static func resetAll() {
        let defaults = UserDefaults.standard
        let names: [String] = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(keyPrefix) }
        for name in names {
            defaults.removeObject(forKey: name)
        }
    }
}

/// Подсказка‑плашка: лампочка, текст и крестик. С `key` закрытие запоминается (UserDefaults, «hint.closed.<key>») —
/// больше она не появится; без `key` — закрыта, пока экран открыт. `actionTitle` и `action` — ссылка‑действие под текстом
/// («Показать», «Открыть чертежи»). Закрытая подсказка места не занимает.
struct MaketHint: View {
    private let text: String
    private let key: String?
    private let symbol: String
    private let tone: MaketClarityTone
    private let actionTitle: String?
    private let action: (() -> Void)?
    @State private var closed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ text: String, key: String? = nil, symbol: String = "lightbulb.fill", tone: MaketClarityTone = .page,
         actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.text = text
        self.key = key
        self.symbol = symbol
        self.tone = tone
        self.actionTitle = actionTitle
        self.action = action
        var stored = false
        if let key { stored = MaketHintStore.isClosed(key) }
        self._closed = State(initialValue: stored)
    }

    var body: some View {
        if !closed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tone == .page ? Theme.accentDeep : Theme.accent)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(text.tr)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                    actionLink
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                closeButton
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
            .modifier(MaketHintPlate(tone: tone))
            .modifier(MaketClarityScheme(tone: tone))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    @ViewBuilder private var actionLink: some View {
        if let actionTitle, let action {
            Button {
                Haptics.tap()
                action()
            } label: {
                HStack(spacing: 3) {
                    Text(actionTitle.tr)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tapArea(7, .vertical)
        }
    }

    private var closeButton: some View {
        Button {
            close()
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(tone.detailInk)
                .frame(width: 26, height: 26)
                .background(Theme.ink.opacity(0.07), in: Circle())
                .tapArea(9)
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .accessibilityLabel(Text("Скрыть подсказку"))
    }

    private func close() {
        Haptics.tap()
        if let key { MaketHintStore.close(key) }
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86)) { closed = true }
    }
}

/// Подложка подсказки: на странице — мятная с тонкой акцентной линией, поверх 3D и камеры — стекло.
private struct MaketHintPlate: ViewModifier {
    let tone: MaketClarityTone

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if tone == .page {
            content
                .background(Theme.accentTint, in: shape)
                .overlay(shape.strokeBorder(Theme.accent.opacity(0.14), lineWidth: 1))
        } else {
            content.glassSurface(in: shape, tone: tone.glass)
        }
    }
}

// MARK: - 6. «i» рядом с непонятным словом

/// Маленькая кнопка «i» рядом с термином (LiDAR, DXF, HD): касание открывает объяснение простыми словами —
/// на iPhone компактным листом по высоте текста, на iPad поповером у кнопки. `title` — что объясняем, `text` — объяснение.
struct MaketInfoButton: View {
    private let title: String
    private let text: String
    private let tone: MaketClarityTone
    @State private var sheetShown = false
    @State private var popoverShown = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(_ title: String, text: String, tone: MaketClarityTone = .page) {
        self.title = title
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Button {
            Haptics.tap()
            if sizeClass == .regular {
                popoverShown = true
            } else {
                sheetShown = true
            }
        } label: {
            Image(systemName: "info.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tone.detailInk)
                .frame(width: 24, height: 24)
                .padding(tone == .page ? 0 : 4)
                .modifier(MaketClarityChipPlate(radius: 16, tone: tone, shown: tone != .page))
                .tapArea(10)
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .modifier(MaketClarityScheme(tone: tone))
        .accessibilityLabel(Text(verbatim: String(format: "Пояснение: %@".tr, title.tr)))
        .sheet(isPresented: $sheetShown) {
            MaketInfoSheet(title: title, text: text)
        }
        .popover(isPresented: $popoverShown) {
            MaketInfoCard(title: title, text: text)
                .padding(18)
                .frame(width: 340)
        }
    }
}

/// Заголовок и объяснение — содержимое листа и поповера «i».
private struct MaketInfoCard: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(title.tr)
                    .font(.title3.weight(.heavy))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(text.tr)
                .font(.body)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Лист «i» на iPhone: высота по содержимому, внизу «Понятно».
private struct MaketInfoSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss
    /// Высота содержимого; до первого замера — оценка.
    @State private var contentHeight: CGFloat = 0

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    private var fittedHeight: CGFloat { contentHeight > 0 ? contentHeight : 260 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MaketInfoCard(title: title, text: text)
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Text("Понятно")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.panelRaised, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 14)
            .background {
                GeometryReader { box in
                    Color.clear
                        .onAppear { contentHeight = box.size.height }
                        .onChange(of: box.size.height) { _, height in contentHeight = height }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.panel.ignoresSafeArea())
        .presentationDetents([.height(fittedHeight), .large])
        .presentationBackground(Theme.panel)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }
}

// MARK: - 7. Что дальше

/// Шаг блока «Что дальше»: значок, название, пояснение и действие. Строки — русские ключи.
struct MaketNextStep: Identifiable {
    let id: String
    /// SF Symbol.
    let symbol: String
    let title: String
    let detail: String
    /// Ключ цены `BillingCenter` для платного шага; nil — без цены.
    let priceKind: String?
    let action: () -> Void

    init(symbol: String, title: String, detail: String, priceKind: String? = nil, action: @escaping () -> Void) {
        self.id = symbol + "|" + title
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.priceKind = priceKind
        self.action = action
    }
}

/// Блок «Что дальше» на экране результата: 1–3 шага. Первый — заметная зелёная кнопка с пояснением, остальные — строки
/// со стрелкой. `prominent: false` — все шаги строками (на экране уже есть своя главная кнопка).
struct MaketNextSteps: View {
    private let steps: [MaketNextStep]
    private let title: String
    private let prominent: Bool
    private let tone: MaketClarityTone

    init(_ steps: [MaketNextStep], title: String = "Что дальше", prominent: Bool = true, tone: MaketClarityTone = .page) {
        self.steps = steps
        self.title = title
        self.prominent = prominent
        self.tone = tone
    }

    private var lead: MaketNextStep? { prominent ? steps.first : nil }
    private var rest: [MaketNextStep] { prominent ? Array(steps.dropFirst()) : steps }

    var body: some View {
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title.tr)
                    .font(.title3.weight(.heavy))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let lead {
                    leadButton(lead)
                    if let priceKind = lead.priceKind {
                        PaidNote(kind: priceKind)
                    }
                }
                if !rest.isEmpty {
                    rows
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(MaketClarityCard(radius: 22, tone: tone))
            .modifier(MaketClarityScheme(tone: tone))
        }
    }

    private var rows: some View {
        let list: [MaketNextStep] = rest
        return VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, step in
                MaketActionRow(symbol: step.symbol, title: step.title, detail: step.detail, priceKind: step.priceKind,
                               separator: index < list.count - 1, tone: tone, action: step.action)
            }
        }
    }

    private func leadButton(_ step: MaketNextStep) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            Haptics.tap()
            step.action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: step.symbol)
                    .font(.headline)
                    .frame(width: 38, height: 38)
                    .background(Theme.onAccent.opacity(0.16), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title.tr)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if !step.detail.isEmpty {
                        Text(step.detail.tr)
                            .font(.footnote.weight(.medium))
                            .opacity(0.88)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background {
                shape.fill(Theme.accentGradient)
                    .shadow(color: Theme.accent.opacity(0.32), radius: 12, x: 0, y: 8)
            }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 3))
    }
}

// MARK: - 8. Причина под недоступной кнопкой

/// Мелкая подпись под недоступной кнопкой: почему она недоступна и что сделать. `actionTitle` и `action` — ссылка
/// на следующий шаг («Добавить комнату», «Пополнить»). Поверх 3D и камеры подпись стоит на стекле.
struct MaketDisabledReason: View {
    private let text: String
    private let symbol: String
    private let tone: MaketClarityTone
    private let actionTitle: String?
    private let action: (() -> Void)?

    init(_ text: String, symbol: String = "info.circle", tone: MaketClarityTone = .page, actionTitle: String? = nil,
         action: (() -> Void)? = nil) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(text.tr)
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(tone.detailInk)
            actionLink
        }
        .padding(.horizontal, tone == .page ? 2 : 12)
        .padding(.vertical, tone == .page ? 0 : 8)
        .modifier(MaketClarityChipPlate(radius: 14, tone: tone, shown: tone != .page))
        .modifier(MaketClarityScheme(tone: tone))
    }

    @ViewBuilder private var actionLink: some View {
        if let actionTitle, let action {
            Button {
                Haptics.tap()
                action()
            } label: {
                HStack(spacing: 3) {
                    Text(actionTitle.tr)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tapArea(7, .vertical)
        }
    }
}

/// Кнопка с причиной: выключает её, приглушает и ставит под ней `MaketDisabledReason`. Причины нет — кнопка как обычно.
private struct MaketDisabledModifier: ViewModifier {
    let reason: String?
    let dims: Bool
    let tone: MaketClarityTone

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content
                .disabled(reason != nil)
                .opacity(reason != nil && dims ? 0.5 : 1)
            if let reason {
                MaketDisabledReason(reason, tone: tone)
            }
        }
    }
}

extension View {
    /// Недоступная кнопка с объяснением вместо молчаливого `.disabled`: `reason` (русский ключ) — почему недоступно
    /// и что сделать; nil — кнопка работает как обычно. `dims: false` — если кнопка сама сереет при `.disabled`
    /// (`PrimaryButton`).
    func maketDisabled(_ reason: String?, dims: Bool = true, tone: MaketClarityTone = .page) -> some View {
        modifier(MaketDisabledModifier(reason: reason, dims: dims, tone: tone))
    }
}

#if DEBUG
// MARK: - Витрина (только отладка)

/// Витрина «набора понятности»: каждый компонент во всех состояниях — на странице, на светлом стекле «как поверх 3D»
/// и на тёмном «как поверх камеры». Маршруты снимка: «clarity-kit» — всё подряд; «clarity-kit-<раздел>» — один раздел:
/// choice, switch, tools, rows, hints, next, overlay, camera. Тексты здесь — примеры, в каталог переводов их не вносят.
struct MaketClarityGallery: View {
    private let section: String?
    @State private var method = "camera"
    @State private var scanMode = "walls"
    @State private var look = "3d"
    @State private var overlayLook = "3d"
    @State private var cameraMode = "room"
    @State private var gridOn = true
    @State private var lightOn = false

    init(section: String? = nil) {
        self.section = section
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if shows("choice") { choiceBlock }
                if shows("switch") { switchBlock }
                if shows("tools") { toolsBlock }
                if shows("rows") { rowsBlock }
                if shows("hints") { hintsBlock }
                if shows("next") { nextBlock }
                if shows("overlay") { overlayBlock(tone: MaketClarityTone.overlay, dark: false, selection: $overlayLook) }
                if shows("camera") { overlayBlock(tone: MaketClarityTone.overlayDark, dark: true, selection: $cameraMode) }
            }
            .padding(.horizontal, 16).padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .screenBackground()
    }

    private func shows(_ name: String) -> Bool {
        section == nil || section == name
    }

    private func heading(_ text: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: text).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Text(verbatim: note).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
    }

    // MARK: Данные примеров

    private var scanChoices: [MaketChoice<String>] {
        [
            MaketChoice(id: "camera", symbol: "camera.viewfinder", title: "Скан камерой",
                        detail: "Обойдите комнату с телефоном — план готов за 2 минуты.", badge: "Советуем"),
            MaketChoice(id: "photo", symbol: "photo.on.rectangle.angled", title: "По фото",
                        detail: "ИИ соберёт комнату по 3–4 снимкам.", badge: "2 кредита", badgeKind: .assistant, palette: .violet),
            MaketChoice(id: "manual", symbol: "ruler", title: "По размерам",
                        detail: "Введите длину и ширину — хватит рулетки.", badge: "бесплатно", badgeKind: .success, palette: .amber),
            MaketChoice(id: "laser", symbol: "scope", title: "Точный скан",
                        detail: "Лазерный дальномер iPhone: точность до сантиметра.", badge: "нужен iPhone Pro", badgeKind: .neutral,
                        disabledReason: "На этом iPhone нет лазерного дальномера. Выберите «Скан камерой».", palette: .blue)
        ]
    }

    private var scanModes: [MaketChoice<String>] {
        [
            MaketChoice(id: "walls", symbol: "square.dashed", title: "Стены", detail: "Быстро: только стены, двери и окна — для плана и сметы."),
            MaketChoice(id: "full", symbol: "cube.transparent", title: "С мебелью", detail: "Подробно: стены и вся мебель — для дизайна и 3D."),
            MaketChoice(id: "ai", symbol: "sparkles", title: "ИИ", detail: "",
                        disabledReason: "ИИ‑скан появится после первого обычного скана комнаты.")
        ]
    }

    private var lookModes: [MaketChoice<String>] {
        [
            MaketChoice(id: "2d", symbol: "square.grid.2x2", title: "План", detail: "Вид сверху: двигайте стены, двери и мебель."),
            MaketChoice(id: "3d", symbol: "cube", title: "Объём", detail: "Комната в 3D: крутите одним пальцем."),
            MaketChoice(id: "out", symbol: "house", title: "Снаружи", detail: "Дом целиком: фасад, крыша и участок."),
            MaketChoice(id: "walk", symbol: "figure.walk", title: "Прогулка", detail: "Пройдитесь по дому, как в игре.")
        ]
    }

    private var cameraModes: [MaketChoice<String>] {
        [
            MaketChoice(id: "room", symbol: "camera.viewfinder", title: "Комната", detail: "Обойдите комнату по кругу — стены появятся сами."),
            MaketChoice(id: "laser", symbol: "scope", title: "Лазер", detail: "",
                        disabledReason: "Нужен iPhone Pro (начиная с iPhone 12 Pro).")
        ]
    }

    // MARK: Разделы на странице

    private var choiceBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("1. MaketChoiceList", "Выбор варианта: выбранный, обычные, с меткой и недоступный с причиной.")
            MaketChoiceList(scanChoices, selection: $method)
            heading("MaketChoiceCard", "Нажал — сразу открылось: стрелка вместо отметки.")
            MaketChoiceCard(symbol: "doc.richtext", title: "Чертежи для мастера", detail: "План с размерами — файл PDF, можно распечатать.",
                            badge: "бесплатно", badgeKind: .success, palette: .teal) {}
            MaketChoiceCard(symbol: "wand.and.stars", title: "Дизайн от ИИ", detail: "Покажет комнату в выбранном стиле.",
                            disabledReason: "Сначала добавьте хотя бы одну комнату.", palette: .violet) {}
        }
    }

    private var switchBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("2. MaketModeSwitch", "Три режима в строку (один недоступен — коснитесь его) и четыре — значок над словом.")
            MaketModeSwitch(scanModes, selection: $scanMode)
            MaketModeSwitch(lookModes, selection: $look)
        }
    }

    private var toolsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("3. MaketToolButton", "На странице: обычная, включённая, недоступная; в ряд и по одной.")
            MaketToolRail(.horizontal, tone: .page) {
                MaketToolButton(symbol: "figure.walk", title: "Прогулка", tone: .page) {}
                MaketToolButton(symbol: "grid", title: "Сетка", active: gridOn, tone: .page) { gridOn.toggle() }
                MaketToolButton(symbol: "doc.richtext", title: "Чертежи", tone: .page) {}
                MaketToolButton(symbol: "sparkles", title: "Рендер", enabled: false, tone: .page) {}
                Menu {
                    Button {} label: { Text(verbatim: "PDF") }
                    Button {} label: { Text(verbatim: "Фото") }
                } label: {
                    MaketToolLabel(symbol: "square.and.arrow.up", title: "Отправить", tone: .page)
                }
            }
            HStack(spacing: 10) {
                MaketToolButton(symbol: "ruler", title: "Рулетка", tone: .page, standalone: true) {}
                MaketToolButton(symbol: "eye", title: "Мебель", active: true, tone: .page, standalone: true) {}
            }
        }
    }

    private var rowsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("4. MaketActionRow", "Строки вместо меню «…»: со стрелкой, со значением, с ценой, недоступная и красная.")
            MaketActionGroup {
                MaketActionRow(symbol: "figure.walk", title: "Прогулка по дому", detail: "Пройдитесь по комнатам, как в игре.",
                               palette: .blue, separator: true) {}
                MaketActionRow(symbol: "doc.richtext", title: "Чертежи", detail: "План с размерами для мастера.", value: "PDF",
                               palette: .teal, separator: true) {}
                MaketActionRow(symbol: "sparkles", title: "Фото как настоящее", detail: "ИИ нарисует комнату по вашему плану.",
                               value: "2 кредита", valueKind: .assistant, palette: .violet, separator: true) {}
                MaketActionRow(symbol: "cart", title: "Список покупок", disabledReason: "Сначала посчитайте смету.",
                               palette: .amber, separator: true) {}
                MaketActionRow(symbol: "trash", title: "Удалить комнату", detail: "Вернуть можно в течение 5 секунд.",
                               destructive: true, chevron: false) {}
            }
        }
    }

    private var hintsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("5. MaketHint", "Подсказка с крестиком; вторая — со ссылкой‑действием.")
            MaketHint("Потяните план двумя пальцами, чтобы приблизить.")
            MaketHint("Чертежи и прогулка теперь на панели справа.", symbol: "sparkles", actionTitle: "Показать") {}
            heading("6. MaketInfoButton", "«i» рядом с непонятным словом.")
            HStack(spacing: 2) {
                Text(verbatim: "Чертёж для проектировщика (DXF)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                MaketInfoButton("Что такое DXF", text: "Это файл чертежа для инженерных программ. Его открывают проектировщики и мастера на компьютере.")
            }
            heading("8. MaketDisabledReason", "Причина под недоступной кнопкой и модификатор .maketDisabled(…).")
            MaketButton(title: "Сделать рендер", icon: "sparkles", fill: true) {}
                .maketDisabled("Сначала добавьте хотя бы одну комнату.")
            MaketDisabledReason("Не хватает 2 кредитов.", actionTitle: "Пополнить") {}
        }
    }

    private var nextBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("7. MaketNextSteps", "Первый шаг — заметная кнопка, остальные — строки; ниже — все шаги строками.")
            MaketNextSteps(sampleSteps)
            MaketNextSteps(Array(sampleSteps.prefix(2)), title: "Что ещё можно сделать", prominent: false)
        }
    }

    private var sampleSteps: [MaketNextStep] {
        [
            MaketNextStep(symbol: "cube", title: "Открыть в 3D‑студии", detail: "Расставьте мебель и выберите отделку.") {},
            MaketNextStep(symbol: "wand.and.stars", title: "Сделать дизайн", detail: "ИИ покажет комнату в новом стиле.") {},
            MaketNextStep(symbol: "list.bullet.rectangle", title: "Посчитать смету", detail: "Материалы и работы по ценам вашего города.") {}
        ]
    }

    // MARK: Поверх 3D и камеры

    /// Все компоненты на стекле: `dark: false` — светлое стекло над «3D‑сценой», `dark: true` — тёмное над «камерой».
    private func overlayBlock(tone: MaketClarityTone, dark: Bool, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(dark ? "Поверх камеры (.overlayDark)" : "Поверх 3D (.overlay)",
                    dark ? "Тёмное стекло и светлый текст — рядом с тёмными кнопками скана." : "Светлое стекло и тёмный текст — как рельс студии.")
            VStack(alignment: .leading, spacing: 12) {
                MaketModeSwitch(dark ? cameraModes : Array(lookModes.prefix(3)), selection: selection, tone: tone)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        MaketHint("Коснитесь стены, чтобы поменять отделку.", tone: tone)
                        MaketChoiceCard(symbol: "figure.walk", title: "Прогулка", detail: "Пройдитесь по дому, как в игре.",
                                        badge: "бесплатно", badgeKind: .success, palette: .blue, tone: tone) {}
                        MaketDisabledReason("Рендер появится, когда добавите комнату.", tone: tone)
                    }
                    MaketToolRail(.vertical, tone: tone) {
                        MaketToolButton(symbol: "sparkles", title: "Рендер", tone: tone) {}
                        MaketToolButton(symbol: "bolt.fill", title: "Свет", active: lightOn, tone: tone) { lightOn.toggle() }
                        MaketToolButton(symbol: "doc.richtext", title: "Чертежи", enabled: false, tone: tone) {}
                        Menu {
                            Button {} label: { Text(verbatim: "PDF") }
                            Button {} label: { Text(verbatim: "Фото") }
                        } label: {
                            MaketToolLabel(symbol: "square.and.arrow.up", title: "Отправить", tone: tone)
                        }
                    }
                }
                MaketActionGroup(tone: tone) {
                    MaketActionRow(symbol: "doc.richtext", title: "Чертежи", detail: "План с размерами для мастера.", value: "PDF",
                                   palette: .teal, separator: true, tone: tone) {}
                    MaketActionRow(symbol: "cart", title: "Список покупок", disabledReason: "Сначала посчитайте смету.",
                                   palette: .amber, tone: tone) {}
                }
                HStack(spacing: 10) {
                    MaketToolButton(symbol: "ruler", title: "Рулетка", tone: tone, standalone: true) {}
                    MaketToolButton(symbol: "eye", title: "Мебель", active: true, tone: tone, standalone: true) {}
                    MaketInfoButton("Что такое рендер", text: "Картинка комнаты, похожая на фотографию.", tone: tone)
                }
            }
            .padding(14)
            .background { scene(dark: dark) }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    /// Пёстрая подложка вместо 3D‑сцены или кадра камеры — проверить, что стекло читается на любом фоне.
    private func scene(dark: Bool) -> some View {
        let top: Color = dark ? Color(red: 0.10, green: 0.12, blue: 0.15) : Color(red: 0.80, green: 0.82, blue: 0.84)
        let bottom: Color = dark ? Color(red: 0.26, green: 0.23, blue: 0.20) : Color(red: 0.66, green: 0.58, blue: 0.48)
        return ZStack(alignment: .bottom) {
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 16) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.93, green: 0.90, blue: 0.84)).frame(width: 96, height: 210)
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.20, green: 0.36, blue: 0.52)).frame(width: 130, height: 120)
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.72, green: 0.34, blue: 0.22)).frame(width: 74, height: 300)
            }
            .opacity(dark ? 0.5 : 0.9)
        }
        .accessibilityHidden(true)
    }
}
#endif
