import SwiftUI
import UIKit

// MARK: - Ника на экране: плашка, вопрос, панель
// Один графитовый вид, который меняет размер: шар едет, слова сменяются проявлением, содержимое не прыгает. Что написать и какие
// кнопки — `model.line` (Core/NikaCall.swift), где встать — Core/NikaPlacement.swift, когда какой размер — Core/NikaStage.swift.
// Здесь нет ни одного решения: касания и кнопки уходят в `send` и `press`.

/// Плашка, панель или переписка — по размеру из таблицы.
struct NikaStageView: View {
    let field: NikaPlacement.Field
    /// Насколько наша клавиатура закрывает окно снизу.
    let keyboard: CGFloat
    /// Где встанет плашка — сразу, пока она ещё едет: слова страницы поднимаются над ней одним движением. nil — Ника не плашкой.
    var stands: (CGRect?) -> Void = { _ in }
    @ObservedObject private var model = VoiceAssistantModel.shared
    @AppStorage(NikaFloatingOrb.onLeftKey) private var onLeft = false
    @AppStorage(NikaFloatingOrb.yKey) private var storedY: Double = -1
    @State private var pillHeight = NikaPlacement.pill
    @State private var panelHeight: CGFloat = 340
    @State private var chatHeight: CGFloat = 420
    /// Панель и переписка едут за пальцем вниз; плашку переставляют.
    @State private var pull: CGFloat = 0
    @State private var shift: CGSize = .zero
    @Namespace private var space
    /// VoiceOver: открылась панель или переписка — читать с неё.
    @AccessibilityFocusState private var spot: NikaStage.Size?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let curve = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.34)
    /// Палец начинает жест чуть выше полоски — ещё на столько панель и шапка чата ловят его над собой.
    private static let above = NikaPlacement.grip

    private var size: NikaStage.Size { model.stage.size }
    private var whole: Bool { size == .panel && !field.wide }

    private var box: CGRect {
        switch size {
        case .orb, .pill: return NikaPlacement.pill(height: pillHeight, y: storedY, onLeft: onLeft, in: field)
        // Телефон — разговор во весь экран; на iPad — панель сбоку, чтобы экран под ней был виден.
        case .panel: return field.wide ? NikaPlacement.panel(height: panelHeight, onLeft: onLeft, in: field) : CGRect(origin: .zero, size: field.size)
        case .chat: return NikaPlacement.chat(height: chatHeight, keyboard: keyboard, onLeft: onLeft, in: field)
        }
    }

    var body: some View {
        let box = box
        ZStack {
            Color.clear
            if !model.stage.visible || size == .orb {
                // Камера, клавиатура, системное окно: Ники нет совсем; вернётся сама.
            } else if size == .chat {
                chat(box)
            } else {
                plate(box)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Self.curve, value: size)
        .animation(reduceMotion ? nil : Self.curve, value: box)
        .animation(.easeInOut(duration: 0.2), value: model.stage.visible)
        .accessibilityAction(.magicTap) { model.magicTap() }
        .onChange(of: size) { _, now in resized(now) }
        .onChange(of: model.stage.visible && size == .pill ? box : nil, initial: true) { _, now in stands(now) }
        // Плашку подняли рукой — её место не меняется, а кнопки страницы под ней другие.
        .onChange(of: field) { _, _ in stands(model.stage.visible && size == .pill ? box : nil) }
        .onDisappear { stands(nil) }
        .onChange(of: pillHeight, initial: true) { _, now in room(now) }
    }

    private func resized(_ now: NikaStage.Size) {
        pull = 0
        shift = .zero
        room(pillHeight)
        guard UIAccessibility.isVoiceOverRunning, now == .panel || now == .chat else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if model.stage.size == now { spot = now }
        }
    }

    /// Сколько места студии и прогулке оставить плашке: растёт вместе с кнопками вопроса и крупным шрифтом.
    private func room(_ height: CGFloat) {
        let need = size == .orb ? 0 : height + NikaPlacement.gap
        if AssistantBus.shared.nikaRoom != need { AssistantBus.shared.nikaRoom = need }
    }

    // MARK: Плашка, вопрос, панель

    private func plate(_ box: CGRect) -> some View {
        // Крупный шрифт на маленьком экране: содержимое прокручивается, и жест сворачивания ему не мешает — есть «Свернуть».
        let scrolls = !whole && (size == .panel ? panelHeight : pillHeight) > box.height + 1
        let top: CGFloat = size == .panel && !whole ? Self.above : 0
        let x = box.midX + shift.width, y = box.midY - top / 2 + pull + shift.height
        return card(box)
            .padding(.top, top)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { NikaStrip(height: top) }
            .assistantHitArea()
            .modifier(drag(!scrolls))
            .position(x: x, y: y)
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { model.send(.fold) }
            .transition(.opacity)
    }

    private func card(_ box: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: whole ? pull > 0 ? 44 : 0 : size == .panel ? 30 : 32, style: .continuous)
        return content(box)
            .frame(width: box.width, height: box.height, alignment: .top)
            .background { if whole { shape.fill(Theme.background) } else { NikaPlate(shape: shape) } }
            .clipShape(shape)
            .background { NikaFrameProbe() }
            .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 8)
    }

    private func content(_ box: CGRect) -> some View {
        ZStack(alignment: .top) {
            if whole {
                NikaCallScreen(space: space, top: field.top, bottom: field.bottom, spot: $spot).transition(Self.words)
            } else if size == .panel {
                NikaFit(height: $panelHeight, limit: box.height) { NikaPanel(space: space, small: field.size.height < 700, spot: $spot) }
                    .frame(width: box.width)
                    .transition(Self.words)
            } else {
                NikaFit(height: $pillHeight, limit: box.height) { NikaPill(space: space) }
                    .frame(width: box.width)
                    .transition(Self.words)
            }
        }
    }

    /// Прежние слова гаснут быстро, новые проявляются, когда размер уже почти тот.
    private static let words = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.16)),
                                                        removal: .opacity.animation(.easeOut(duration: 0.12)))

    /// Тянут переписку за шапку: сама она прокручивается.
    private func chat(_ box: CGRect) -> some View {
        NikaChat(fits: box.height, height: $chatHeight, above: Self.above, pull: drag(), spot: $spot)
            .frame(width: box.width, height: box.height + Self.above, alignment: .bottom)
            .background(alignment: .bottom) { NikaFrameProbe().frame(height: box.height) }
            .assistantHitArea()
            .position(x: box.midX, y: box.midY - Self.above / 2 + pull)
            .accessibilityAction(.escape) { model.send(.fold) }
            .transition(.opacity)
    }

    // MARK: Жест

    /// Панель и чат: вниз — плашка. Плашка: вверх и вниз (на iPad и вбок) — переставить; в студии стоит на месте экрана.
    /// Считаем по окну: сама Ника едет вместе с пальцем, и её собственные координаты уезжают тоже.
    private func drag(_ on: Bool = true) -> NikaDrag {
        NikaDrag(on: on, changed: { value in
            if size == .pill {
                guard movable else { return }
                shift = CGSize(width: field.wide ? value.translation.width : 0, height: value.translation.height)
            } else {
                pull = max(0, value.translation.height)
            }
        }, ended: { value in
            if size == .pill { place(value) } else { release(value) }
        })
    }

    private var movable: Bool { field.room == nil && !field.lowSheet }

    private func release(_ value: DragGesture.Value) {
        let folds = value.translation.height > 60 || value.predictedEndTranslation.height > 200
        // Одним движением: панель сжимается оттуда, куда её дотянули, а не прыгает назад под палец.
        withAnimation(reduceMotion ? nil : Self.curve) {
            if folds { model.send(.fold) }
            pull = 0
        }
    }

    private func place(_ value: DragGesture.Value) {
        guard movable else { return }
        let from = box
        let y = Double((from.midY + value.translation.height) / max(field.size.height, 1))
        withAnimation(reduceMotion ? nil : Self.curve) {
            storedY = min(max(y, 0), 1)
            if field.wide { onLeft = from.midX + value.predictedEndTranslation.width < field.size.width / 2 }
            shift = .zero
        }
    }
}

/// Жест Ники: плашка и панель берут его целиком, переписка — только на шапку. Важнее кнопок под пальцем: с кнопки тоже тянут,
/// а касание остаётся ей.
struct NikaDrag: ViewModifier {
    var on = true
    let changed: (DragGesture.Value) -> Void
    let ended: (DragGesture.Value) -> Void

    func body(content: Content) -> some View {
        content.highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global).onChanged(changed).onEnded(ended),
                                    including: on ? .all : .subviews)
    }
}

/// Полоса над панелью и перепиской: жест «вниз» начинают чуть выше края. Просто коснулись — это касание мимо, Ника сворачивается.
struct NikaStrip: View {
    let height: CGFloat

    var body: some View {
        if height > 0 {
            Color.clear
                .frame(height: height)
                .contentShape(Rectangle())
                .onTapGesture { VoiceAssistantModel.shared.send(.fold) }
                .accessibilityHidden(true)
        }
    }
}

/// Корпус Ники — шара, плашки и панели: днём графит, вечером — графит светлее фона, с тонкой линией.
struct NikaPlate<Plate: InsettableShape>: View {
    let shape: Plate
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        shape.fill(night ? Theme.panelRaised : Theme.heroPanel)
            .overlay { if night { shape.strokeBorder(Theme.onHero.opacity(0.12), lineWidth: 1) } }
    }
}

// MARK: - Плашка

private struct NikaPill: View {
    let space: Namespace.ID
    @ObservedObject private var model = VoiceAssistantModel.shared
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let line = model.line, buttons = line.buttons
        VStack(spacing: 0) {
            if type.isBig {
                body(line).padding(.vertical, 12)
                HStack(spacing: 10) { mic; cross }.frame(height: NikaPlacement.pill)
            } else {
                HStack(spacing: 0) {
                    body(line)
                    mic
                    Color.clear.frame(width: 10, height: 1)
                    cross
                }
                .padding(.trailing, 8)
                .frame(minHeight: NikaPlacement.pill)
            }
            if !buttons.isEmpty {
                if model.stage.ask == nil { NikaMadeList().padding(.horizontal, 14).padding(.bottom, 10) }
                NikaAnswers(buttons: buttons, state: model.stage.ask?.state)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
    }

    /// Тело: шар и слова. Касание — развернуть.
    private func body(_ line: NikaCall.Line) -> some View {
        let words = line.text { $0.tr }, big = type.isBig
        // Вопрос о деньгах и удалении и готовое дело («Записала 20 000 ₽») видны целиком, остальное — одной строкой.
        let whole = model.stage.ask != nil || !line.buttons.isEmpty
        return HStack(spacing: 10) {
            NikaRing(size: 44, line: 3)
                .matchedGeometryEffect(id: "orb", in: space)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: words.title)
                    .maketFont(16, .semibold, relativeTo: .headline)
                    .foregroundStyle(Theme.onHero)
                    .lineLimit(model.stage.ask != nil ? 5 : big ? 3 : whole ? 2 : 1)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: whole)
                if !words.detail.isEmpty {
                    Text(verbatim: words.detail)
                        .maketFont(14, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(Theme.onHeroMuted)
                        .lineLimit(big ? 3 : 1)
                        .minimumScaleFactor(0.85)
                }
            }
            .contentTransition(.opacity)
            Spacer(minLength: 6)
        }
        .padding(.leading, 8)
        .frame(maxWidth: .infinity, minHeight: NikaPlacement.pill, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { model.orbTapped() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken(words)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.orbTapped() }
        .accessibilityAction(named: Text("Развернуть")) { model.orbTapped() }
        .accessibilityAction(named: Text(verbatim: micLabel)) { model.send(.mic) }
        .accessibilityAction(named: Text("Завершить")) { model.send(.close) }
    }

    private func spoken(_ words: (title: String, detail: String)) -> String {
        var parts = [AssistantMemory.shared.name, words.title]
        if !words.detail.isEmpty { parts.append(words.detail) }
        return parts.joined(separator: ". ")
    }

    private var micLabel: String { (model.stage.hearing ? "Выключить микрофон" : "Включить микрофон").tr }

    private var mic: some View {
        let on = model.stage.micOn
        // В плашке уже есть жёлтая кнопка — микрофон светлым.
        let bright = on && !model.line.buttons.contains(where: NikaAnswers.isMain)
        return Button {
            Haptics.tap()
            model.send(.mic)
        } label: {
            Image(systemName: on ? "mic.fill" : "mic.slash.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(bright ? Theme.onAccent : Theme.onHero)
                .frame(width: 48, height: 48)
                .background(bright ? Theme.fill : Theme.onHero.opacity(0.12), in: Circle())
                .frame(width: 48, height: NikaPlacement.pill)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityHidden(true)
    }

    private var cross: some View {
        Button {
            Haptics.tap()
            model.send(.close)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.onHero)
                .frame(width: 48, height: 48)
                .background(Theme.onHero.opacity(0.12), in: Circle())
                .frame(width: 48, height: NikaPlacement.pill)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityHidden(true)
    }
}

// MARK: - Панель

struct NikaPanel: View {
    let space: Namespace.ID
    /// Маленький экран: шар поменьше.
    let small: Bool
    let spot: AccessibilityFocusState<NikaStage.Size?>.Binding
    @ObservedObject private var model = VoiceAssistantModel.shared
    @AppStorage(NikaPanel.callsKey) private var calls = 0
    @Environment(\.dynamicTypeSize) private var type

    static let callsKey = "nika.calls"

    var body: some View {
        let line = model.line, words = line.text { $0.tr }
        content(line, words).onAppear { calls += 1 }
    }

    private func content(_ line: NikaCall.Line, _ words: (title: String, detail: String)) -> some View {
        VStack(spacing: 0) {
            Capsule().fill(Theme.onHero.opacity(0.3))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Button { model.send(.bigOrb) } label: {
                NikaRing(size: small ? 84 : 110, line: 4, big: true)
                    .matchedGeometryEffect(id: "orb", in: space)
            }
            .buttonStyle(.plain)
            .padding(.top, 20)
            .accessibilityLabel(Text(verbatim: words.detail.isEmpty ? words.title : words.title + ". " + words.detail))
            .accessibilityHint(Text("Коснитесь, чтобы перебить"))
            .accessibilityFocused(spot, equals: .panel)
            Text(verbatim: words.title)
                .maketFont(22, .semibold, relativeTo: .title3)
                .foregroundStyle(Theme.onHero)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .padding(.top, 16)
                .accessibilityHidden(true)
            Text(verbatim: words.detail.isEmpty ? " " : words.detail)
                .maketFont(15, .semibold, relativeTo: .subheadline)
                .foregroundStyle(Theme.onHeroMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
                .accessibilityHidden(true)
            if model.stage.ask == nil { NikaMadeList().padding(.top, 10) }
            if !line.buttons.isEmpty {
                NikaAnswers(buttons: line.buttons, state: model.stage.ask?.state).padding(.top, 14)
            } else if hints {
                examples.padding(.top, 14)
            }
            controls.padding(.top, 18)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
    }

    /// Новичку — три примера: в первых трёх разговорах, пока он не заговорил. На самом крупном шрифте места им нет.
    private var hints: Bool {
        calls <= NikaCall.hintedCalls && model.history.isEmpty && model.transcript.isEmpty && !type.isBig && model.stage.busy != .hearing
    }

    private var examples: some View {
        VStack(spacing: 8) {
            ForEach(Self.starters, id: \.self) { phrase in
                Button { model.sayExample(phrase.tr) } label: {
                    Text(verbatim: "«" + phrase.tr + "»")
                        .maketFont(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(Theme.onHero)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.onHero.opacity(0.12), in: MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }
    static let starters = ["Открой приёмку", "Напомни завтра в 9 позвонить плиточнику", "Потратил 20 тысяч на плитку"]

    private var controls: some View {
        // Панель бывает только на iPad, рядом с экраном: жёлтая кнопка там своя.
        let fold = control("Свернуть", "chevron.down", ink: Theme.onHero, fill: Theme.onHero.opacity(0.12)) { model.send(.fold) }
        let chat = control("Чат", "bubble.left.fill", ink: Theme.onHero, fill: Theme.onHero.opacity(0.12)) { model.send(.chat) }
        let end = control("Завершить", "phone.down.fill", ink: .white, fill: Theme.Day.danger) { model.send(.close) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { fold; chat; end }
            VStack(spacing: 8) { fold; chat; end }
        }
    }

    private func control(_ title: LocalizedStringKey, _ icon: String, ink: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).maketFont(16, .semibold, relativeTo: .headline).lineLimit(1).fixedSize()
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(fill, in: MaketPlate())
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

// MARK: - Кнопки вопроса и сообщения

/// Второй ряд: в строку, не влезли — столбиком, главная сверху. Одни и те же на плашке, в панели и в переписке.
struct NikaAnswers: View {
    let buttons: [NikaCall.Button]
    /// Вопрос, на который отвечают: у удаления главная кнопка красная.
    var state: NikaCall.State?
    /// Светлый лист переписки, а не графит.
    var onSheet = false
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        let faces = buttons.enumerated().map { Face(id: $0.offset, button: $0.element) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ForEach(faces) { face($0.button, wide: false) } }
            VStack(spacing: 8) { ForEach(faces) { face($0.button, wide: true) } }
        }
    }

    private struct Face: Identifiable {
        let id: Int
        let button: NikaCall.Button
    }

    private enum Kind { case main, danger, quiet }

    static func isMain(_ button: NikaCall.Button) -> Bool {
        switch button {
        case .yes, .topUp, .turnOnAI, .again, .allowMic, .read: return true
        default: return false
        }
    }

    private func kind(_ button: NikaCall.Button) -> Kind {
        if case .yes = button, case .erase? = state { return .danger }
        return Self.isMain(button) ? .main : .quiet
    }

    private func face(_ button: NikaCall.Button, wide: Bool) -> some View {
        let kind = kind(button)
        let quietInk = onSheet ? Theme.ink : Theme.onHero
        let quietFill = onSheet ? Theme.panelRaised : Theme.onHero.opacity(0.12)
        let ink = kind == .main ? Theme.onAccent : kind == .danger ? Color.white : quietInk
        let fill = kind == .main ? Theme.fill : kind == .danger ? Theme.Day.danger : quietFill
        return Button { model.press(button) } label: {
            Text(verbatim: button.title { $0.tr })
                .maketFont(16, .semibold, relativeTo: .headline)
                .foregroundStyle(ink)
                .lineLimit(wide ? 3 : 1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: !wide, vertical: false)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(fill, in: MaketPlate())
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

// MARK: - Сделано несколько дел

/// Каждое дело — строкой со своим «Отменить»: одна просьба могла поставить работу, список покупок и задачу.
struct NikaMadeList: View {
    /// Светлый лист переписки, а не графит.
    var onSheet = false
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var letters: [PersonLetter] = []
    @State private var telling = false

    var body: some View {
        if !model.made.isEmpty {
            VStack(spacing: 0) {
                ForEach(model.made) { row($0) }
                if !model.madeLetters.isEmpty {
                    MaketButton(title: "Отправить каждому", icon: "paperplane", fill: true) { letters = model.madeLetters; telling = true }.padding(.top, 6)
                }
            }
            .sheet(isPresented: $telling) { LettersSheet(title: "Каждому своё", note: "Сообщения готовы: выберите, куда отправить", letters: letters) }
        }
    }

    private func row(_ deed: VoiceAssistantModel.MadeDeed) -> some View {
        let ink = onSheet ? Theme.ink : Theme.onHero, quiet = onSheet ? Theme.muted : Theme.onHeroMuted
        return HStack(spacing: 10) {
            Image(systemName: deed.undone ? "arrow.uturn.backward" : "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(deed.undone ? quiet : onSheet ? Theme.accent : Theme.fill)
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: deed.title).font(.subheadline.weight(.semibold)).foregroundStyle(deed.undone ? quiet : ink).strikethrough(deed.undone).lineLimit(2)
                if !deed.detail.isEmpty { Text(verbatim: deed.detail).font(.footnote).foregroundStyle(quiet).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if model.canUndo(deed) {
                Button { model.undoMade(deed.id) } label: {
                    Text("Отменить").font(.subheadline.weight(.semibold)).foregroundStyle(onSheet ? Theme.accent : Theme.fill).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Отменить".tr + ": " + deed.title))
            }
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Шар с кольцом

/// Шар Ники в плашке и панели. Микрофон включён — жёлтое кольцо, дышит от громкости, пока слушает или говорит; выключен — шар
/// серый, кольца нет. Громкость (20 раз в секунду) читает только он: остальное не перерисовывается.
struct NikaRing: View {
    var size: CGFloat
    var line: CGFloat
    /// Большой живой шар панели.
    var big = false
    /// Страница про Нику, а не разговор: шар золотой и тогда, когда микрофон не слушает. Серый там читался как «сломалась».
    var alwaysGold = false
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var voice = HumanVoice.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = model.stage.micOn, off = !alwaysGold && !model.stage.hearing && model.stage.busy == .no
        orb(off: off)
            .frame(width: size, height: size)
            .overlay {
                if on {
                    Circle().stroke(Theme.fill, lineWidth: line)
                        .padding(-line - 1)
                        .scaleEffect(breath)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: breath)
                }
            }
            .padding(line + 1)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func orb(off: Bool) -> some View {
        if big, !off {
            NikaVoiceOrb(size: size, isSpeaking: model.stage.busy == .speaking || bus.assistantLevel > 0.15, pace: pace)
        } else {
            NikaOrb(size: size, isOff: off)
        }
    }

    private var pace: NikaMotion.Pace {
        switch model.stage.busy {
        case .speaking, .hearing: return .full
        case .thinking: return .calm
        case .no: return model.stage.micOn ? .full : .still
        }
    }

    /// Кольцо шире, чем громче; «Уменьшение движения» — стоит.
    private var breath: CGFloat {
        guard !reduceMotion else { return 1 }
        let level = model.stage.busy == .speaking ? voice.level : bus.assistantLevel
        return 1 + CGFloat(min(level, 1)) * (big ? 0.10 : 0.08)
    }
}

// MARK: - Мелочи

private struct NikaHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Содержимое своей высоты; выше предела (крупный шрифт на маленьком экране) — прокручивается.
struct NikaFit<Content: View>: View {
    @Binding var height: CGFloat
    let limit: CGFloat
    let content: Content

    init(height: Binding<CGFloat>, limit: CGFloat, @ViewBuilder content: () -> Content) {
        _height = height
        self.limit = limit
        self.content = content()
    }

    var body: some View {
        if height > limit + 1 {
            ScrollView { content.nikaHeight($height) }.scrollIndicators(.hidden)
        } else {
            content.nikaHeight($height)
        }
    }
}

extension View {
    /// Высота содержимого: корпус подстраивается под слова и крупный шрифт.
    func nikaHeight(_ height: Binding<CGFloat>) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .background { GeometryReader { geo in Color.clear.preference(key: NikaHeightKey.self, value: geo.size.height) } }
            .onPreferenceChange(NikaHeightKey.self) { value in
                MainActor.assumeIsolated { if value > 1, abs(value - height.wrappedValue) > 0.5 { height.wrappedValue = value } }
            }
    }
}

/// Рамка плашки, панели или переписки — окну: «Отменить» и ход задач встают над ней.
private struct NikaFrameProbe: View {
    var body: some View {
        GeometryReader { geo in Color.clear.preference(key: NikaOrbFrameKey.self, value: geo.frame(in: .global)) }
    }
}

/// Место плашки в студии и прогулке: пусто, пока Ника — шар; стала плашкой — экран раздвигается сам. Метка стоит всегда: где
/// встать, Ника знает раньше, чем станет плашкой.
struct NikaRoom: View {
    /// Своя копия: громкость в той же шине меняется 20 раз в секунду.
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .frame(maxWidth: NikaPlacement.pillWidest)
            .frame(height: height)
            // Плашка — на просвет ниже верхнего ряда.
            .background(alignment: .top) { NikaRoomProbe().frame(height: 1).padding(.top, NikaPlacement.gap) }
            .accessibilityHidden(true)
            .animation(reduceMotion ? nil : NikaStageView.curve, value: height)
            .onReceive(AssistantBus.shared.$nikaRoom.removeDuplicates()) { height = $0 }
    }
}

/// Студия: сколько места занять плашке под верхней строкой. Пример с правками занят — просьба открыть другое его не закроет.
struct NikaInStudio: ViewModifier {
    @Binding var room: CGFloat
    let edited: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onReceive(AssistantBus.shared.$nikaRoom.removeDuplicates()) { next in
                withAnimation(reduceMotion ? nil : NikaStageView.curve) { room = next }
            }
            .holdsScreen(edited)
    }
}

private struct NikaRoomProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> NikaRoomView {
        let view = NikaRoomView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: NikaRoomView, context: Context) {}
}

final class NikaRoomView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { AssistantOrbRegistry.shared.add(self) } else { AssistantOrbRegistry.shared.remove(self) }
        AssistantOverlay.shared.look()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        AssistantOverlay.shared.look()
    }
}
