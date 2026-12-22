//
//  NikaSheet.swift
//  Лист Ники — как в макете «Ника и поиск» (демо, M27): висит над экраном с полями 8, все углы 34, под ним затемнение.
//
//  Касание шара — «Чем помочь?»: подсказки, поле «Напишите или скажите…» и фиолетовый микрофон. Микрофон — голосовой
//  режим как звонок: большой шар (NikaVoiceOrb), «Слушаю / Думаю / Говорю» и две кнопки — «Чат» и «Завершить»; текста
//  нет, реплики тихо копятся в беседе. «Чат» — та же беседа перепиской: пузырь человека, подпись
//  «Ника · по данным объекта» и текст. Просьба с ИИ — план с шагами и ценой до «Выполнить». Цвета макета, которых нет
//  в Theme, — здесь (`NikaInk`), сам Theme не меняется.
//

import CoreText
import SwiftUI
import UIKit

// MARK: - Цвета и шрифты макета

enum NikaInk {
    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// `--panel-2`: поля, подсказки, круглые кнопки.
    static let panel2 = Theme.panelRaised
    /// `--panel-3`: пузырь человека.
    static let panel3 = Theme.adaptive(rgb(0xEAE5DD), rgb(0x2D3136))
    /// `--text-3`: заглушки и подсказки.
    static let text3 = Theme.adaptive(rgb(0x666B72), rgb(0x92969C))
    /// `--accent-ink`: ссылки и зелёный текст (вечером светлая мята).
    static let accentInk = Theme.adaptive(rgb(0x0A6B53), rgb(0x55E2A6))
    /// Затемнение под листом.
    static let scrim = Color(uiColor: rgb(0x0A0C0E, 0.34))
    /// Красная кнопка «закончить» голосового режима.
    static let stop = Color(uiColor: rgb(0xE5484D))
    /// Главная кнопка: зелёный сверху вниз.
    static let button = LinearGradient(colors: [Theme.adaptive(rgb(0x0F8467), rgb(0x0F8467)),
                                                Theme.adaptive(rgb(0x0A7458), rgb(0x0A6B53))],
                                       startPoint: .top, endPoint: .bottom)
    static let buttonShadow = Color(uiColor: rgb(0x0E8F6E, 0.26))
    static let micShadow = Color(uiColor: rgb(0x5B3FD9, 0.30))
    static let stopShadow = Color(uiColor: rgb(0xE5484D, 0.35))
    static let sheetRadius: CGFloat = 34

    /// Вес 550 / 650 / 750 макета — промежуточные веса SF.
    static func font(_ size: CGFloat, _ weight: CGFloat) -> Font {
        let font = UIFont.systemFont(ofSize: size, weight: UIFont.Weight(rawValue: weight))
        return Font(unsafeBitCast(font, to: CTFont.self))
    }
    static let w550: CGFloat = 0.265
    static let w650: CGFloat = 0.35
    static let w750: CGFloat = 0.48
}

// MARK: - Движение: шар Ники перелетает

/// Общее пространство перелётов шара: с экрана — в шапку листа, из голосового режима — в подпись ответа. Задаёт
/// корень окна помощника; `id` меняется при каждом закрытии листа, чтобы шар на экране не летел обратно, а всплывал.
struct NikaOrbFlight: Equatable {
    let space: Namespace.ID
    let id: UUID
}

private struct NikaOrbFlightKey: EnvironmentKey {
    static let defaultValue: NikaOrbFlight? = nil
}

extension EnvironmentValues {
    var nikaOrbFlight: NikaOrbFlight? {
        get { self[NikaOrbFlightKey.self] }
        set { self[NikaOrbFlightKey.self] = newValue }
    }
}

private struct NikaFlightModifier: ViewModifier {
    let key: String
    @Environment(\.nikaOrbFlight) private var flight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if let flight, !reduceMotion {
            content.matchedGeometryEffect(id: key + "." + flight.id.uuidString, in: flight.space)
        } else {
            content
        }
    }
}

extension View {
    /// Шар, который перелетает: одинаковый `key` у шара, который уходит, и у шара, который появляется
    /// («orb» — плавающий шар и шапка листа, «answer» — большой шар голоса и подпись ответа). При «Уменьшении движения» — нет.
    func nikaFlight(_ key: String) -> some View { modifier(NikaFlightModifier(key: key)) }
}

/// Три кольца расходятся от большого шара, пока Ника слушает (в фоне и под системным окном — стоят).
private struct NikaListenRings: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NikaMotion.shared

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(minimumInterval: motion.frameInterval, paused: !motion.onScreen)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<3, id: \.self) { index in
                        ring(progress: ((time / 2.4) + Double(index) / 3).truncatingRemainder(dividingBy: 1))
                    }
                }
            }
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func ring(progress: Double) -> some View {
        Circle()
            .stroke(Theme.assistant.opacity(0.45 * (1 - progress)), lineWidth: 2)
            .frame(width: size, height: size)
            .scaleEffect(0.62 + 0.6 * progress)
    }
}

// MARK: - Лист

struct NikaSheet: View {
    /// Высота листа «во весь экран» (голос, ответ, план); «Чем помочь?» — по содержимому, не выше её.
    var maxHeight: CGFloat
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var screens = AssistantScreens.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Mode { case home, voice, chat, plan }

    private var mode: Mode {
        // Звонок держится, пока его не закончили кнопками: и в коротких паузах между кругами (phase == .idle), и пока
        // Ника спрашивает «делаем?» — вопрос с ценой звучит голосом, ответ тоже голосом («Скажите «да» или «нет»»).
        // Карточка плана — только в чате: в звонке она закрывала бы то, что Ника только что открыла.
        if model.voiceScreen, !model.typing, model.problem == nil { return .voice }
        if model.showsPlan { return .plan }
        if !model.sheetTurns.isEmpty || model.phase != .idle || model.problem != nil || !model.transcript.isEmpty
            || model.working || model.confirmQuestion != nil || model.needsTopUp || model.needsSettings || model.noConsent {
            return .chat
        }
        return .home
    }

    var body: some View {
        let mode = mode
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.stroke)
                .frame(width: 38, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            // Звонок — компактная панель внизу: шар, состояние и две кнопки, без шапки.
            if mode != .voice { NikaSheetHeader() }
            switch mode {
            case .home: NikaHomeContent().transition(.opacity)
            case .voice: NikaVoiceContent().transition(.opacity)
            case .chat: NikaChatContent().transition(.opacity)
            case .plan: NikaPlanContent().transition(.opacity)
            }
            // Низ листа общий для «Чем помочь?» и переписки: поле одно и то же — после отправки клавиатура остаётся.
            if mode == .home || mode == .chat {
                if mode == .chat { NikaActions() }
                if mode == .chat, model.phase == .listening, !model.voiceScreen {
                    NikaListeningBar().padding(.top, 10)
                } else {
                    NikaInputRow(placeholder: mode == .home ? "Напишите или скажите…" : "Спросите ещё…")
                        .padding(.top, mode == .home ? 14 : 10)
                }
                NikaFooter().padding(.top, 10)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 18)
        .frame(maxWidth: 600)
        // «Чем помочь?» и звонок — по содержимому (звонок — панель внизу, экран над ней виден), остальное — во весь рост.
        .frame(height: mode == .home || mode == .voice ? nil : maxHeight)
        // Подложка — по самому листу, до рамки maxHeight: рамка с maxHeight растягивается на всю высоту, и «Чем помочь?»
        // стоял внизу пустого белого листа во весь экран (ручка посередине).
        .background {
            RoundedRectangle(cornerRadius: NikaInk.sheetRadius, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: Color.black.opacity(0.2), radius: 20, x: 0, y: -10)
        }
        // Касания окно помощника берёт только в видимом листе; над ним — экран приложения.
        .assistantHitArea()
        .frame(maxHeight: maxHeight, alignment: .bottom)
        .animation(MaketMotion.resolved(.spring(response: 0.56, dampingFraction: 0.86), reduceMotion: reduceMotion), value: mode)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Шапка: шар 36, имя, «Смотрю на: …», «Что помнит», закрыть

private struct NikaSheetHeader: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var screens = AssistantScreens.shared
    @ObservedObject private var consent = AIConsent.shared

    var body: some View {
        HStack(spacing: 10) {
            NikaOrb(size: 36, isOff: consent.record?.granted == false)
                .nikaFlight("orb")
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: memory.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                focusLine
            }
            Spacer(minLength: 8)
            // Подписанная кнопка: «Память» — что Ника помнит и что видит.
            Button { model.openMemory() } label: {
                Label("Память", systemImage: "brain")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(NikaInk.panel2, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                    .contentShape(Capsule())
                    .tapArea(2)
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityHint(Text("Что помнит и что видит"))
            NikaRoundButton(icon: "xmark", label: "Закрыть") { model.endConversation() }
        }
        .padding(.top, 4)
    }

    /// «Смотрю на: Кухня ×» — на что опирается Ника; крестик — вопрос ко всему приложению.
    @ViewBuilder private var focusLine: some View {
        if let focus = model.focusTitle {
            HStack(spacing: 4) {
                Text("Смотрю на:").foregroundStyle(Theme.muted)
                Text(verbatim: focus).foregroundStyle(Theme.ink).lineLimit(1)
                Button { model.clearFocus() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Не смотреть на экран"))
            }
            .font(NikaInk.font(12.5, NikaInk.w550))
            .lineLimit(1)
            .accessibilityElement(children: .contain)
        } else if model.focusCleared {
            Text("Без привязки к экрану")
                .font(NikaInk.font(12.5, NikaInk.w550))
                .foregroundStyle(Theme.muted)
        }
    }
}

/// Круглая кнопка 40 шапки: `--panel-2`, линия, значок 20.
private struct NikaRoundButton: View {
    let icon: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .background(NikaInk.panel2, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label))
    }
}

// MARK: - «Чем помочь?»

private struct NikaHomeContent: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var billing = BillingCenter.shared

    private struct Suggestion: Identifiable {
        let id: Int
        let icon: String
        let text: String
        var note: String? = nil
        var ai = false
    }

    private var suggestions: [Suggestion] {
        let price = billing.me?.prices["imageEdit"] ?? 4
        let lighter = model.focusTitle.map { String(format: "%@ — посветлее".tr, $0) } ?? "Отделка посветлее".tr
        return [
            Suggestion(id: 0, icon: "calendar", text: "Что сегодня на объекте?".tr),
            Suggestion(id: 1, icon: "truck.box", text: "Когда ближайшая доставка?".tr),
            Suggestion(id: 2, icon: "banknote", text: "Сколько осталось заплатить?".tr),
            Suggestion(id: 3, icon: "sparkles", text: lighter, note: String(format: "с ИИ · %lld кр.".tr, price), ai: true)
        ]
    }

    var body: some View {
        // С клавиатурой на маленьком экране подсказки не помещаются — тогда они прокручиваются.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Чем помочь?")
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.33)
                .foregroundStyle(Theme.ink)
                .padding(.top, 18)
                .padding(.bottom, 4)
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)
            // Что вообще можно спросить — одной строкой, а ниже примеры: нажмите — и вопрос уйдёт Нике.
            Text("Спросите про объект, деньги и сроки или попросите что‑то поменять. Например:")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
                .padding(.horizontal, 2)
            VStack(spacing: 7) {
                ForEach(suggestions) { item in row(item).maketAppear(item.id + 1) }
            }
            // Кто отвечает: женский или мужской голос — здесь же, а не в глубине настроек.
            Text("Голос помощника")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.top, 14)
                .padding(.bottom, 7)
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)
            AssistantVoicePicker()
        }
    }

    private func row(_ item: Suggestion) -> some View {
        Button {
            Haptics.tap()
            model.send(typed: item.text)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(item.ai ? Theme.assistant : NikaInk.accentInk)
                    .frame(width: 30, height: 30)
                    .background(item.ai ? Theme.assistantTint : Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(verbatim: item.text)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let note = item.note {
                    Text(verbatim: note)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .background(NikaInk.panel2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Поле, микрофон, подвал

/// Поле 50 и фиолетовый микрофон 50; есть текст — кнопка становится зелёной «отправить».
private struct NikaInputRow: View {
    var placeholder: LocalizedStringKey
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var text = ""
    @FocusState private var focused: Bool

    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .font(.system(size: 15.5))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(NikaInk.panel2, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                // Окно Ники должно стать ключевым до клавиатуры: первое касание включает ввод, дальше — обычное поле.
                .overlay {
                    if !focused {
                        Color.clear
                            .contentShape(Capsule())
                            .onTapGesture { activate() }
                            .accessibilityHidden(true)
                    }
                }
            if blank {
                Button {
                    focused = false
                    model.listen()
                } label: {
                    // «значок + слово»: голосом — кнопка «Говорить».
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 17, weight: .semibold))
                        Text("Говорить")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(Theme.assistant, in: Capsule())
                    .shadow(color: NikaInk.micShadow, radius: 8, x: 0, y: 6)
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityHint(Text("Сказать голосом"))
            } else {
                Button(action: send) {
                    HStack(spacing: 6) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Отправить")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(Theme.accent, in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
            }
        }
        .onChange(of: focused) { _, now in if !now { AssistantOverlay.shared.endTyping() } }
        .onDisappear { AssistantOverlay.shared.endTyping() }
    }

    private func activate() {
        AssistantOverlay.shared.beginTyping()
        if !model.typing { model.startTyping() }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            focused = true
        }
    }

    private func send() {
        guard !blank else { return }
        Haptics.tap()
        let said = text
        text = ""
        if !model.typing { model.startTyping() }
        model.send(typed: said)
    }
}

/// «Бесплатно сегодня: 14 из 20» · «Разговоры» · «Позвать человека».
private struct NikaFooter: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var billing = BillingCenter.shared

    private var free: String {
        let perDay = billing.me?.helperFreePerDay ?? 20
        if let used = billing.me?.freeUsed?["helper"] {
            return String(format: "Бесплатно сегодня: %lld из %lld".tr, max(0, perDay - used), perDay)
        }
        return String(format: "Бесплатно: %lld вопросов в день".tr, perDay)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: free)
                .font(NikaInk.font(12, NikaInk.w550))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            HStack(spacing: 14) {
                Button("Разговоры") { model.openConversations() }
                Button("Позвать человека") { model.openSupport() }
            }
            .font(NikaInk.font(13, NikaInk.w650))
            .foregroundStyle(NikaInk.accentInk)
            .buttonStyle(.plain)
            .lineLimit(1)
            .frame(minHeight: 44)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Голосовой режим: звонок с Никой

/// Как звонок: шар, одно слово состояния и две кнопки — компактной панелью внизу, как у первой Ники: экран над ней виден,
/// и всё, что Ника открывает, видно сразу. Ни распознанной речи, ни текста ответа — только голос. Громкость микрофона
/// (20 раз в секунду) читает только шар (`NikaCallOrb`): панель с кнопками не перерисовывается.
private struct NikaVoiceContent: View {
    @ObservedObject private var model = VoiceAssistantModel.shared

    private var status: String {
        switch model.phase {
        case .listening: return (model.confirmQuestion == nil ? "Слушаю" : "Скажите «да» или «нет»").tr
        case .thinking: return "Думаю".tr
        case .speaking: return "Говорю".tr
        case .idle: return "Слушаю".tr
        }
    }

    /// Шар в полную силу, пока Ника слушает речь или говорит; в долгой тишине и пока думает — реже, на паузе — стоит.
    private var pace: NikaMotion.Pace {
        switch model.phase {
        case .listening: return model.resting ? .calm : .full
        case .speaking: return .full
        case .thinking: return .calm
        case .idle: return .still
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { model.orbTapped() } label: {
                NikaCallOrb(size: 112, listening: model.phase == .listening && !model.resting, speaking: model.phase == .speaking,
                            pace: pace)
            }
            .buttonStyle(.plain)
            .nikaFlight("answer")
            .transition(.scale(scale: 0.2).combined(with: .opacity))
            .frame(maxWidth: .infinity)
            .padding(.top, 22)
            .accessibilityLabel(Text(verbatim: status))
            .accessibilityHint(Text("Коснитесь, чтобы перебить"))
            Text(verbatim: status)
                .font(NikaInk.font(17, NikaInk.w650))
                .foregroundStyle(Theme.muted)
                .padding(.top, 30)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: status)
                .accessibilityHidden(true)
            if let note = model.callNote {
                Text(verbatim: note)
                    .font(.system(size: 13))
                    .foregroundStyle(NikaInk.text3)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .padding(.horizontal, 26)
            } else {
                // Что делать во время звонка — простыми словами.
                Text("Говорите как обычно. Коснитесь шара, чтобы перебить; «Чат» — продолжить текстом.")
                    .font(.system(size: 13))
                    .foregroundStyle(NikaInk.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.horizontal, 26)
            }
            HStack(spacing: 40) {
                callButton("bubble.left.and.text.bubble.right", label: "Чат", color: NikaInk.panel2, ink: Theme.ink, shadow: .clear) {
                    model.switchToChat()
                }
                callButton("phone.down.fill", label: "Завершить", color: NikaInk.stop, ink: .white, shadow: NikaInk.stopShadow) {
                    model.endConversation()
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 2)
        }
    }

    private func callButton(_ icon: String, label: LocalizedStringKey, color: Color, ink: Color, shadow: Color,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 68, height: 68)
                    .background(color, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: color == NikaInk.stop ? 0 : 1))
                    .shadow(color: shadow, radius: 10, x: 0, y: 8)
                Text(label)
                    .font(NikaInk.font(13, NikaInk.w650))
                    .foregroundStyle(Theme.ink)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityElement(children: .combine)
    }
}

/// Шар звонка: один он читает громкость микрофона (AssistantBus) — человек говорит громче, шар «дышит» чаще. Кольца —
/// пока Ника слушает речь (в долгой тишине их нет: шар отдыхает).
private struct NikaCallOrb: View {
    var size: CGFloat
    var listening: Bool
    var speaking: Bool
    var pace: NikaMotion.Pace
    @ObservedObject private var bus = AssistantBus.shared

    var body: some View {
        NikaVoiceOrb(size: size, isSpeaking: speaking || listening && bus.assistantLevel > 0.15, pace: pace)
            .background { if listening { NikaListenRings(size: size) } }
    }
}

// MARK: - Переписка: ответ, действия, «Запомнить это?»

private struct NikaChatContent: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var voice = HumanVoice.shared

    var body: some View {
        let turns = model.sheetTurns
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(turns.enumerated()), id: \.offset) { index, turn in
                        if turn.role == "user" {
                            NikaUserBubble(text: turn.text)
                        } else {
                            // Большой шар голосового режима улетает в подпись последнего ответа.
                            NikaAnswer(text: turn.text, flies: index == turns.count - 1)
                        }
                    }
                    if let pending = pendingSaid(turns) {
                        NikaUserBubble(text: pending, live: model.phase == .listening)
                    }
                    if model.phase == .thinking { NikaThinkingDots() }
                    if turns.isEmpty, model.phase == .speaking || model.noConsent && model.phase == .idle, !voice.caption.isEmpty {
                        // Без согласия реплики не копятся — ответ берём из озвучки.
                        NikaAnswer(text: voice.caption)
                    }
                    if let problem = model.problem { NikaAnswer(text: problem) }
                    if let note = stateNote {
                        Label { Text(verbatim: note) } icon: { Image(systemName: "info.circle").accessibilityHidden(true) }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    if let reason = voice.silentReason, model.phase != .thinking {
                        Label { Text(verbatim: reason) } icon: { Image(systemName: "text.bubble").accessibilityHidden(true) }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                    if !model.memoryOffer.isEmpty, model.confirmQuestion == nil {
                        NikaMemoryOffer()
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
        }
    }

    /// Почему Ника сейчас понимает только простые команды — одной строкой под ответом.
    private var stateNote: String? {
        guard model.phase == .idle, model.confirmQuestion == nil, !model.working else { return nil }
        if model.offline { return "Без связи — понимаю простые команды".tr }
        if model.noConsent { return "Без согласия — понимаю простые команды".tr }
        if model.needsTopUp { return (model.paidShortfall ? "Не хватает кредитов на это" : "Нужны кредиты — простые команды работают").tr }
        return nil
    }

    /// Что человек говорит или сказал, пока ответа ещё нет (в нить реплика попадает вместе с ответом).
    private func pendingSaid(_ turns: [AssistantTurn]) -> String? {
        let said = model.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, model.phase == .listening || model.phase == .thinking else { return nil }
        if turns.last(where: { $0.role == "user" })?.text == said, turns.last?.role == "user" { return nil }
        return said
    }
}

/// Пузырь человека: справа, `--panel-3`, скругления 20 / 20 / 6 / 20.
private struct NikaUserBubble: View {
    let text: String
    var live = false

    var body: some View {
        Text(verbatim: text)
            .font(NikaInk.font(15, NikaInk.w550))
            .lineSpacing(2)
            .foregroundStyle(live ? Theme.muted : Theme.ink)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(NikaInk.panel3, in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20,
                                                                    bottomTrailingRadius: 6, topTrailingRadius: 20,
                                                                    style: .continuous))
            .padding(.leading, 56)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .textSelection(.enabled)
    }
}

/// Ответ Ники: «шар 18 · Ника · по данным объекта», под ним текст 15 / 21,5; **жирное** из ответа — жирным.
private struct NikaAnswer: View {
    let text: String
    var flies = false
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var memory = AssistantMemory.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if flies {
                    NikaOrb(size: 18).nikaFlight("answer")
                } else {
                    NikaOrb(size: 18, animates: false)
                }
                Text(verbatim: model.focusTitle == nil ? memory.name : String(format: "%@ · по данным объекта".tr, memory.name))
                    .font(NikaInk.font(12, NikaInk.w650))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
            Text(Self.styled(text))
                .font(.system(size: 15))
                .lineSpacing(3.5)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Три точки «думает»: 7 pt цвета ИИ, мигают по очереди.
private struct NikaThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time - Double(index) * 0.2).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .fill(Theme.assistant)
                        .frame(width: 7, height: 7)
                        .opacity(reduceMotion ? 0.6 : 0.25 + 0.75 * (0.5 - 0.5 * cos(phase * 2 * .pi)))
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityLabel(Text("Думаю…"))
    }
}

/// Слушает дальше после ответа: вместо поля — «Слушаю…» и живая фраза; красная кнопка выключает микрофон.
private struct NikaListeningBar: View {
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                NikaOrb(size: 22)
                Text(verbatim: model.transcript.isEmpty ? "Слушаю…".tr : model.transcript)
                    .font(.system(size: 15.5))
                    .foregroundStyle(model.transcript.isEmpty ? NikaInk.text3 : Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(NikaInk.panel2, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
            Button { model.startTyping() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Стоп")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(NikaInk.stop, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityHint(Text("Выключить микрофон"))
        }
    }
}

// MARK: - Кнопки решений внизу листа

/// Главная кнопка 52: зелёный градиент сверху вниз, 16/600.
struct NikaPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small).tint(Theme.onAccent)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                }
                Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(NikaInk.button, in: Capsule())
            .shadow(color: NikaInk.buttonShadow, radius: 10, x: 0, y: 8)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(busy)
    }
}

/// Вторая кнопка 52: `--panel-2`, линия, 15/600, по содержимому.
struct NikaSecondaryButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 16, weight: .semibold)) }
                Text(verbatim: title).lineLimit(1)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(NikaInk.panel2, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// «Да, сделать» / «Не надо»; «Делаю…»; «Пополнить баланс», «Открыть настройки», «Дать согласие», «Показать в 3D»;
/// «Вернуть».
private struct NikaActions: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var bus = AssistantBus.shared

    var body: some View {
        let asking = model.confirmQuestion != nil
        let showsUndo = model.canUndo && !asking && !model.working
        let shows3D = model.usedStudio && bus.studioMode != .inside && !asking && !model.working
        let showsConsent = model.noConsent && (model.phase == .idle || model.phase == .listening) && !asking && !model.working
        let topUp = model.needsTopUp && !model.working
        if model.working || asking || showsUndo || shows3D || model.needsSettings || topUp || showsConsent {
            HStack(spacing: 8) {
                if model.working {
                    NikaPrimaryButton(title: "Делаю…".tr, busy: true) {}
                } else if asking {
                    NikaPrimaryButton(title: "Да, сделать".tr) { model.confirmTapped() }
                    NikaSecondaryButton(title: "Не надо".tr) { model.declineTapped() }
                } else {
                    if model.needsSettings {
                        NikaPrimaryButton(title: "Открыть настройки".tr, icon: "gearshape") { model.openSettings() }
                    } else if topUp {
                        NikaPrimaryButton(title: "Пополнить баланс".tr, icon: "plus.circle.fill") { model.openBilling() }
                    } else if showsConsent {
                        NikaPrimaryButton(title: "Дать согласие".tr, icon: "hand.raised.fill") { model.giveConsent() }
                    } else if shows3D {
                        NikaPrimaryButton(title: "Показать в 3D".tr, icon: "cube") { model.showIn3D() }
                    }
                    if showsUndo {
                        NikaSecondaryButton(title: "Вернуть".tr, icon: "arrow.uturn.backward") { model.undoLast() }
                    }
                }
            }
            .padding(.top, 10)
            .transition(.opacity)
        }
    }
}

/// «Запомнить это?»: значок памяти, что запомнить, «Не надо» и «Да» — рамка пунктиром.
private struct NikaMemoryOffer: View {
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "brain")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.assistant)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Запомнить это?")
                    .font(NikaInk.font(13.5, NikaInk.w650))
                    .foregroundStyle(Theme.ink)
                Text(verbatim: model.memoryOffer.joined(separator: "; "))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Не надо") { model.declineMemory() }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            Button("Да") { model.acceptMemory() }
                .font(NikaInk.font(13.5, NikaInk.w650))
                .foregroundStyle(NikaInk.accentInk)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Theme.accentTint, in: Capsule())
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

// MARK: - План: шаги и цена до «Выполнить»

private struct NikaPlanContent: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var memory = AssistantMemory.shared

    var body: some View {
        let steps = model.plan
        let total = AssistantStepPlan.total(steps)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let said = request { NikaUserBubble(text: said).padding(.bottom, 10) }
                    HStack(spacing: 6) {
                        NikaOrb(size: 18)
                        Text(verbatim: model.focusTitle == nil ? memory.name : String(format: "%@ · по данным объекта".tr, memory.name))
                            .font(NikaInk.font(12, NikaInk.w650))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.bottom, 5)
                    .accessibilityHidden(true)
                    Text((HumanVoice.voiceSetting == "male" ? "Понял так:" : "Поняла так:").tr)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.ink)
                    VStack(spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            row(index + 1, step)
                            if index < steps.count - 1 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 12)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    .padding(.top, 8)
                    if total > 0 { price(total).padding(.top, 10) }
                }
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            HStack(spacing: 8) {
                let run = total > 0 ? String(format: "Выполнить · %@".tr, String(format: "%lld кр.".tr, total)) : "Выполнить".tr
                NikaPrimaryButton(title: run, busy: model.working) { model.confirmTapped() }
                NikaSecondaryButton(title: "Отменить".tr) { model.declineTapped() }
            }
            .padding(.top, 10)
        }
        .accessibilityElement(children: .contain)
    }

    /// Просьба, к которой план: последняя реплика человека.
    private var request: String? {
        let said = model.sheetTurns.last(where: { $0.role == "user" })?.text ?? model.transcript
        let clean = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    private func row(_ number: Int, _ step: AssistantPlanStep) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(number)")
                .font(NikaInk.font(12, NikaInk.w750)).monospacedDigit()
                .foregroundStyle(Theme.muted)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: step.title)
                    .font(NikaInk.font(14.5, NikaInk.w650))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                if step.byAI {
                    Text("Сделает ИИ")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.assistant)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Theme.assistantTint, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: cost(step))
                .font(NikaInk.font(13.5, NikaInk.w650)).monospacedDigit()
                .foregroundStyle(step.credits.map { $0 > 0 } == true ? Theme.assistant : Theme.muted)
                .lineLimit(1)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func cost(_ step: AssistantPlanStep) -> String {
        if step.priceLater { return "цена — перед съёмкой".tr }
        switch step.credits {
        case nil: return "бесплатно".tr
        case 0: return "из пакета".tr
        case let n?: return String(format: "%lld кр.".tr, n)
        }
    }

    /// «4 кр.» · «У вас 38 кр. — останется 34» · «Не получится — кредиты вернутся сами».
    private func price(_ total: Int) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: String(format: "%lld кр.".tr, total))
                .font(.system(size: 21, weight: .heavy)).monospacedDigit()
                .foregroundStyle(Theme.assistant)
                .lineLimit(1)
                .fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                if let left = AssistantStepPlan.left(balance: billing.me?.credits, steps: model.plan), let balance = billing.me?.credits {
                    Text(balanceLine(balance: balance, left: left))
                }
                Text("Не получится — кредиты вернутся сами")
            }
            .font(NikaInk.font(12.5, NikaInk.w550))
            .lineSpacing(2)
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// «У вас **38 кр.** — останется 34»: сколько есть — тёмным.
    private func balanceLine(balance: Int, left: Int) -> AttributedString {
        let have = String(format: "%lld кр.".tr, balance)
        var line = AttributedString(String(format: "У вас %@ — останется %@".tr, have, "\(max(0, left))"))
        if let range = line.range(of: have) {
            line[range].foregroundColor = Theme.ink
            line[range].font = NikaInk.font(12.5, NikaInk.w650)
        }
        return line
    }
}
