import SwiftUI

// MARK: - Хром студии: плавающие стеклянные кнопки поверх плана и 3D
// Рельс справа, «Скажите, что сделать», «Отменить / Вернуть», нижняя карточка вкладок с высотами, меню над предметом.
// Здесь — внешний вид и жесты; что делает каждая кнопка, решает ProStudio.swift.

/// Размеры хрома студии.
enum StudioChromeMetrics {
    /// Верхние кнопки и «Отменить / Вернуть».
    static let button: CGFloat = 44
    /// Ячейка рельса: значок и подпись 13 pt под ним (высота ниже, чем у `MaketToolLabel`: рельс из семи ячеек
    /// помещается на iPhone SE вместе с ползунком высоты камеры).
    static let railCellWidth: CGFloat = 72
    static let railCell: CGFloat = 48
    /// Ширина рельса справа: ячейка и поля по 4 pt.
    static let railWidth: CGFloat = railCellWidth + 8
    /// Полоса справа под рельс (рельс и отступы): меню предмета и подсказки туда не заходят.
    static let railReserve: CGFloat = railWidth + 20
    /// Верхние кнопки (× и «Скажите, что сделать») с отступом под ними.
    static let topReserve: CGFloat = 56
    /// Скругление нижней карточки и листа.
    static let cardRadius: CGFloat = 26

    /// Высота рельса из `count` ячеек.
    static func railHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * railCell + CGFloat(max(0, count - 1)) * 2 + 8
    }

    /// Свёрнутая карточка вкладок — от нижнего края экрана: над полоской «домой», без неё — 8 pt.
    static func cardBottom(safeBottom: CGFloat) -> CGFloat {
        safeBottom > 0 ? max(8, safeBottom - 14) : 8
    }
}

// MARK: - Рельс справа

/// Вертикальная плашка 80 pt с ячейками «значок + подпись». `scrollHeight` — весь рельс не помещается
/// над листом: он такой высоты и прокручивается, а не прячется (nil — рельс целиком).
struct StudioRail<Content: View>: View {
    let scrollHeight: CGFloat?
    let content: Content

    init(scrollHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.scrollHeight = scrollHeight
        self.content = content()
    }

    var body: some View {
        Group {
            if let scrollHeight {
                ScrollView(.vertical, showsIndicators: false) { column }
                    .frame(height: scrollHeight)
            } else {
                column
            }
        }
        .frame(width: StudioChromeMetrics.railWidth)
        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private var column: some View {
        VStack(spacing: 2) { content }
            .padding(4)
    }
}

/// Ячейка рельса: значок сверху, подпись под ним (до 9 знаков, не влезает — мельчает), нажимается вся площадь
/// (для кнопок и меню). `busy` — вместо значка крутилка.
struct StudioRailIcon: View {
    let symbol: String
    /// Русский ключ (или уже готовая строка: «Этаж 2»).
    let caption: String
    let tint: Color
    let enabled: Bool
    let busy: Bool
    /// Подпись 13 pt; с крупным шрифтом системы растёт до 15 — ячейка остаётся того же размера.
    @ScaledMetric(relativeTo: .footnote) private var captionSize: CGFloat = 13

    init(symbol: String, caption: String, tint: Color = Theme.ink, enabled: Bool = true, busy: Bool = false) {
        self.symbol = symbol
        self.caption = caption
        self.tint = tint
        self.enabled = enabled
        self.busy = busy
    }

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if busy {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(enabled ? tint : Theme.faint)
                }
            }
            .frame(height: 22)
            .accessibilityHidden(true)
            Text(caption.tr)
                .font(.system(size: min(captionSize, 15), weight: .semibold))
                .foregroundStyle(enabled ? Theme.inkSecondary : Theme.faint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 2)
        .frame(width: StudioChromeMetrics.railCellWidth, height: StudioChromeMetrics.railCell)
        .contentShape(Rectangle())
    }
}

/// Кнопка рельса: значок и подпись. `label` — русский ключ для VoiceOver, если он длиннее подписи
/// («ИИ‑дизайн комнаты» у «Дизайна»); nil — читается подпись.
struct StudioRailButton: View {
    let symbol: String
    let caption: String
    let label: String?
    let tint: Color
    let enabled: Bool
    let busy: Bool
    let action: () -> Void

    init(symbol: String, caption: String, label: String? = nil, tint: Color = Theme.ink, enabled: Bool = true,
         busy: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.caption = caption
        self.label = label
        self.tint = tint
        self.enabled = enabled
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            StudioRailIcon(symbol: symbol, caption: caption, tint: tint, enabled: enabled, busy: busy)
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .disabled(!enabled)
        .accessibilityLabel(Text((label ?? caption).tr))
    }
}

/// Итог сметы на рельсе: «940», «184 тыс», «1,2 млн» (в английском — «1.2M»: разделитель — как у чисел приложения).
enum StudioRailMoney {
    static func compact(_ value: Double) -> String {
        guard value.isFinite, value >= 1 else { return "" }
        if value >= 1_000_000 { return String(format: "%@ млн".tr, StudioNumber.decimal(value / 1_000_000, digits: 1)) }
        if value >= 1000 { return String(format: "%lld тыс".tr, Int((value / 1000).rounded())) }
        return String(Int(value.rounded()))
    }
}

/// «Смета» на рельсе: сверху итог («184 тыс», зелёным), пока смета пустая — знак валюты; снизу подпись «Смета».
struct StudioRailEstimate: View {
    let total: Double
    var enabled = true
    /// «+54 900 ₽» на 1,6 с после изменения — вместо суммы, в самой ячейке.
    var delta: String? = nil
    let action: () -> Void
    /// Подпись — как у остальных ячеек рельса.
    @ScaledMetric(relativeTo: .footnote) private var captionSize: CGFloat = 13

    private var short: String { StudioRailMoney.compact(total) }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 2) {
                Group {
                    if let delta {
                        Text(delta).maketFont(13, .heavy, relativeTo: .footnote).monospacedDigit()
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(Theme.accentGradient, in: MaketPlate())
                            .transition(.scale.combined(with: .opacity))
                    } else if short.isEmpty {
                        // Та же валюта, что во всех суммах сметы (CalculationEngine.money).
                        Text(verbatim: CalculationEngine.currencySymbol).maketFont(17, .bold)
                            .foregroundStyle(enabled ? Theme.ink : Theme.faint)
                    } else {
                        Text(short).maketFont(13, .heavy, relativeTo: .footnote).monospacedDigit()
                            .foregroundStyle(enabled ? Theme.accent : Theme.faint)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 22)
                Text("Смета")
                    .font(.system(size: min(captionSize, 15), weight: .semibold))
                    .foregroundStyle(enabled ? Theme.inkSecondary : Theme.faint)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 2)
            .frame(width: StudioChromeMetrics.railCellWidth, height: StudioChromeMetrics.railCell)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Смета"))
        .accessibilityValue(Text(total >= 1 ? StudioMoney.full(total) : ""))
    }
}

// MARK: - Верх: «Скажите, что сделать»

/// Стеклянная капсула с маленьким шаром помощника: касание — помощник слушает.
/// Подпись не меняется; после сохранения на пару секунд на шаре — зелёная галочка.
struct StudioVoiceCapsule: View {
    var saved = false
    /// Только шар в круглой кнопке 44 pt (строка рендера: рядом стоит «2D | 3D | Снаружи»).
    var compact = false
    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var voice = HumanVoice.shared

    var body: some View {
        Button(action: listen) {
            HStack(spacing: 9) {
                VoiceOrb(size: 24, listening: bus.assistantListening || voice.isSpeaking,
                         level: bus.assistantListening ? bus.assistantLevel : voice.level)
                    .frame(width: 26, height: 26)
                    .overlay(alignment: .bottomTrailing) {
                        if saved {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.success)
                                .background(Circle().fill(Theme.panel).padding(1))
                                .offset(x: 4, y: 3)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                if !compact {
                    Text("Скажите, что сделать")
                        .foregroundStyle(Theme.ink)
                        .maketFont(14.5, .bold, relativeTo: .subheadline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(.leading, compact ? 0 : 9)
            .padding(.trailing, compact ? 0 : 16)
            .frame(width: compact ? StudioChromeMetrics.button : nil, height: StudioChromeMetrics.button)
            .glassSurface(in: MaketPlate(), interactive: true)
            .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        // Пока капсула на экране, плавающий шар помощника не нужен.
        .background { AssistantOrbProbe() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Помощник"))
        .accessibilityValue(saved ? Text("Сохранено") : Text(verbatim: ""))
        .accessibilityHint(Text("Нажмите и скажите, что сделать"))
        .accessibilityAction { listen() }
    }

    /// Как касание шара: панель закрыта — слушать (`VoiceAssistantModel.listen()`); слушает — закончить фразу.
    private func listen() {
        VoiceOrbButton.openVoice()
    }
}

// MARK: - «2D | 3D | Снаружи» в верхней строке

/// Белая капсула режимов в верхней строке студии (всегда на виду, и над рендером): сегменты 36 pt (касание — во всю
/// высоту 44 pt), выбранный — зелёный, видно, где вы сейчас. Ширина — сколько осталось в строке.
struct StudioModeSegment: View {
    struct Item: Identifiable, Equatable {
        let id: String
        /// Русский ключ («2D», «3D», «Снаружи»).
        let title: String
        /// Русский ключ для VoiceOver («2D‑план»); nil — читается `title`.
        var label: String? = nil
    }

    let items: [Item]
    let selected: String
    let pick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                segment(item)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: StudioChromeMetrics.button)
        .frame(maxWidth: .infinity)
        .background {
            MaketPlate()
                .fill(Theme.panel)
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 3)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selected)
    }

    private func segment(_ item: Item) -> some View {
        let on = item.id == selected
        return Button {
            guard !on else { return }
            Haptics.selection()
            pick(item.id)
        } label: {
            Text(item.title.tr)
                .maketFont(14, .heavy, relativeTo: .subheadline)
                .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background {
                    if on {
                        MaketPlate()
                            .fill(Theme.fill)
                            .matchedGeometryEffect(id: "mode", in: namespace)
                    }
                }
                .frame(height: StudioChromeMetrics.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text((item.label ?? item.title).tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - «Отменить / Вернуть»

/// Стеклянная капсула справа внизу: две кнопки 44 pt; недоступная — бледная.
struct StudioUndoPill: View {
    let canUndo: Bool
    let canRedo: Bool
    let undo: () -> Void
    let redo: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            button("arrow.uturn.backward", "Отменить", enabled: canUndo, undo)
            Rectangle().fill(Theme.stroke).frame(width: 1, height: 22)
            button("arrow.uturn.forward", "Вернуть", enabled: canRedo, redo)
        }
        .padding(.horizontal, 2)
        .frame(height: StudioChromeMetrics.button)
        .glassSurface(in: MaketPlate())
    }

    private func button(_ icon: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? Theme.ink : Theme.faint.opacity(0.7))
                .frame(width: StudioChromeMetrics.button, height: StudioChromeMetrics.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label.tr))
    }
}

// MARK: - Нижние вкладки

/// Вкладка нижней карточки: id, подпись (русский ключ), SF Symbol.
struct StudioTabItem: Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String
}

/// Одна строка вкладок: значок 21 pt и подпись 11,5 pt — одного размера у всех; длинная («Стены, проёмы»)
/// переносится на вторую строку, а не мельчает. Выбранная — акцентный текст на светлой акцентной подложке.
struct StudioTabRow: View {
    let items: [StudioTabItem]
    let selected: String?
    let select: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            ForEach(items) { item in tab(item) }
        }
    }

    private func tab(_ item: StudioTabItem) -> some View {
        let on = item.id == selected
        return Button { Haptics.selection(); select(item.id) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                Text(item.title.tr)
                    .maketFont(13, .semibold, relativeTo: .footnote)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
            .padding(.horizontal, 2)
            .padding(.top, 6)
            .padding(.bottom, 5)
            // Значки на одной линии: подпись в две строки растёт вниз.
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .top)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Высота нижнего листа: только строка вкладок, половина экрана, весь экран.
enum StudioSheetDetent: Equatable {
    case collapsed, half, full
}

/// Нижняя карточка вкладок. Свёрнута — плавающее стекло (скругление 26, 8 pt от краёв) со строкой вкладок без выбора;
/// развёрнута — белый лист (скругление 26 сверху) на половину или весь экран: ручка, вкладки, содержимое.
/// Свёрнутую карточку тянут вверх — лист растёт из неё прямо под пальцем (вкладки остаются на месте); отпустили — к
/// ближайшей высоте с учётом скорости. Развёрнутый лист тянется за ручку и строку вкладок. Ставьте в контейнер, который
/// заходит под полоску «домой» (`ignoresSafeArea(.container, edges: .bottom)`): отступ снизу лист делает сам.
struct StudioBottomSheet<Content: View>: View {
    let tabs: [StudioTabItem]
    let selected: String?
    let detent: StudioSheetDetent
    /// Высоты развёрнутого листа от нижнего края экрана.
    let halfHeight: CGFloat
    let fullHeight: CGFloat
    /// Полоска «домой» снизу.
    let safeBottom: CGFloat
    /// Лист растёт под пальцем (телефон). Нет — карточку тянут, и на отпускании хозяин открывает своё (iPad: панель слева).
    let canPull: Bool
    let select: (String) -> Void
    /// Новая высота (свернуть — `.collapsed`).
    let setDetent: (StudioSheetDetent) -> Void
    /// Высота свёрнутой карточки (для раскладки кнопок над ней).
    let onCardHeight: (CGFloat) -> Void
    /// Свёрнутую карточку потянули вверх: хозяин готовит вкладку для листа под пальцем (высоту не меняет).
    let prepare: () -> Void
    /// Потянули и отпустили, не дотянув: подготовленное убрать.
    let cancel: () -> Void
    let content: Content

    @State private var drag: CGFloat = 0
    /// Палец тянет свёрнутую карточку: на её месте — лист, растущий под пальцем.
    @State private var pulling = false
    /// Высота свёрнутой карточки; 0 — ещё не измерена (первое измерение всегда уходит в `onCardHeight`).
    @State private var cardHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tabs: [StudioTabItem], selected: String?, detent: StudioSheetDetent, halfHeight: CGFloat, fullHeight: CGFloat,
         safeBottom: CGFloat, canPull: Bool = true, select: @escaping (String) -> Void, setDetent: @escaping (StudioSheetDetent) -> Void,
         onCardHeight: @escaping (CGFloat) -> Void, prepare: @escaping () -> Void = {}, cancel: @escaping () -> Void = {},
         @ViewBuilder content: () -> Content) {
        self.tabs = tabs
        self.selected = selected
        self.detent = detent
        self.halfHeight = halfHeight
        self.fullHeight = fullHeight
        self.safeBottom = safeBottom
        self.canPull = canPull
        self.select = select
        self.setDetent = setDetent
        self.onCardHeight = onCardHeight
        self.prepare = prepare
        self.cancel = cancel
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if detent == .collapsed && !pulling {
                card
                    .transition(.opacity)
            } else {
                sheet
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // Жест у контейнера, а не у карточки: карточку под пальцем сменяет лист, и жест не обрывается.
        // У развёрнутого листа — только жесты внутри (ручка и вкладки), прокрутка содержимого свободна.
        .gesture(pull, including: detent == .collapsed ? .all : .subviews)
    }

    private var cardBottom: CGFloat { StudioChromeMetrics.cardBottom(safeBottom: safeBottom) }

    /// Свёрнутая карточка от нижнего края экрана.
    private var collapsedHeight: CGFloat { cardBottom + cardHeight }

    /// Высота без пальца.
    private var baseHeight: CGFloat {
        switch detent {
        case .collapsed: return collapsedHeight
        case .half: return halfHeight
        case .full: return fullHeight
        }
    }

    /// Высота листа под пальцем: от свёрнутой карточки до всего экрана.
    private var liveHeight: CGFloat {
        min(max(fullHeight, collapsedHeight), max(collapsedHeight, baseHeight - drag))
    }

    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.32) }

    /// Ближайшая высота к `end` (от нижнего края экрана).
    private func nearest(_ end: CGFloat) -> StudioSheetDetent {
        let options: [(StudioSheetDetent, CGFloat)] = [(.collapsed, collapsedHeight), (.half, halfHeight), (.full, fullHeight)]
        return options.min { abs($0.1 - end) < abs($1.1 - end) }?.0 ?? .half
    }

    // MARK: Свёрнутая карточка

    private var card: some View {
        VStack(spacing: 2) {
            grabber
            StudioTabRow(items: tabs, selected: nil, select: select)
                .padding(.horizontal, 6)
        }
        .padding(.bottom, 6)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { reportCard(geo.size.height) }
                    .onChange(of: geo.size.height) { _, height in reportCard(height) }
            }
        }
        .glassSurface(in: RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, cardBottom)
    }

    private func reportCard(_ height: CGFloat) {
        guard height > 10, abs(height - cardHeight) > 0.5 else { return }
        cardHeight = height
        onCardHeight(height)
    }

    /// Свёрнутую карточку тянут вверх: лист растёт под пальцем; отпустили — к ближайшей высоте (резко вверх — выше).
    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                if canPull, detent == .collapsed, !pulling, dy < -8 {
                    // Без анимации: лист встаёт ровно на место карточки и дальше идёт за пальцем.
                    pulling = true
                    prepare()
                }
                drag = canPull ? dy : 0
            }
            .onEnded { value in
                let wasPulling = pulling
                let target: StudioSheetDetent
                if canPull {
                    target = nearest(collapsedHeight - value.predictedEndTranslation.height)
                } else {
                    target = value.translation.height < -24 ? .half : .collapsed
                }
                withAnimation(animation) {
                    drag = 0
                    pulling = false
                }
                if target != .collapsed {
                    setDetent(target)
                } else if wasPulling {
                    cancel()
                }
            }
    }

    // MARK: Развёрнутый лист

    private var sheet: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                grabber
                StudioTabRow(items: tabs, selected: selected, select: select)
                    .padding(.horizontal, 8)
            }
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .gesture(sheetDrag)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.bottom, safeBottom)
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: liveHeight, alignment: .top)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: StudioChromeMetrics.cardRadius, bottomLeadingRadius: 0,
                                   bottomTrailingRadius: 0, topTrailingRadius: StudioChromeMetrics.cardRadius, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: -4)
        }
    }

    /// Отпустили — ближайшая высота с учётом скорости: свернуть, половина, весь экран.
    private var sheetDrag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in drag = value.translation.height }
            .onEnded { value in
                let target = nearest(baseHeight - value.predictedEndTranslation.height)
                withAnimation(animation) { drag = 0 }
                if target != detent { setDetent(target) }
            }
    }

    // MARK: Ручка

    /// Касание ручки: свёрнуто → половина → весь экран → половина. VoiceOver: «Развернуть» и отдельно «Свернуть».
    private var grabber: some View {
        MaketPlate()
            .fill(Theme.faint.opacity(0.55))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 7)
            .padding(.bottom, 3)
            .contentShape(Rectangle())
            .onTapGesture { cycle() }
            .accessibilityElement()
            .accessibilityLabel(Text(LocalizedStringKey(detent == .full ? "Свернуть" : "Развернуть")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { cycle() }
            .accessibilityActions {
                if detent != .collapsed {
                    Button { setDetent(.collapsed) } label: { Text("Свернуть") }
                }
            }
    }

    private func cycle() {
        Haptics.selection()
        switch detent {
        case .collapsed: setDetent(.half)
        case .half: setDetent(.full)
        case .full: setDetent(.half)
        }
    }
}

// MARK: - Строка состояния слева сверху: «Стены закреплены», «Мебель скрыта · Показать», пример

/// Стеклянная капсула состояния под верхними кнопками: значок, текст и (необязательно) действие акцентом.
/// Касание всей капсулы — действие. `busy` — идёт работа («Готовим чертежи…»): вместо значка крутилка.
struct StudioStatusChip: View {
    let icon: String
    let text: String
    /// Русский ключ действия справа («Показать»); nil — только текст.
    var action: String? = nil
    var hint: String? = nil
    var busy = false
    let run: () -> Void

    /// Плашка «идёт работа» без действия — просто статус, не кнопка.
    private var statusOnly: Bool { busy && action == nil }

    var body: some View {
        if statusOnly {
            face
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(text.tr))
        } else {
            Button { Haptics.tap(); run() } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .tapArea(6)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text(text.tr))
                .accessibilityHint(hint.map { Text($0.tr) } ?? action.map { Text($0.tr) } ?? Text(verbatim: ""))
        }
    }

    private var face: some View {
        HStack(spacing: 6) {
            if busy {
                ProgressView().controlSize(.mini).tint(Theme.accent)
            } else {
                Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
            }
            Text(text.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(1)
            if let action {
                Text(verbatim: "·").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.muted)
                Text(action.tr).maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .glassSurface(in: MaketPlate())
        .contentShape(MaketPlate())
    }
}

/// Тост с кнопкой отмены: «Удалено: диван · Отменить». Касание текста прячет тост.
struct StudioUndoToast: View {
    let text: String
    let undo: () -> Void
    let hide: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: hide) {
                Text(text).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            Button { Haptics.tap(); undo() } label: {
                Text("Отменить").maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(Theme.accentTint, in: MaketPlate())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .tapArea(4)
            .padding(.trailing, 4)
        }
        .glassSurface(in: MaketPlate())
        .padding(.horizontal, 24)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Меню над выбранным предметом

/// Слой с тёмным меню предмета: над рамкой предмета (`StudioAnchor`, глобальные координаты) — переведённой в координаты
/// слоя; нет места сверху — под ней; всегда внутри свободной области (не под верхними кнопками, рельсом и листом).
/// Касания мимо меню проходят насквозь. Рамка меняется до 30 раз в секунду — поэтому отдельный вид.
struct StudioObjectMenuLayer: View {
    @ObservedObject var studio: ProStudioController
    /// Свободная область — отступы от краёв слоя.
    let limits: EdgeInsets
    var more: () -> Void
    @ObservedObject private var anchor = StudioAnchor.shared

    /// Размер тёмного меню: пять кнопок «значок + подпись» (по 54 pt) с полями.
    static let size = CGSize(width: 290, height: 58)

    var body: some View {
        GeometryReader { geo in
            if studio.selection != nil, let rect = anchor.rect {
                let origin = geo.frame(in: .global).origin
                StudioObjectMenu(studio: studio, more: more)
                    .position(Self.place(rect.offsetBy(dx: -origin.x, dy: -origin.y), in: geo.size, limits: limits))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: anchor.rect == nil)
    }

    /// Середина меню: над рамкой, иначе под ней; внутри свободной области.
    static func place(_ box: CGRect, in size: CGSize, limits: EdgeInsets) -> CGPoint {
        let half = CGSize(width: Self.size.width / 2, height: Self.size.height / 2)
        let gap: CGFloat = 10
        // Под предметом — подпись размеров «220 × 95 см» (до ~32 pt): снизу меню встаёт ниже неё.
        let below: CGFloat = 42
        let top = limits.top + half.height
        let bottom = max(top, size.height - limits.bottom - half.height)
        var y = box.minY - gap - half.height
        if y < top { y = box.maxY + below + half.height }
        y = min(max(y, top), bottom)
        let left = limits.leading + half.width
        let right = max(left, size.width - limits.trailing - half.width)
        let x = min(max(box.midX, left), right)
        return CGPoint(x: x, y: y)
    }
}
