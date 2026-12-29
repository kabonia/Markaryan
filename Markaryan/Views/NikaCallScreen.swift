import SwiftUI

// MARK: - Разговор с Никой во весь экран (телефон)
// Посередине — живой шар и крупные слова: что она слышит, что ответила и что спрашивает. Внизу — примеры, камера, микрофон и
// «Свернуть». Решений здесь нет: слова и кнопки — `model.line`, касания уходят в `send` и `press`, как у плашки.

struct NikaCallScreen: View {
    let space: Namespace.ID
    /// Безопасная зона окна: сам экран занимает его целиком.
    let top: CGFloat
    let bottom: CGFloat
    let spot: AccessibilityFocusState<NikaStage.Size?>.Binding
    @ObservedObject private var model = VoiceAssistantModel.shared
    @AppStorage(NikaPanel.callsKey) private var calls = 0
    @Environment(\.dynamicTypeSize) private var type
    @State private var tall: CGFloat = 0

    private var hearing: Bool { model.stage.busy == .hearing || model.stage.busy == .no && !model.transcript.isEmpty }

    /// Без согласия на ИИ реплики идут рядом с сохранённым разговором: последняя — из них.
    private var talk: [AssistantTurn] { model.history + model.aside }

    /// Что сказал человек — тихо над ответом.
    private var asked: String? {
        guard !hearing, let said = talk.last(where: { $0.role == "user" })?.text, answer != nil else { return nil }
        return said
    }

    /// Ответ целиком, пока он последний; дело с кнопками говорит само за себя.
    private var answer: String? {
        guard model.line.buttons.isEmpty, model.stage.busy != .thinking, model.transcript.isEmpty else { return nil }
        if !model.writing.isEmpty { return model.writing }
        guard let last = talk.last, last.role == "assistant" else { return nil }
        return last.text
    }

    var body: some View {
        let line = model.line, words = line.text { $0.tr }
        VStack(spacing: 0) {
            bar
            ScrollView {
                VStack(spacing: 0) {
                    orb(words)
                    says(words).padding(.top, 26)
                    if model.stage.ask == nil { NikaMadeList(onSheet: true).padding(.top, 18) }
                    if !line.buttons.isEmpty { NikaAnswers(buttons: line.buttons, state: model.stage.ask?.state, onSheet: true).padding(.top, 20) }
                }
                .frame(maxWidth: .infinity, minHeight: max(0, tall - 1))
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background { GeometryReader { box in Color.clear.onChange(of: box.size.height, initial: true) { _, now in tall = now } } }
            if line.buttons.isEmpty { examples }
            controls
        }
        .padding(.top, top)
        .padding(.bottom, max(bottom, 12))
        .animation(.easeInOut(duration: 0.25), value: answer == nil)
        .onAppear { calls += 1 }
    }

    // MARK: Верх

    private var bar: some View {
        HStack(spacing: 8) {
            round("xmark", "Завершить") { model.send(.close) }
            Spacer()
            round("bubble.left", "Чат") { model.send(.chat) }
            Menu {
                Button { model.newConversation() } label: { Label("Новый разговор", systemImage: "plus.bubble") }
                Button { model.openConversations() } label: { Label("Разговоры", systemImage: "clock.arrow.circlepath") }
                Button { model.openMemory() } label: { Label("Память", systemImage: "brain") }
                Button { model.send(.fold); AppNavigator.shared.go(.nikaHome) } label: { Label("Что умеет Ника", systemImage: "sparkles") }
            } label: { face("ellipsis", 48) }
            .accessibilityLabel(Text("Ещё"))
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func round(_ icon: String, _ label: LocalizedStringKey, side: CGFloat = 48, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { face(icon, side) }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel(Text(label))
    }

    private func face(_ icon: String, _ side: CGFloat) -> some View {
        Image(systemName: icon).font(.system(size: side * 0.36, weight: .semibold)).foregroundStyle(Theme.ink)
            .frame(width: side, height: side)
            .background(Theme.panel, in: Circle())
            .contentShape(Circle())
    }

    // MARK: Середина

    /// Длинному ответу — место: шар поменьше.
    private var orbSize: CGFloat { answer.map { $0.count > 90 } == true || type.isBig ? 112 : 172 }

    private func orb(_ words: (title: String, detail: String)) -> some View {
        Button { model.send(.bigOrb) } label: {
            NikaRing(size: orbSize, line: 0, big: true).matchedGeometryEffect(id: "orb", in: space)
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: orbSize)
        .accessibilityLabel(Text(verbatim: words.detail.isEmpty ? words.title : words.title + ". " + words.detail))
        .accessibilityHint(Text("Коснитесь, чтобы перебить"))
        .accessibilityFocused(spot, equals: .panel)
    }

    @ViewBuilder private func says(_ words: (title: String, detail: String)) -> some View {
        VStack(spacing: 10) {
            if !model.transcript.isEmpty {
                big(model.transcript)
            } else if let answer {
                if let asked { Text(verbatim: asked).font(.subheadline).foregroundStyle(Theme.muted) }
                Text(NikaAnswerText.styled(answer)).maketFont(answer.count > 160 ? 19 : 25, .semibold, relativeTo: .title2).tracking(-0.4).foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
            } else if model.stage.ask != nil || !model.line.buttons.isEmpty {
                big(words.title)
                if !words.detail.isEmpty { Text(verbatim: words.detail).font(.body).foregroundStyle(Theme.muted) }
            } else {
                Text(verbatim: words.title).font(.title3).foregroundStyle(Theme.muted)
                if !words.detail.isEmpty, words.detail != words.title { Text(verbatim: words.detail).font(.subheadline).foregroundStyle(Theme.faint) }
            }
        }
        .multilineTextAlignment(.center)
        .contentTransition(.opacity)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func big(_ text: String) -> some View {
        Text(verbatim: text.held).maketFont(27, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.ink)
    }

    // MARK: Низ

    private var examples: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NikaPanel.starters, id: \.self) { phrase in
                    Button { model.sayExample(phrase.tr) } label: {
                        Text(verbatim: phrase.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            .padding(.horizontal, 18).frame(minHeight: 48)
                            .background(Theme.panel, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 22)
    }

    private var controls: some View {
        let on = model.stage.micOn
        return HStack(spacing: 30) {
            round("camera", "Спросить по фото", side: 58) { model.send(.chat); NikaPhotoPicker.shared.camera() }
            Button { Haptics.tap(); model.send(.mic) } label: {
                Image(systemName: on ? "mic.fill" : "mic.slash.fill").font(.system(size: 32, weight: .medium)).foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    .frame(width: 88, height: 88)
                    .background(on ? Theme.fill : Theme.panelRaised, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel(Text(model.stage.hearing ? "Выключить микрофон" : "Включить микрофон"))
            round("chevron.down", "Свернуть", side: 58) { model.send(.fold) }
        }
        .padding(.bottom, 10)
    }
}
