import SwiftUI

// MARK: - Хром студии: кнопки поверх плана и 3D
// Телефон: сверху комната и «Ещё», под ними «План | 3D | Внутри» между «Отменить» и «Вернуть», внизу — «Мебель, Отделка, Свет,
// Дизайн, Фото», у правого края — «Рентген» и «Прогулка». iPad: действия столбиком справа, разделы — панелью слева.
// Здесь — вид и жесты; что делает каждая кнопка, решает ProStudio.swift.

/// Размеры хрома студии.
enum StudioChromeMetrics {
    /// Верхние кнопки и «Отменить / Вернуть».
    static let button: CGFloat = 48
    /// Ячейка столбика: значок и подпись 13 под ним.
    static let railCellWidth: CGFloat = 76
    static let railCell: CGFloat = 56
    /// Ширина столбика справа: ячейка и поля по 4.
    static let railWidth: CGFloat = railCellWidth + 8
    /// Полоса справа под столбик (он сам и отступы): меню предмета и подсказки туда не заходят.
    static let railReserve: CGFloat = railWidth + 20
    /// Верхние кнопки с отступом под ними; отсюда же начинается столбик справа — верхняя строка занимает всю ширину.
    static let topReserve: CGFloat = 60
    /// Скругление нижней карточки и листа.
    static let cardRadius: CGFloat = 32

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
    /// Подпись 13; с крупным шрифтом растёт до 16 — ячейка остаётся того же размера.
    @ScaledMetric(relativeTo: .footnote) private var captionSize: CGFloat = 13

    init(symbol: String, caption: String, tint: Color = Theme.ink, enabled: Bool = true, busy: Bool = false) {
        self.symbol = symbol
        self.caption = caption
        self.tint = tint
        self.enabled = enabled
        self.busy = busy
    }

    var body: some View {
        VStack(spacing: 3) {
            Group {
                if busy {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(enabled ? tint : Theme.faint)
                }
            }
            .frame(height: 24)
            .accessibilityHidden(true)
            Text(caption.tr)
                .font(.system(size: min(captionSize, 16), weight: .semibold))
                .foregroundStyle(enabled ? Theme.inkSecondary : Theme.faint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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

/// Итог сметы на вкладке: «940», «184 тыс», «1,2 млн» (в английском — «1.2M»: разделитель — как у чисел приложения).
enum StudioRailMoney {
    static func compact(_ value: Double) -> String {
        guard value.isFinite, value >= 1 else { return "" }
        // С 999 500: «1000 тыс» так не пишут.
        if value >= 999_500 { return String(format: "%@ млн".tr, StudioNumber.decimal(value / 1_000_000, digits: value < 9_995_000 ? 2 : 1)) }
        if value >= 1000 { return String(format: "%lld тыс".tr, Int((value / 1000).rounded())) }
        return String(Int(value.rounded()))
    }
}

// MARK: - «План | 3D | Внутри | Снаружи»

/// Графитовая плашка режимов студии (всегда на виду, и над рендером): выбранный — на светлой плашке. Ширина каждого —
/// по длине слова: «Снаружи» шире, чем «3D», и в края не упирается.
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
        // Сначала сжимаются поля, потом шрифт: на узком iPhone и с крупным шрифтом слова целые и не слипаются.
        ViewThatFits(in: .horizontal) {
            row(16)
            row(11)
            row(6)
            row(7, size: 13.5)
            row(5, size: 12)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selected)
    }

    private func row(_ pad: CGFloat, size: CGFloat = 15) -> some View {
        HStack(spacing: 2) {
            ForEach(items) { item in segment(item, pad: pad, size: size) }
        }
        .padding(.horizontal, 4)
        .frame(height: StudioChromeMetrics.button)
        .onDarkBar()
        .background(Theme.bar, in: MaketPlate())
    }

    private func segment(_ item: Item, pad: CGFloat, size: CGFloat) -> some View {
        let on = item.id == selected
        return Button {
            guard !on else { return }
            Haptics.selection()
            pick(item.id)
        } label: {
            Text(item.title.tr)
                .maketFont(size, .semibold, relativeTo: .subheadline)
                .foregroundStyle(on ? Theme.onChosen : Theme.onBar)
                .fixedSize()
                .padding(.horizontal, pad)
                .frame(minWidth: 36, minHeight: 40)
                .background {
                    if on {
                        MaketPlate()
                            .fill(Theme.chosen)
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

/// Тот же переключатель, который сам видит камеру: опустилась к глазам — выбрано «Внутри», поднялась — «3D».
struct StudioLiveModes: View {
    @ObservedObject var rig: StudioCameraRig
    let items: [StudioModeSegment.Item]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        let inside = selected == "3d" && rig.heightFraction < 0.12 && items.contains { $0.id == "eyes" }
        StudioModeSegment(items: items, selected: inside ? "eyes" : selected, pick: pick)
    }
}

/// Кнопка у правого края: значок и слово. `on` — слой включён.
struct StudioFloatFace: View {
    let symbol: String
    /// Русский ключ.
    let title: String
    var on = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(on ? Theme.onAccent : Theme.accent).frame(height: 24)
            Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(on ? Theme.onAccent : Theme.ink).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .frame(width: 78, height: 62)
        .onDarkBar()
        .background(on ? Theme.fill : Theme.bar, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - «Отменить / Вернуть»

/// Плашка справа внизу: две кнопки 48; недоступная — бледная. Появляется после первой правки.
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
                .font(.system(size: 18, weight: .semibold))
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
    /// Вместо значка — число («184 тыс» у «Сметы»); nil — значок.
    var value: String? = nil
    /// Русский ключ для VoiceOver, если он длиннее подписи.
    var label: String? = nil
}

/// Одна строка разделов: значок и подпись 13 — одного размера у всех; длинная переносится, а не мельчает.
/// Выбранный — жёлтый с чёрным. `onBar` — на графитовой карточке (лист свёрнут), иначе на белом листе.
struct StudioTabRow: View {
    let items: [StudioTabItem]
    let selected: String?
    var onBar = false
    let select: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            ForEach(items) { item in tab(item) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tab(_ item: StudioTabItem) -> some View {
        let on = item.id == selected
        let ink: Color = on ? Theme.onAccent : (onBar ? Theme.onBar : Theme.inkSecondary)
        return Button { Haptics.selection(); select(item.id) } label: {
            VStack(spacing: 4) {
                Group {
                    if let value = item.value, !value.isEmpty {
                        Text(value).maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit().minimumScaleFactor(0.7)
                    } else {
                        Image(systemName: item.icon).font(.system(size: 20, weight: .medium)).foregroundStyle(onBar && !on ? Theme.accent : ink)
                    }
                }
                .lineLimit(1)
                .frame(height: 24)
                Text(item.title.tr)
                    .maketFont(13, .semibold, relativeTo: .footnote)
                    .multilineTextAlignment(.center)
                    // «Комнаты» — одно слово: сжимается, а не рвётся.
                    .lineLimit(item.title.tr.wordLines)
                    .minimumScaleFactor(item.title.tr.wordLines == 1 ? 0.7 : 0.9)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 2)
            .padding(.top, 7)
            .padding(.bottom, 6)
            // Значки на одной линии: подпись в две строки растёт вниз.
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .top)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text((item.label ?? item.title).tr))
        .accessibilityValue(Text(verbatim: item.value ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Высота нижнего листа: только строка вкладок, половина экрана, весь экран.
enum StudioSheetDetent: Equatable {
    case collapsed, half, full
}

/// Нижняя карточка разделов. Свёрнута — графитовая плашка у нижнего края; развёрнута — белый лист на половину или весь экран:
/// ручка, «Готово» (лист уходит вниз, студия остаётся), разделы, содержимое.
/// Свёрнутую карточку тянут вверх — лист растёт из неё прямо под пальцем (вкладки остаются на месте); отпустили — к
/// ближайшей высоте с учётом скорости. Развёрнутый лист тянется за ручку и строку вкладок. Ставьте в контейнер, который
/// заходит под полоску «домой» (`ignoresSafeArea(.container, edges: .bottom)`): отступ снизу лист делает сам.
struct StudioBottomSheet<Content: View>: View {
    let tabs: [StudioTabItem]
    let selected: String?
    /// Название раздела (уже переведено) вместо строки вкладок на поднятом листе; nil — вкладки остаются.
    var title: String? = nil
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
    /// Палец на листе. Гаснет и тогда, когда жест перебила система («Домой», звонок) и `onEnded` не пришёл.
    @GestureState private var held = false
    /// Высота свёрнутой карточки; 0 — ещё не измерена (первое измерение всегда уходит в `onCardHeight`).
    @State private var cardHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tabs: [StudioTabItem], selected: String?, title: String? = nil, detent: StudioSheetDetent, halfHeight: CGFloat, fullHeight: CGFloat,
         safeBottom: CGFloat, canPull: Bool = true, select: @escaping (String) -> Void, setDetent: @escaping (StudioSheetDetent) -> Void,
         onCardHeight: @escaping (CGFloat) -> Void, prepare: @escaping () -> Void = {}, cancel: @escaping () -> Void = {},
         @ViewBuilder content: () -> Content) {
        self.tabs = tabs
        self.selected = selected
        self.title = title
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
        .onChange(of: held) { _, on in if !on { DispatchQueue.main.async { settle() } } }
    }

    /// Жест оборвался: лист встаёт на место, подготовленное убирается. После обычного отпускания делать нечего.
    private func settle() {
        guard pulling || drag != 0 else { return }
        let wasPulling = pulling
        withAnimation(animation) {
            drag = 0
            pulling = false
        }
        if wasPulling, detent == .collapsed { cancel() }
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
            StudioTabRow(items: tabs, selected: nil, onBar: true, select: select)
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
        .onDarkBar()
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 6)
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
            .updating($held) { _, on, _ in on = true }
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
                if let title {
                    grabber.padding(.bottom, -14)
                    HStack(spacing: 12) {
                        Text(verbatim: title).maketFont(23, .semibold, relativeTo: .title2).tracking(-0.5).foregroundStyle(Theme.ink)
                            .lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        StudioDoneButton { setDetent(.collapsed) }
                    }
                    .padding(.leading, 20).padding(.trailing, 14)
                } else {
                    ZStack(alignment: .trailing) {
                        grabber
                        doneButton
                    }
                    StudioTabRow(items: tabs, selected: selected, select: select)
                        .padding(.horizontal, 8)
                }
            }
            .padding(.bottom, title == nil ? 6 : 10)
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
            .updating($held) { _, on, _ in on = true }
            .onChanged { value in drag = value.translation.height }
            .onEnded { value in
                let target = nearest(baseHeight - value.predictedEndTranslation.height)
                withAnimation(animation) { drag = 0 }
                if target != detent { setDetent(target) }
            }
    }

    // MARK: Ручка

    /// «Готово»: лист опускается, студия и сделанное остаются.
    private var doneButton: some View {
        Button { Haptics.tap(); setDetent(.collapsed) } label: {
            Text("Готово").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .quietPlate()
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Касание ручки: свёрнутый лист поднимается наполовину, поднятый — опускается. Весь экран — потянуть вверх.
    private var grabber: some View {
        let raised = detent != .collapsed || pulling
        return MaketPlate()
            .fill(raised ? Theme.faint.opacity(0.55) : Theme.onBar.opacity(0.35))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, raised ? 12 : 7)
            .padding(.bottom, raised ? 27 : 3)
            .contentShape(Rectangle())
            .onTapGesture { cycle() }
            .accessibilityElement()
            .accessibilityLabel(Text(LocalizedStringKey(detent == .collapsed ? "Развернуть" : "Свернуть")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { cycle() }
            .accessibilityActions {
                if detent != .full {
                    Button { setDetent(.full) } label: { Text("На весь экран") }
                }
            }
    }

    private func cycle() {
        Haptics.selection()
        setDetent(detent == .collapsed ? .half : .collapsed)
    }
}

/// Жёлтое «Готово» у названия панели.
struct StudioDoneButton: View {
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Text("Готово").maketFont(16, .semibold, relativeTo: .callout).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 20).frame(minHeight: 46)
                .background(Theme.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

// MARK: - Строка состояния слева сверху: идёт работа, «Стены закреплены», «Мебель скрыта · Показать»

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
            face(busy: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(text.tr))
        } else {
            Button { Haptics.tap(); run() } label: { face(busy: busy) }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text(text.tr))
                .accessibilityHint(hint.map { Text($0.tr) } ?? action.map { Text($0.tr) } ?? Text(verbatim: ""))
        }
    }

    private func face(busy: Bool) -> some View {
        HStack(spacing: 8) {
            if busy {
                ProgressView().controlSize(.small).tint(Theme.accent)
            } else {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            Text(text.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let action {
                Text(action.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent).lineLimit(1)
                    .padding(.horizontal, 10).frame(minHeight: 30)
                    .background(Theme.fill, in: MaketPlate())
                    .layoutPriority(1)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, action == nil ? 12 : 7)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .glassSurface(in: MaketPlate())
        .contentShape(MaketPlate())
    }
}

// MARK: - Сообщения студии

/// Ошибка студии: сама не исчезает. `retry` — «Повторить»; nil — только крестик.
struct StudioProblem: Identifiable {
    let id = UUID()
    let text: String
    /// Сколько кредитов спишет повтор; nil — бесплатно или цену не знаем.
    var price: Int? = nil
    let retry: (() -> Void)?
    /// Второй путь, бесплатный: «Простой вариант» вместо дизайна ИИ.
    var other: StudioProblemWay? = nil

    /// «Повторить · 4 кредита»: цена — на кнопке, до запуска.
    var retryTitle: String { price.map { "Повторить".tr + " · " + CreditsText.count($0) } ?? "Повторить".tr }
}

/// Ещё одна кнопка на карточке ошибки. `title` — русский ключ.
struct StudioProblemWay {
    let title: String
    let run: () -> Void
}

/// Короткий ответ студии: графитовая плашка с белым текстом 15 — целиком, сколько бы строк ни было. Касание прячет.
struct StudioToastView: View {
    let text: String
    let hide: () -> Void

    var body: some View {
        Button(action: hide) {
            Text(text.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onScene)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(Theme.bar, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Закрыть"))
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// «Удалено: диван · Отменить».
struct StudioUndoToast: View {
    let text: String
    let undo: () -> Void
    let hide: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: hide) {
                Text(text).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onScene)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Button { Haptics.tap(); undo() } label: {
                Text("Отменить").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.sceneAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
        }
        .frame(minHeight: 44)
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Карточка, которая сама не уходит: ошибка с «Повторить», ответ без ИИ, начало в пустой комнате, находка по фото.
/// Первая кнопка — жёлтая, вторая — белая; крестик закрывает.
struct StudioCard<Extra: View>: View {
    let icon: String
    let title: String
    var text: String? = nil
    var danger = false
    let close: (() -> Void)?
    @ViewBuilder let extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(danger ? Theme.danger : Theme.accent)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let text {
                        Text(text.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let close {
                    Button { Haptics.tap(); close() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                            .frame(width: 32, height: 32).quietPlate(in: Circle())
                            .tapArea(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Закрыть"))
                }
            }
            extra
        }
        .padding(14)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 6)
        .accessibilityElement(children: .contain)
    }
}

/// Кнопка внутри `StudioCard`: жёлтая или белая, во всю ширину, не ниже 48.
struct StudioCardButton: View {
    let title: String
    var icon: String? = nil
    var primary = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                Text(title.tr).maketFont(16, .semibold).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(primary ? Theme.onAccent : Theme.ink)
            .background(primary ? Theme.fill : Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(primary ? Color.clear : Theme.outline, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Меню над выбранным предметом

/// Слой с меню предмета: над рамкой предмета (`StudioAnchor`, глобальные координаты) — переведённой в координаты
/// слоя; нет места сверху — под ней; всегда внутри свободной области (не под верхними кнопками, рельсом и листом).
/// Касания мимо меню проходят насквозь. Рамка меняется до 30 раз в секунду — поэтому отдельный вид.
struct StudioObjectMenuLayer: View {
    @ObservedObject var studio: ProStudioController
    /// Свободная область — отступы от краёв слоя.
    let limits: EdgeInsets
    var more: () -> Void
    @ObservedObject private var anchor = StudioAnchor.shared

    /// Размер меню: пять кнопок «значок + подпись» с полями.
    static let size = CGSize(width: 344, height: 66)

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

    /// Середина меню: над рамкой, иначе под ней; внутри свободной области. Длинный предмет (лестница) не оставил места ни там,
    /// ни там — меню у верхнего края: внизу подпись размеров и ручка поворота.
    static func place(_ box: CGRect, in size: CGSize, limits: EdgeInsets) -> CGPoint {
        let half = CGSize(width: Self.size.width / 2, height: Self.size.height / 2)
        let gap: CGFloat = 10
        // Под предметом — подпись размеров «220 × 95 см» (до ~32 pt): снизу меню встаёт ниже неё.
        let below: CGFloat = 42
        let top = limits.top + half.height
        let bottom = max(top, size.height - limits.bottom - half.height)
        var y = box.minY - gap - half.height
        if y < top {
            let under = box.maxY + below + half.height
            y = under <= bottom ? under : top
        }
        y = min(max(y, top), bottom)
        let left = limits.leading + half.width
        let right = max(left, size.width - limits.trailing - half.width)
        let x = min(max(box.midX, left), right)
        return CGPoint(x: x, y: y)
    }
}

/// Под часами и зарядом «Внутри» — светлый потолок, «Снаружи» — небо, а сами они в тёмной теме белые: мягкая тень, чтобы их было видно.
struct StudioStatusShade: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark {
            LinearGradient(colors: [Color.black.opacity(0.6), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 130).frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
