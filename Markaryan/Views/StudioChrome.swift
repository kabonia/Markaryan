import SwiftUI

// MARK: - Хром студии: плавающие стеклянные кнопки поверх плана и 3D
// Рельс справа, «Скажите, что сделать», «Отменить / Вернуть», нижняя карточка вкладок с высотами, меню над предметом.
// Здесь — внешний вид и жесты; что делает каждая кнопка, решает ProStudio.swift.

/// Размеры хрома студии.
enum StudioChromeMetrics {
    /// Кнопка рельса и верхних кнопок.
    static let button: CGFloat = 44
    /// Ширина рельса справа.
    static let railWidth: CGFloat = 52
    /// Полоса справа под рельс (рельс и отступы): меню предмета и подсказки туда не заходят.
    static let railReserve: CGFloat = 72
    /// Верхние кнопки (× и «Скажите, что сделать») с отступом под ними.
    static let topReserve: CGFloat = 56
    /// Скругление нижней карточки и листа.
    static let cardRadius: CGFloat = 26

    /// Высота рельса из `count` кнопок.
    static func railHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * button + CGFloat(max(0, count - 1)) * 2 + 8
    }

    /// Свёрнутая карточка вкладок — от нижнего края экрана: над полоской «домой», без неё — 8 pt.
    static func cardBottom(safeBottom: CGFloat) -> CGFloat {
        safeBottom > 0 ? max(8, safeBottom - 14) : 8
    }
}

// MARK: - Рельс справа

/// Вертикальная стеклянная капсула 52 pt с кнопками 44 pt.
struct StudioRail<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 2) { content }
            .padding(4)
            .frame(width: StudioChromeMetrics.railWidth)
            .glassSurface(in: Capsule())
    }
}

/// Значок кнопки рельса: 44 × 44, нажимается вся площадь (для кнопок и меню).
struct StudioRailIcon: View {
    let symbol: String
    var tint: Color = Theme.ink

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: StudioChromeMetrics.button, height: StudioChromeMetrics.button)
            .contentShape(Rectangle())
    }
}

/// Кнопка рельса со значком. `label` — русский ключ для VoiceOver.
struct StudioRailButton: View {
    let symbol: String
    let label: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            StudioRailIcon(symbol: symbol, tint: enabled ? Theme.ink : Theme.faint)
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .disabled(!enabled)
        .accessibilityLabel(Text(label.tr))
    }
}

/// 2D/3D: залитый акцентом круг. Подпись — куда переключит: в 2D «3D», в 3D и снаружи — «2D».
struct StudioModeToggle: View {
    /// «3D» или «2D».
    let target: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            Text(verbatim: target)
                .font(.system(size: 14.5, weight: .heavy))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 42, height: 42)
                .background(Theme.accentGradient, in: Circle())
                .shadow(color: Theme.accent.opacity(0.35), radius: 6, x: 0, y: 3)
                .frame(width: StudioChromeMetrics.button, height: StudioChromeMetrics.button)
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .disabled(!enabled)
        .accessibilityLabel(Text(LocalizedStringKey(target == "3D" ? "Показать в 3D" : "2D‑план")))
    }
}

/// Итог сметы под «₽» на рельсе: «940», «184 т», «1,2 млн».
enum StudioRailMoney {
    static func compact(_ value: Double) -> String {
        guard value.isFinite, value >= 1 else { return "" }
        if value >= 1_000_000 { return String(format: "%@ млн".tr, ProStudioController.metres(value / 1_000_000, digits: 1)) }
        if value >= 1000 { return String(format: "%lld т".tr, Int((value / 1000).rounded())) }
        return String(Int(value.rounded()))
    }
}

/// «Смета» на рельсе: «₽» и короткий итог под ним.
struct StudioRailEstimate: View {
    let total: Double
    var enabled = true
    let action: () -> Void

    private var short: String { StudioRailMoney.compact(total) }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 0) {
                Text(verbatim: "₽").font(.system(size: 17, weight: .bold))
                if !short.isEmpty {
                    Text(short).font(.system(size: 9.5, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .foregroundStyle(enabled ? Theme.ink : Theme.faint)
            .frame(width: StudioChromeMetrics.button, height: StudioChromeMetrics.button)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .disabled(!enabled)
        .accessibilityLabel(Text("Смета"))
        .accessibilityValue(Text(total >= 1 ? StudioMoney.full(total) : ""))
    }
}

// MARK: - Верх: «Скажите, что сделать»

/// Стеклянная капсула с маленьким шаром помощника: касание — помощник слушает.
/// Подпись не меняется; после сохранения на пару секунд на шаре — зелёная галочка.
struct StudioVoiceCapsule: View {
    var saved = false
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
                                .background(Circle().fill(Color.white).padding(1))
                                .offset(x: 4, y: 3)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text("Скажите, что сделать")
                    .foregroundStyle(Theme.inkSecondary)
                    .font(.system(size: 14.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.leading, 9)
            .padding(.trailing, 16)
            .frame(height: StudioChromeMetrics.button)
            .glassSurface(in: Capsule(), interactive: true)
            .contentShape(Capsule())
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
        .glassSurface(in: Capsule())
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

/// Одна строка вкладок: значок и подпись 11,5 pt. Выбранная — акцентный текст на светлой акцентной подложке.
struct StudioTabRow: View {
    let items: [StudioTabItem]
    let selected: String?
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in tab(item) }
        }
    }

    private func tab(_ item: StudioTabItem) -> some View {
        let on = item.id == selected
        return Button { Haptics.selection(); select(item.id) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(height: 21)
                Text(item.title.tr)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.accent : Theme.inkSecondary)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accentTint) }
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
/// Тянется за ручку и строку вкладок, отпускание — к ближайшей высоте. Ставьте в контейнер, который заходит под
/// полоску «домой» (`ignoresSafeArea(.container, edges: .bottom)`): отступ снизу лист делает сам.
struct StudioBottomSheet<Content: View>: View {
    let tabs: [StudioTabItem]
    let selected: String?
    let detent: StudioSheetDetent
    /// Высоты развёрнутого листа от нижнего края экрана.
    let halfHeight: CGFloat
    let fullHeight: CGFloat
    /// Полоска «домой» снизу.
    let safeBottom: CGFloat
    let select: (String) -> Void
    /// Новая высота (свернуть — `.collapsed`).
    let setDetent: (StudioSheetDetent) -> Void
    /// Высота свёрнутой карточки (для раскладки кнопок над ней).
    let onCardHeight: (CGFloat) -> Void
    let content: Content

    @State private var drag: CGFloat = 0
    /// Высота свёрнутой карточки; 0 — ещё не измерена (первое измерение всегда уходит в `onCardHeight`).
    @State private var cardHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tabs: [StudioTabItem], selected: String?, detent: StudioSheetDetent, halfHeight: CGFloat, fullHeight: CGFloat,
         safeBottom: CGFloat, select: @escaping (String) -> Void, setDetent: @escaping (StudioSheetDetent) -> Void,
         onCardHeight: @escaping (CGFloat) -> Void, @ViewBuilder content: () -> Content) {
        self.tabs = tabs
        self.selected = selected
        self.detent = detent
        self.halfHeight = halfHeight
        self.fullHeight = fullHeight
        self.safeBottom = safeBottom
        self.select = select
        self.setDetent = setDetent
        self.onCardHeight = onCardHeight
        self.content = content()
    }

    var body: some View {
        if detent == .collapsed {
            card
                .transition(.opacity)
        } else {
            sheet
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var cardBottom: CGFloat { StudioChromeMetrics.cardBottom(safeBottom: safeBottom) }

    /// Свёрнутая карточка от нижнего края экрана.
    private var collapsedHeight: CGFloat { cardBottom + cardHeight }

    private var baseHeight: CGFloat { detent == .full ? fullHeight : halfHeight }

    /// Высота листа под пальцем.
    private var liveHeight: CGFloat {
        min(max(fullHeight, collapsedHeight), max(collapsedHeight, baseHeight - drag))
    }

    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.32) }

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
        .offset(y: min(0, drag) * 0.15)
        .gesture(cardDrag)
        .padding(.horizontal, 8)
        .padding(.bottom, cardBottom)
    }

    private func reportCard(_ height: CGFloat) {
        guard height > 10, abs(height - cardHeight) > 0.5 else { return }
        cardHeight = height
        onCardHeight(height)
    }

    /// Карточку потянули вверх — лист на половину (резко вверх — на весь экран).
    private var cardDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in drag = value.translation.height }
            .onEnded { value in
                withAnimation(animation) { drag = 0 }
                guard value.translation.height < -24 else { return }
                setDetent(value.predictedEndTranslation.height < -(halfHeight + 140) ? .full : .half)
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
                let end = baseHeight - value.predictedEndTranslation.height
                let options: [(StudioSheetDetent, CGFloat)] = [(.collapsed, collapsedHeight), (.half, halfHeight), (.full, fullHeight)]
                let target = options.min { abs($0.1 - end) < abs($1.1 - end) }?.0 ?? .half
                withAnimation(animation) { drag = 0 }
                if target != detent { setDetent(target) }
            }
    }

    // MARK: Ручка

    /// Касание ручки: свёрнуто → половина → весь экран → половина.
    private var grabber: some View {
        Capsule()
            .fill(Theme.faint.opacity(0.55))
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 7)
            .padding(.bottom, 3)
            .contentShape(Rectangle())
            .onTapGesture { cycle() }
            .accessibilityElement()
            .accessibilityLabel(Text(LocalizedStringKey(detent == .full ? "Свернуть" : "Развернуть")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { cycle() }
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

    /// Размер тёмного меню (3 кнопки, черта, «ещё»).
    static let size = CGSize(width: 228, height: 44)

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
