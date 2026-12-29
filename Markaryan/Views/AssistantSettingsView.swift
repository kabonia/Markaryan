import SwiftUI

// MARK: - «Голос Ники»: один экран всего, что настраивается у помощника (Профиль → Настройки)
// Голос и имя (две карточки: «Послушать» и «Выбрать» — разные кнопки; темп, «Отвечать голосом», имя, обращение) · что помнит
// (× — забыть, «Стереть всё») · что видит в объекте · согласие на ИИ. Разговоры и примеры фраз — под «Ещё».
// Голос меняется только здесь, кнопкой «Выбрать», и ответом «да» на вопрос Ники (`HumanVoice.choose`).
// Открывается переходом в стеке или корнем NavigationStack в листе. Лист из UIKit (`UIHostingController`) передаёт `close` —
// тогда «Назад» зовёт его.

struct NikaSettingsView: View {
    private let close: (() -> Void)?

    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var journal = AIActionLog.shared
    @ObservedObject private var voice = HumanVoice.shared
    @ObservedObject private var consent = AIConsent.shared
    @AppStorage(HumanVoice.voiceKey) private var gender = "female"
    @AppStorage(HumanVoice.speedKey) private var speed = 1.0
    @AppStorage(HumanVoice.speakKey) private var speaks = true
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false
    @State private var showsSkills = false
    @State private var showsDetails = false
    @StateObject private var trial = NikaVoiceTrial()

    init(close: (() -> Void)? = nil) {
        self.close = close
    }

    var body: some View {
        page
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .helperScreen("Голос Ники", details: "Здесь выбирают голос, темп речи, имя помощника и что он помнит и видит.")
            .navigationDestination(isPresented: $showsSkills) { VoiceSkillsView() }
            .confirmationDialog(String(format: "Стереть всё, что помнит %@?".tr, memory.name), isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Стереть всё", role: .destructive) {
                    memory.clear()
                    Haptics.success()
                }
            } message: {
                Text("Сотрутся и разговоры, и журнал «Что сделала Ника». Имя, голос и обращение останутся.")
            }
            .onDisappear { trial.stop() }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Голос и имя")
                AssistantVoicePicker(trial: trial)
                speechCard
                nameCard
                SectionHeader("Что помнит", note: memory.items.isEmpty ? nil : String(memory.items.count))
                learnCard
                facts
                SectionHeader("Что видит", note: "только этот объект".tr)
                accessCard
                SectionHeader("Согласие на ИИ")
                consentCard
                details
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
        .maketHeader {
            MaketTopBar(title: title, subtitle: "", back: { leave() }) { moreMenu }
        }
    }

    // MARK: Шапка

    /// «Голос Ники», «Голос Макса»; своё имя не склоняем.
    private var title: String {
        let own = memory.customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard own.isEmpty else { return String(format: "Голос: %@".tr, String(own.prefix(24))) }
        return (gender == "male" ? "Голос Макса" : "Голос Ники").tr
    }

    @ViewBuilder private var moreMenu: some View {
        Button { VoiceAssistantModel.shared.openConversations() } label: {
            Label("Разговоры", systemImage: "bubble.left.and.bubble.right")
        }
        Button { showsSkills = true } label: {
            Label("Что можно сказать", systemImage: "text.bubble")
        }
    }

    private func leave() {
        if let close { close() } else { dismiss() }
    }

    // MARK: Голос и имя

    /// Темп и «Отвечать голосом»; голос сейчас недоступен — почему.
    private var speechCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let notice = voice.notice {
                NikaSettingsNote(symbol: "text.bubble", text: notice)
                    .padding(.vertical, 12)
                NikaSettingsLine()
            }
            NikaSettingsToggle(title: "Отвечать голосом", detail: speaks ? "" : "ответы приходят текстом", isOn: $speaks)
            NikaSettingsLine()
            speedRow
        }
        .padding(.horizontal, 16)
        .softCard()
    }

    private var speedRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Темп речи").font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                Text(speedTitle).captionStyle().monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: $speed, in: 0.9...1.2, step: 0.05) {
                Text("Темп речи")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill").foregroundStyle(Theme.muted).accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "hare.fill").foregroundStyle(Theme.muted).accessibilityHidden(true)
            } onEditingChanged: { editing in
                // Новый темп — сразу слышно.
                if !editing { trial.listen(HumanVoice.voiceSetting) }
            }
            .tint(Theme.fill)
            .accessibilityValue(Text(speedTitle))
        }
        .padding(.vertical, 14)
    }

    private var speedTitle: String {
        if abs(speed - 1) < 0.01 { return "Обычный".tr }
        return String(format: "%@×", CalculationEngine.format((speed * 100).rounded() / 100))
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Имя").font(.cardTitle).foregroundStyle(Theme.ink).accessibilityHidden(true)
                TextField(AssistantMemory.defaultName(voice: gender), text: $memory.customName)
                    .font(.cardTitle)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .accessibilityLabel(Text("Имя"))
            }
            .frame(minHeight: 56)
            NikaSettingsLine()
            VStack(alignment: .leading, spacing: 10) {
                Text("Как обращаться к вам").font(.cardTitle).foregroundStyle(Theme.ink)
                PillSegmented(selection: $memory.address, segments: addresses, style: .neutral)
                if memory.address == .auto {
                    Text("«Авто» — как вы сами говорите в разговоре.").captionStyle()
                }
            }
            .padding(.vertical, 14)
        }
        .padding(.horizontal, 16)
        .softCard()
    }

    private var addresses: [PillSegment<AssistantMemory.Address>] {
        AssistantMemory.Address.allCases.map { PillSegment($0.title, value: $0) }
    }

    // MARK: Что помнит

    private var learnCard: some View {
        NikaSettingsToggle(title: "Запоминать, что вам нравится", detail: "сначала спросит: «Запомнить это?»", isOn: $memory.learns)
            .padding(.horizontal, 16)
            .softCard()
    }

    /// Что помнит: строка на факт, × — забыть. Пусто — что сказать, чтобы запомнила.
    @ViewBuilder private var facts: some View {
        let items = memory.items
        if items.isEmpty {
            Text("Пока ничего. Скажите, например: «меня зовут Анна» или «люблю светлый дуб».")
                .captionStyle()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        } else {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    if item.id != items.first?.id { NikaSettingsLine() }
                    NikaFactRow(item: item) { forget(item) }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .softCard()
        }
        if !items.isEmpty || !journal.entries.isEmpty || !VoiceAssistantModel.shared.conversations.isEmpty {
            Button(role: .destructive) { confirmForget = true } label: {
                Text(verbatim: String(format: "Стереть всё, что помнит %@".tr, memory.name))
                    .font(.cardTitle)
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
        }
    }

    private func forget(_ item: AssistantMemory.Item) {
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.25)) { memory.remove(id: item.id) }
    }

    // MARK: Что видит

    private var accessCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            NikaSettingsToggle(title: "Смета, платежи, закупка", isOn: $memory.access.money)
            NikaSettingsLine()
            NikaSettingsToggle(title: "Фото и акты", isOn: $memory.access.photos)
            NikaSettingsLine()
            // `team`: роли команды и последняя запись дневника объекта. Переписку с мастерами Ника не видит.
            NikaSettingsToggle(title: "Команда и дневник", isOn: $memory.access.team)
            NikaSettingsLine()
            NikaSettingsNote(symbol: "lock", text: "Мастера этого не видят. Выключенное не уходит и ИИ‑сервисам. Задачи, этапы и планы видны всегда.".tr)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 16)
        .softCard()
    }

    // MARK: Согласие на ИИ

    private var consentCard: some View {
        NavigationLink { AIConsentSettingsView().environment(\.windowTop, false) } label: {
            HStack(spacing: 12) {
                Text("Передача данных ИИ‑сервисам")
                    .font(.cardTitle)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                StatusTag(consent.isGranted ? "Согласие дано" : "Нет согласия", kind: consent.isGranted ? .success : .neutral)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .softCard()
    }

    /// Длинное — по касанию: сколько стоит вопрос, что бывает без голоса и куда уходит речь.
    private var details: some View {
        DisclosureGroup(isExpanded: $showsDetails) {
            VStack(alignment: .leading, spacing: 12) {
                // Голос отдельно не считается и не продаётся: он входит в вопрос.
                Text(verbatim: NikaPayText.rule(BillingCenter.shared.me?.questions)).captionStyle()
                Text(verbatim: NikaPayText.voiceIncluded).captionStyle()
                Text("Голос всегда один и тот же. Нет связи или он не успел — ответ придёт текстом.").captionStyle()
                Text("Речь распознаёт служба Apple: с интернетом звук может уходить на серверы Apple, без интернета её распознаёт сам iPhone. Текст фразы, несколько последних реплик, описание открытого экрана и надписи на нём, загруженные вами файлы и фото, краткая сводка ваших объектов (названия, город, площадь, этаж, стадия, бюджет и траты, задачи, этапы, планы и комнаты, последние расчёты, подписи к фото, последняя запись дневника и роли в команде — без адреса объекта и контактов; лишнее выключается в «Что видит») и то, что помощник о вас помнит, наш сервер передаёт сторонним ИИ‑сервисам — OpenRouter (Anthropic, Google, OpenAI), GigaChat или YandexGPT — только чтобы ответить. Голос помощника — синтез речи: текст ответа озвучивают ElevenLabs, Microsoft или Яндекс SpeechKit. Память о вас хранится на этом iPhone; наш сервер её не сохраняет.")
                    .captionStyle()
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .padding(.bottom, 14)
        } label: {
            Text("Подробнее").font(.cardTitle).foregroundStyle(Theme.ink).frame(minHeight: 56, alignment: .leading)
        }
        .tint(Theme.muted)
        .padding(.horizontal, 16)
        .softCard()
    }

    /// «сегодня», «вчера» или «2 дек».
    fileprivate static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "сегодня".tr }
        if calendar.isDateInYesterday(date) { return "вчера".tr }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        return sameYear ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Прежние имена экрана: на него ведут разные входы, а экран один.
typealias AssistantSettingsView = NikaSettingsView

// MARK: - Два голоса

/// «Послушать» на этом экране: чей голос звучит. Один на карточки и темп: новое прослушивание обрывает прежнее.
@MainActor private final class NikaVoiceTrial: ObservableObject {
    @Published private(set) var playing: String?
    /// Голос не прозвучал — почему и что делать (иначе нажали, а в ответ тишина).
    @Published private(set) var failure: String?
    private var serial = 0

    func listen(_ value: String) {
        serial += 1
        let mine = serial, voice = HumanVoice.shared
        playing = value
        failure = nil
        Task {
            await voice.preview(voice: value)
            guard mine == serial else { return }
            playing = nil
            if voice.unspoken { failure = voice.notice ?? "Не получилось проиграть голос. Проверьте связь и нажмите ещё раз".tr }
        }
    }

    /// Ничего не слушают — Нику, если она как раз говорит, не прерывает.
    func stop() { if playing != nil { HumanVoice.shared.stop() } }
}

/// Ника и Макс — двумя карточками. «Послушать» ничего не меняет, «Выбрать» ничего не играет: голос не сменится случайно.
private struct AssistantVoicePicker: View {
    @ObservedObject var trial: NikaVoiceTrial
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var gender = "female"
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Крупный шрифт: рядом кнопки не помещаются — карточки друг под другом.
            let layout = typeSize > .xLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                card("female", kind: "женский голос")
                card("male", kind: "мужской голос")
            }
            if let failure = trial.failure { NikaSettingsNote(symbol: "speaker.slash", text: failure) }
        }
    }

    private func card(_ value: String, kind: String) -> some View {
        let chosen = (gender == "male" ? "male" : "female") == value
        return VStack(alignment: .leading, spacing: 12) {
            title(value, kind: kind, chosen: chosen)
            listenButton(value)
            chooseButton(value, chosen: chosen)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .overlay {
            if chosen { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.fill, lineWidth: 3) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: memory.name(voice: value)))
    }

    private func title(_ value: String, kind: String, chosen: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: memory.name(voice: value)).maketFont(21, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink)
                Text(verbatim: kind.tr).captionStyle()
            }
            .lineLimit(typeSize > .xLarge ? 3 : 1)
            .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            if chosen { MaketCheckMark(on: true) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func listenButton(_ value: String) -> some View {
        let sounding = trial.playing == value
        return Button {
            Haptics.tap()
            if sounding { trial.stop() } else { trial.listen(value) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: sounding ? "stop.fill" : "play.fill").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                Text(verbatim: (sounding ? "Остановить" : "Послушать").tr).maketFont(16, .semibold, relativeTo: .callout)
            }
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: 48)
            .quietPlate()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityHint(Text(verbatim: memory.name(voice: value)))
    }

    @ViewBuilder private func chooseButton(_ value: String, chosen: Bool) -> some View {
        if chosen {
            Text("Выбран")
                .maketFont(16, .semibold, relativeTo: .callout)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityHidden(true)
        } else {
            Button {
                Haptics.selection()
                HumanVoice.choose(value)
            } label: {
                Text("Выбрать")
                    .maketFont(16, .semibold, relativeTo: .callout)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .maketActionPlate(true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityHint(Text(verbatim: memory.name(voice: value)))
        }
    }
}

// MARK: - Детали экрана

private struct NikaSettingsLine: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).accessibilityHidden(true)
    }
}

/// Строка с переключателем: название 17, пояснение 15.
private struct NikaSettingsToggle: View {
    let title: String
    var detail = ""
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                if !detail.isEmpty { Text(verbatim: detail.tr).captionStyle() }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .onChange(of: isOn) { _, _ in Haptics.selection() }
    }
}

/// Пояснение со значком (уже переведённый текст).
private struct NikaSettingsNote: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            Text(verbatim: text).captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Факт, откуда он и × — забыть.
private struct NikaFactRow: View {
    let item: AssistantMemory.Item
    let forget: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.text).font(.cardTitle).foregroundStyle(Theme.ink)
                if let date = item.date {
                    // Факты приходят только из разговора: «Запомнить это?» → «Да» или «запомни…» (AssistantMemory.learn).
                    Text(verbatim: String(format: "из разговора · %@".tr, NikaSettingsView.day(date))).captionStyle()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: Text("Забыть")) { forget() }
            Button(action: forget) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 34, height: 34)
                    .quietPlate()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Забыть"))
            .accessibilityValue(Text(verbatim: item.text))
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Скорость ответа

/// «Скорость ответа» (отладка, видна и в TestFlight): сколько прошло от конца фразы до первого звука ответа — последний
/// замер, из чего он сложился и медиана последних 20. Отдельным видом: перерисовывается только он, когда приходит замер.
struct AssistantLatencySection: View {
    @ObservedObject private var assistant = VoiceAssistantModel.shared

    var body: some View {
        Section {
            if let last = assistant.latency {
                LabeledContent("Последний ответ", value: VoiceLatency.seconds(last.total))
                LabeledContent("Пауза · сервер · голос", value: [VoiceLatency.seconds(last.pause),
                                                                 last.server.map(VoiceLatency.seconds) ?? "без сервера".tr,
                                                                 VoiceLatency.seconds(last.voice)].joined(separator: " · "))
                if let usual = VoiceLatency.median(VoiceLatency.history) {
                    LabeledContent("Обычно", value: VoiceLatency.seconds(usual))
                }
            } else {
                Text("Замеров пока нет — поговорите с помощником голосом.")
                    .foregroundStyle(Theme.muted)
            }
        } header: {
            Text("Скорость ответа")
        } footer: {
            Text("От конца вашей фразы до первого звука ответа. Пауза — сколько помощник ждёт тишины, сервер — ответ нейросети, голос — первое предложение озвучки.")
        }
        .monospacedDigit()
        .onAppear { assistant.loadLatency() }
    }
}
