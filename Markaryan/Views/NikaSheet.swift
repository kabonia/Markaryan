//
//  NikaSheet.swift
//  Переписка с Никой: светлый лист до 70 % экрана, верх экрана живой.
//
//  Микрофон в ней выключен, ответы — текстом, вслух — по кнопке. Пусто — готовые вопросы по делу (`NikaFacts`) и «Ещё примеры».
//  Поле — во всю ширину, 1–4 строки, кнопки под ним; черновик и снимок живут в `NikaDraft` и не теряются, когда чат свернули.
//  Вопрос «делаем?», цена, «Пополнить», «Отменить» — те же кнопки, что на плашке (`NikaAnswers`).
//

import CoreText
import SwiftUI
import UIKit

// MARK: - Цвета и шрифты

enum NikaInk {
    /// Поля, подсказки, круглые кнопки.
    static let panel2 = Theme.panelRaised
    /// Пузырь человека: жёлтый с чёрными словами — своё видно сразу; ответ Ники — на тихой карточке.
    static let panel3 = Theme.fill
    static let text3 = Theme.faint
    /// Акцентные надписи и значки других экранов.
    static let accentInk = Theme.accent
    static let sheetRadius: CGFloat = Theme.Radius.sheet

    /// Промежуточные веса SF. Мельче 13 не бывает; растёт с «Крупным шрифтом».
    static func font(_ size: CGFloat, _ weight: CGFloat) -> Font {
        let scaled = UIFontMetrics.default.scaledValue(for: max(13, size))
        let font = UIFont.systemFont(ofSize: scaled, weight: UIFont.Weight(rawValue: weight))
        return Font(unsafeBitCast(font, to: CTFont.self))
    }
    static let w550: CGFloat = 0.265
    static let w650: CGFloat = 0.35
    static let w750: CGFloat = 0.48
}

// MARK: - Черновик

/// Недописанное сообщение: живёт, пока приложение открыто, — свернули чат, ушли снимать, вернулись, а слова на месте.
@MainActor final class NikaDraft: ObservableObject {
    static let shared = NikaDraft()
    @Published var text = ""
    /// Снимок к вопросу: уйдёт вместе со словами.
    @Published var photo: UIImage?
    var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// MARK: - Лист

struct NikaChat: View {
    /// Сколько места есть; `height` — сколько занимает содержимое.
    let fits: CGFloat
    @Binding var height: CGFloat
    /// Полоса над шапкой, где жест «вниз» ещё её; тянут за шапку — остальное прокручивается.
    let above: CGFloat
    let pull: NikaDrag
    let spot: AccessibilityFocusState<NikaStage.Size?>.Binding
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var top: CGFloat = 0
    @State private var talk: CGFloat = 0
    @State private var bottom: CGFloat = 0
    @State private var examples = false

    private var turns: [AssistantTurn] { model.history + model.aside }
    private var empty: Bool { turns.isEmpty && model.transcript.isEmpty && model.question == nil }

    var body: some View {
        sheet
            .frame(height: fits)
            .overlay(alignment: .top) {
                NikaStrip(height: above)
                    .modifier(pull)
                    .offset(y: -above)
            }
            // Клавиатура iPad: Esc сворачивает.
            .background {
                Button("Свернуть") { model.send(.fold) }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .onChange(of: top + talk + bottom, initial: true) { _, sum in
                if sum > 100, abs(sum - height) > 0.5 { height = sum }
            }
            .accessibilityElement(children: .contain)
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(Theme.stroke)
                    .frame(width: 38, height: 5)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
                NikaChatHeader(spot: spot)
            }
            .contentShape(Rectangle())
            .modifier(pull)
            .nikaHeight($top)
            ScrollView {
                content.nikaHeight($talk)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(empty ? .top : .bottom)
            .scrollDismissesKeyboard(.interactively)
            NikaComposer().nikaHeight($bottom)
        }
        .padding(.horizontal, 16)
        .clipShape(RoundedRectangle(cornerRadius: NikaInk.sheetRadius, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: NikaInk.sheetRadius, style: .continuous)
                .fill(Theme.sheet)
                .shadow(color: Color.black.opacity(0.24), radius: 20, x: 0, y: -6)
        }
    }

    @ViewBuilder private var content: some View {
        if examples {
            NikaExampleList { examples = false }
        } else if empty {
            NikaStart { examples = true }
        } else {
            NikaTalk(turns: turns)
        }
    }
}

// MARK: - Шапка: шар 36, имя, «Ещё», «Свернуть», «Закрыть»

private struct NikaChatHeader: View {
    let spot: AccessibilityFocusState<NikaStage.Size?>.Binding
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var consent = AIConsent.shared
    @ObservedObject private var bus = AssistantBus.shared
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 8) {
            if !type.isBig { NikaOrb(size: 36, isOff: consent.record?.granted == false) }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: memory.name)
                    .maketFont(18, .semibold, relativeTo: .headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(verbatim: about)
                    .maketFont(14, .semibold, relativeTo: .footnote)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .wholeWords(about)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(spot, equals: .chat)
            Spacer(minLength: 4)
            more
            round("chevron.down", "Свернуть") { model.send(.fold) }
            round("xmark", "Закрыть") { model.send(.close) }
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// «Вижу: Кухня» — только в комнате; иначе — кто она.
    private var about: String {
        if let room = model.focusRoom { return String(format: "Вижу: %@".tr, room.tr) }
        return "помощник по ремонту".tr
    }

    private var more: some View {
        Menu {
            Button { model.newConversation() } label: { Label("Новый разговор", systemImage: "plus.bubble") }
            Button { model.openConversations() } label: { Label("Разговоры", systemImage: "clock.arrow.circlepath") }
            Button { model.openMemory() } label: { Label("Память", systemImage: "brain") }
            Button { model.openSupport() } label: { Label("Позвать человека", systemImage: "person.wave.2") }
        } label: {
            face("ellipsis")
        }
        .accessibilityLabel(Text("Ещё"))
    }

    private func round(_ icon: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: { face(icon) }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel(Text(label))
    }

    private func face(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .frame(width: MaketRound.side, height: MaketRound.side)
            .background(Theme.panel, in: MaketRound())
            .overlay(MaketRound().strokeBorder(Theme.hairline, lineWidth: 1))
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
    }
}

// MARK: - С чего начать

/// Пусто: готовые вопросы — по тому, что в объекте есть, а новому человеку — с чего начать.
private struct NikaStart: View {
    let showExamples: () -> Void
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var bus = AssistantBus.shared

    var body: some View {
        let questions = AssistantKnowledge.questions(HelperCenter.shared.store, room: bus.studioRoom)
        VStack(alignment: .leading, spacing: 8) {
            Text("Спросите или попросите сделать").sectionTitleStyle()
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(questions.enumerated()), id: \.offset) { _, question in
                let title = question.title { $0.tr }.held
                NikaPhraseRow(icon: question.symbol, text: title) { model.send(typed: title) }
            }
            NikaPhraseRow(icon: "text.bubble", text: "Ещё примеры".tr, action: showExamples)
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Ещё примеры»: касание ставит фразу в поле, не отправляет, — её можно поправить.
private struct NikaExampleList: View {
    let back: () -> Void
    private static let titles = ["deeds": "Записать и напомнить", "estimate": "Деньги и смета", "object": "Объект", "studio": "В 3D‑студии", "measure": "Измерить",
                                 "house": "Дом и прогулка", "new": "Открыть", "reach": "Люди и магазины"]
    private static let order = ["deeds", "estimate", "object", "new", "studio", "measure", "house", "reach"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Назад", action: back)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.quiet)
            ForEach(Self.order, id: \.self) { group in
                Text(verbatim: (Self.titles[group] ?? "").tr)
                    .maketFont(17, .semibold, relativeTo: .headline)
                    .foregroundStyle(Theme.ink)
                    .padding(.top, 8)
                    .accessibilityAddTraits(.isHeader)
                ForEach(NikaExamples.phrases(group), id: \.self) { phrase in
                    NikaPhraseRow(icon: nil, text: phrase.tr) {
                        NikaDraft.shared.text = phrase.tr
                        back()
                    }
                }
            }
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NikaPhraseRow: View {
    let icon: String?
    let text: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30)
                        .accessibilityHidden(true)
                }
                Text(verbatim: text)
                    .maketFont(16, .semibold, relativeTo: .body)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Переписка

private struct NikaTalk: View {
    let turns: [AssistantTurn]
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(turns.enumerated()), id: \.offset) { index, turn in
                if turn.role == "user" {
                    if let photo = turn.photo {
                        NikaTalkPhoto(name: photo, talk: model.currentConversation).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    NikaUserBubble(text: turn.text)
                } else {
                    NikaAnswer(text: turn.text, last: index == turns.count - 1, photo: index > 0 ? turns[index - 1].photo : nil)
                }
            }
            if !model.writing.isEmpty { NikaAnswer(text: model.writing, last: false, photo: nil) }
            if !model.transcript.isEmpty, model.stage.busy != .no, turns.last(where: { $0.role == "user" })?.text != model.transcript {
                NikaUserBubble(text: model.transcript)
            }
            status
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Под последним ответом — то же, что на плашке: думает, вопрос с ценой, «Пополнить», «Показать» и «Отменить».
    @ViewBuilder private var status: some View {
        let line = model.line, words = line.text { $0.tr }
        if model.showsPlan { NikaPlanCard() }
        if model.stage.ask == nil { NikaMadeList(onSheet: true) }
        if !line.buttons.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if model.stage.ask == nil {
                    Text(verbatim: words.detail.isEmpty ? words.title : words.title + " · " + words.detail)
                        .maketFont(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(Theme.ink)
                }
                NikaAnswers(buttons: line.buttons, state: model.stage.ask?.state, onSheet: true)
            }
        } else if model.stage.busy == .thinking {
            HStack(spacing: 10) {
                NikaThinkingDots()
                // «Смотрю на снимок» — видно, что идёт; обычный ответ — просто точки.
                if case .opening? = model.stage.news?.state {
                    Text(verbatim: words.title).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                }
            }
        } else if model.canUndo, turns.last?.role == "assistant" {
            Button("Отменить") { model.undoLast() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.quiet)
        }
        if model.noConsent, model.stage.busy == .no, line.buttons.isEmpty {
            Button("Включить ИИ") { model.giveConsent() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.quiet)
        }
    }
}

/// Пузырь человека: справа, жёлтый.
private struct NikaUserBubble: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .maketFont(17, .medium, relativeTo: .body)
            .lineSpacing(2)
            .foregroundStyle(Theme.onAccent)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .background(NikaInk.panel3, in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous))
            .padding(.leading, 48)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .textSelection(.enabled)
    }
}

/// Ответ Ники: текст 17; под последним — «Озвучить», «Скопировать», «Отправить», а у вопроса с фото — «Записать замечанием».
/// **Жирное** из ответа — жирным.
private struct NikaAnswer: View {
    let text: String
    let last: Bool
    /// Снимок, про который спросили.
    let photo: String?
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(NikaAnswerText.styled(text))
                .maketFont(17, .regular, relativeTo: .body)
                .lineSpacing(3.5)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.vertical, 12).padding(.horizontal, 16)
                .background(Theme.panel, in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 6, bottomTrailingRadius: 22, topTrailingRadius: 22, style: .continuous))
                .padding(.trailing, 28)
            if last, model.stage.busy == .no || model.stage.busy == .speaking { actions }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 16) { listen; copy; send }
                if photo != nil { remark }
            }
            VStack(alignment: .leading, spacing: 2) { listen; copy; send; if photo != nil { remark } }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.quiet)
    }

    private var listen: some View {
        let speaking = model.stage.busy == .speaking
        return Button(speaking ? "Остановить" : "Озвучить") { model.readAloud(text) }
    }

    private var copy: some View {
        Button(copied ? "Скопировано" : "Скопировать") {
            UIPasteboard.general.string = text
            Haptics.success()
            copied = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }

    private var send: some View { Button("Отправить") { model.share(text, photo: photo) } }

    @ViewBuilder private var remark: some View {
        if let photo { Button("Записать замечанием") { model.remark(text, photo: photo) } }
    }
}

/// **Жирное** из ответа — жирным.
enum NikaAnswerText {
    static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Три точки «думает».
private struct NikaThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time - Double(index) * 0.2).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 7, height: 7)
                        .opacity(reduceMotion ? 0.6 : 0.25 + 0.75 * (0.5 - 0.5 * cos(phase * 2 * .pi)))
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityLabel(Text("Думаю…"))
    }
}

// MARK: - Поле и кнопки под ним

private struct NikaComposer: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var draft = NikaDraft.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @FocusState private var focused: Bool

    /// Вопрос с фото платный: цена и «Пополнить» — на самой кнопке, до отправки.
    private var gate: AIGate { billing.gate(.photoQuestion, online: network.online) }
    /// Ждём ответа на прежний вопрос: новый отправится после него, набранное остаётся в поле.
    private var waiting: Bool { model.stage.busy == .thinking }

    var body: some View {
        VStack(spacing: 8) {
            if let photo = draft.photo { NikaAttachedPhoto(photo: photo) { draft.photo = nil } }
            field
            HStack(spacing: 8) {
                source("camera", "Снять") { NikaPhotoPicker.shared.camera() }
                source("photo.on.rectangle", "Из галереи") { NikaPhotoPicker.shared.gallery() }
                Spacer(minLength: 0)
                if let photo = draft.photo { askPhoto(photo) } else if draft.blank { speak } else { sendButton }
            }
            Text(verbatim: footer)
                .maketFont(13, .medium, relativeTo: .footnote)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
        .onChange(of: focused) { _, now in if !now { AssistantOverlay.shared.endTyping() } }
        .onDisappear { AssistantOverlay.shared.endTyping() }
    }

    private var footer: String { draft.photo == nil ? NikaPayText.footer(billing.me?.questions) : gate.note ?? NikaPayText.footer(billing.me?.questions) }

    /// «Снять», «Из галереи»: значок 50×50, слово — для VoiceOver.
    private func source(_ icon: String, _ label: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            focused = false
            run()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 50, height: 50)
                .background(Theme.panelRaised, in: MaketPlate())
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label))
    }

    /// «Спросить · 3 кредита»; не хватает — «Пополнить»: вернётся человек к тому же вопросу и снимку.
    private func askPhoto(_ photo: UIImage) -> some View {
        let gate = gate
        return plate(Text(verbatim: gate.button("Спросить")), gate.action == .run ? "camera.viewfinder" : nil) {
            Haptics.tap()
            switch gate.action {
            case .topUp: model.press(.topUp)
            case .retry: Task { await billing.refresh() }
            case .wait: break
            case .run:
                focused = false
                let said = draft.text
                draft.text = ""
                draft.photo = nil
                model.ask(said, photo: photo)
            }
        }
        .disabled(!gate.enabled || waiting)
        .opacity(gate.enabled && !waiting ? 1 : 0.5)
    }

    private var field: some View {
        TextField(draft.photo == nil ? "Напишите Нике…" : "Что спросить про фото?", text: $draft.text, axis: .vertical)
            .lineLimit(1...4)
            .maketFont(17, .regular, relativeTo: .body)
            .foregroundStyle(Theme.ink)
            .focused($focused)
            .submitLabel(.send)
            // Вопрос с фото платный: его отправляет своя кнопка с ценой.
            .submits($draft.text) { if draft.photo == nil { send() } }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .frame(minHeight: 52)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            // Окно Ники должно стать ключевым до клавиатуры: первое касание включает ввод, дальше — обычное поле.
            .overlay {
                if !focused {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { activate() }
                        .accessibilityHidden(true)
                }
            }
    }

    private var speak: some View {
        // Пока Ника ждёт ответа, жёлтый — ответ, а не «Говорить».
        action("Говорить", "mic.fill", quiet: model.stage.ask != nil) {
            focused = false
            model.send(.talk)
        }
        .accessibilityHint(Text("Сказать голосом"))
    }

    private var sendButton: some View { action("Отправить", "paperplane.fill", send).disabled(waiting).opacity(waiting ? 0.5 : 1) }

    private func action(_ title: LocalizedStringKey, _ icon: String, quiet: Bool = false, _ run: @escaping () -> Void) -> some View { plate(Text(title), icon, quiet: quiet, run) }

    private func plate(_ title: Text, _ icon: String?, quiet: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 16, weight: .semibold)) }
                title.maketFont(17, .semibold, relativeTo: .headline).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(quiet ? Theme.ink : Theme.onAccent)
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .background(quiet ? Theme.panelRaised : Theme.fill, in: MaketPlate())
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func activate() {
        AssistantOverlay.shared.beginTyping()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            focused = true
        }
    }

    private func send() {
        guard !draft.blank, !waiting else { return }
        Haptics.tap()
        let said = draft.text
        draft.text = ""
        model.send(typed: said)
    }
}

// MARK: - План: шаги и цена до «Сделать»

private struct NikaPlanCard: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        let steps = model.plan, total = AssistantStepPlan.total(steps)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                row(index + 1, step)
                if index < steps.count - 1 { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
            if total > 0 {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                Text(verbatim: price(total))
                    .maketFont(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func row(_ number: Int, _ step: AssistantPlanStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)")
                .maketFont(15, .semibold, relativeTo: .subheadline, digits: true)
                .foregroundStyle(Theme.muted)
            Text(verbatim: step.title)
                .maketFont(16, .semibold, relativeTo: .body)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: cost(step))
                .maketFont(15, .semibold, relativeTo: .subheadline)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private func cost(_ step: AssistantPlanStep) -> String {
        if step.priceLater { return "цена — перед съёмкой".tr }
        switch step.credits {
        case nil: return "бесплатно".tr
        case 0: return "из пакета".tr
        case let n?: return CreditsText.count(n)
        }
    }

    /// «Всего 4 кредита. У вас 38 кредитов — останется 34. Не получится — кредиты вернутся сами».
    private func price(_ total: Int) -> String {
        var parts = [String(format: "Всего %@".tr, CreditsText.count(total))]
        if let left = AssistantStepPlan.left(balance: billing.me?.credits, steps: model.plan), let balance = billing.me?.credits {
            parts.append(String(format: "У вас %@ — останется %@".tr, CreditsText.count(balance), "\(max(0, left))"))
        }
        parts.append("Не получится — кредиты вернутся сами".tr)
        return parts.joined(separator: ". ")
    }
}
