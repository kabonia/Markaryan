import SwiftUI

// MARK: - Настройки голосового помощника (Профиль → Помощник)
// Голос (женский/мужской, «Послушать»), темп речи, отвечать голосом, слушать дальше после ответа, имя помощника,
// обращение «ты»/«вы»/авто, «Запоминать, что вам нравится», что помощник помнит (× — забыть, «Стереть всё»), что он видит
// в объекте (смета и деньги, фото, команда и дневник) и коротко о приватности.
// Без своего NavigationStack: экран открывается внутри стека Профиля.
// Ниже — `NikaMemoryView`, экран макета «Ника · что помнит и что видит»; сюда он ведёт из меню «Ещё».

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

/// Выбор голоса помощника: «Женский» (Ника) или «Мужской» (Макс) — двумя карточками. Нажали — выбрали и сразу слышно, как он говорит;
/// нажали на выбранный — послушать ещё раз или остановить. Один и тот же в листе помощника и в настройках.
struct AssistantVoicePicker: View {
    @ObservedObject private var voice = HumanVoice.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var gender = "female"
    @State private var playing = false
    @State private var serial = 0
    /// Голос не прозвучал — почему и что делать (иначе нажали, а в ответ тишина).
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                card("female", title: "Женский")
                card("male", title: "Мужской")
            }
            if let failure {
                Label { Text(verbatim: failure) } icon: { Image(systemName: "speaker.slash").accessibilityHidden(true) }
                    .maketFont(13, .medium, relativeTo: .footnote)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { if playing { voice.stop() } }
    }

    private func card(_ value: String, title: LocalizedStringKey) -> some View {
        let chosen = (gender == "male" ? "male" : "female") == value
        let sounding = chosen && playing && voice.isSpeaking
        return Button {
            Haptics.selection()
            if sounding { voice.stop(); playing = false; return }
            VoiceAssistantModel.shared.chooseVoice(value)
            listen()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: sounding ? "stop.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(chosen ? Theme.onAccent : Theme.assistant)
                    .frame(width: 30, height: 30)
                    .background(chosen ? Theme.fill : Theme.assistantTint, in: MaketPlate())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).maketFont(14.5, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                    Text(verbatim: name(value)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.assistant)
                }
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(chosen ? Theme.assistantTint : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(chosen ? Theme.assistant : Theme.hairline, lineWidth: chosen ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityHint(Text("Послушать"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// Имя, которым представится этот голос: своё имя человека или «Ника» / «Макс».
    private func name(_ value: String) -> String {
        let own = memory.customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? AssistantMemory.defaultName(voice: value) : String(own.prefix(24))
    }

    private func listen() {
        serial += 1
        let mine = serial
        playing = true
        failure = nil
        Task {
            await HumanVoice.shared.preview()
            guard mine == serial else { return }
            playing = false
            if voice.unspoken { failure = voice.notice ?? "Не получилось проиграть голос. Проверьте связь и нажмите ещё раз".tr }
        }
    }
}

struct AssistantSettingsView: View {
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var voice = HumanVoice.shared
    @AppStorage(HumanVoice.voiceKey) private var gender = "female"
    @AppStorage(HumanVoice.speedKey) private var speed = 1.0
    @AppStorage(HumanVoice.speakKey) private var speaks = true
    @AppStorage(VoiceAssistantModel.continuousKey) private var continuous = true
    @State private var confirmForget = false
    @State private var previewing = false
    @State private var previewSerial = 0

    var body: some View {
        MaketList {
            Section { hero }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            Section {
                AssistantVoicePicker()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Темп речи").foregroundStyle(Theme.ink)
                        Spacer()
                        Text(speedTitle).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    Slider(value: $speed, in: 0.9...1.2, step: 0.05) {
                        Text("Темп речи")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise.fill").foregroundStyle(Theme.faint).accessibilityLabel(Text("Медленнее"))
                    } maximumValueLabel: {
                        Image(systemName: "hare.fill").foregroundStyle(Theme.faint).accessibilityLabel(Text("Быстрее"))
                    } onEditingChanged: { editing in
                        if !editing { preview() }
                    }
                    .tint(Theme.fill)
                }
            } header: {
                Text("Голос")
            } footer: {
                voiceFooter
            }

            Section {
                Toggle(isOn: $speaks) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Отвечать голосом").foregroundStyle(Theme.ink)
                        Text("помощник читает ответы вслух").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Toggle(isOn: $continuous) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Слушать дальше после ответа").foregroundStyle(Theme.ink)
                        Text("микрофон включается сам — можно продолжать разговор").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            } header: {
                Text("Разговор")
            } footer: {
                Text("Голосовой режим — как звонок: помощник слушает, отвечает голосом и снова слушает, пока вы не нажмёте «Чат» или «Завершить». «Слушать дальше» — для чата: после ответа микрофон включается сам. Шумно — нажмите «Чат» и напишите.")
            }
            .tint(Theme.accent)

            Section {
                TextField(AssistantMemory.defaultName(voice: gender), text: $memory.customName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                Picker("Обращение", selection: $memory.address) {
                    ForEach(AssistantMemory.Address.allCases) { address in
                        Text(address.title.tr).tag(address)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Имя и обращение")
            } footer: {
                Text("«Авто» — помощник подстроится под то, как вы с ним говорите.")
            }

            Section {
                Toggle(isOn: $memory.learns) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Запоминать, что вам нравится").foregroundStyle(Theme.ink)
                        Text(String(format: "%@ спросит «Запомнить это?» и запомнит только после «Да».".tr, memory.name))
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .tint(Theme.accent)
            }

            Section {
                if memory.items.isEmpty {
                    Text("Пока ничего. Расскажите о себе в разговоре — например, «меня зовут Анна» или «ремонт у меня в квартире на Ленина».")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                } else {
                    ForEach(memory.items) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.text)
                                    .font(.body)
                                    .foregroundStyle(Theme.ink)
                                if let date = item.date {
                                    Text(String(format: "из разговора · %@".tr, Self.day(date)))
                                        .font(.footnote)
                                        .foregroundStyle(Theme.faint)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            Spacer(minLength: 4)
                            Button {
                                Haptics.tap()
                                memory.remove(id: item.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.panelRaised, in: MaketPlate())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Забыть"))
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        let items = memory.items
                        for index in offsets where index < items.count { memory.remove(id: items[index].id) }
                    }
                }
            } header: {
                HStack {
                    Text(String(format: "Помнит · %lld".tr, memory.items.count))
                    Spacer()
                    if !memory.items.isEmpty { Text("удалите, что не так").textCase(nil) }
                }
            } footer: {
                Text("Можно и голосом: «забудь, что…».")
            }

            Section {
                accessRow("Смета, платежи, закупка", icon: "banknote", isOn: $memory.access.money)
                accessRow("Фото и акты", icon: "photo.on.rectangle", isOn: $memory.access.photos)
                accessRow("Команда и дневник", icon: "person.2", isOn: $memory.access.team)
            } header: {
                HStack {
                    Text(String(format: "Что видит %@".tr, memory.name))
                    Spacer()
                    Text("только этот объект").textCase(nil)
                }
            } footer: {
                Label {
                    Text("Мастера и бригада это не видят. Выключенное помощник не получает и не передаёт ИИ‑сервисам; задачи, этапы и планы он видит всегда.")
                } icon: {
                    Image(systemName: "lock").foregroundStyle(Theme.faint)
                }
            }

            if !memory.items.isEmpty {
                Section {
                    Button(role: .destructive) { confirmForget = true } label: {
                        Text(String(format: "Стереть всё, что помнит %@".tr, memory.name))
                    }
                }
            }

            Section {
                NavigationLink {
                    VoiceSkillsView()
                } label: {
                    Label("Что можно сказать", systemImage: "text.bubble")
                        .foregroundStyle(Theme.ink)
                }
            }

            Section {
                Label {
                    Text("Речь распознаёт служба Apple: с интернетом звук может уходить на серверы Apple, без интернета её распознаёт сам iPhone. Текст фразы, несколько последних реплик, описание открытого экрана, краткая сводка ваших объектов (названия, город, площадь, этаж, стадия, бюджет и траты, задачи, этапы, планы и комнаты, последние расчёты, подписи к фото, последняя запись дневника и роли в команде — без адреса объекта и контактов; лишнее выключается в «Что видит») и то, что помощник о вас помнит, наш сервер передаёт сторонним ИИ‑сервисам — OpenRouter (Anthropic, Google, OpenAI), GigaChat или YandexGPT — только чтобы ответить. Голос помощника — синтез речи: текст ответа озвучивают ElevenLabs, Microsoft или Яндекс SpeechKit. Память о вас хранится на этом iPhone; наш сервер её не сохраняет.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                } icon: {
                    Image(systemName: "lock.shield").foregroundStyle(Theme.assistant)
                }
            }

            // Согласие на передачу фото, документов и фраз нейросетям за пределами России (Core/AIConsent.swift).
            Section {
                NavigationLink {
                    AIConsentSettingsView()
                } label: {
                    Label("Конфиденциальность", systemImage: "hand.raised.fill")
                        .foregroundStyle(Theme.ink)
                }
            }

            // Замеры скорости — второстепенное, в самом низу.
            AssistantLatencySection()
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Помощник")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Забыть всё, что помощник знает о вас?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Стереть всё", role: .destructive) {
                memory.clear()
                Haptics.success()
            }
        } message: {
            Text("Имя помощника и обращение останутся.")
        }
        .onDisappear {
            if previewing { voice.stop() }
        }
    }

    private var hero: some View {
        HStack(spacing: 16) {
            VoiceOrb(size: 60, listening: voice.isSpeaking, level: voice.level)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: memory.name)
                    .font(.title2.weight(.heavy))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                Text("Голосовой помощник: нажмите на шар на любом экране и скажите, что сделать.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func accessRow(_ title: LocalizedStringKey, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label {
                Text(title).foregroundStyle(Theme.ink)
            } icon: {
                Image(systemName: icon).foregroundStyle(Theme.inkSecondary)
            }
        }
        .tint(Theme.accent)
        .onChange(of: isOn.wrappedValue) { _, _ in Haptics.selection() }
    }

    /// «сегодня», «вчера» или «2 дек».
    fileprivate static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "сегодня".tr }
        if calendar.isDateInYesterday(date) { return "вчера".tr }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        return sameYear ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    private var speedTitle: String {
        if abs(speed - 1) < 0.01 { return "Обычный".tr }
        return String(format: "%@×", CalculationEngine.format((speed * 100).rounded() / 100))
    }

    private func preview() {
        previewSerial += 1
        let serial = previewSerial
        previewing = true
        Task {
            await HumanVoice.shared.preview()
            if serial == previewSerial { previewing = false }
        }
    }

    /// Под голосом: живой голос сейчас недоступен — почему; откуда живой голос и что бывает, когда его нет.
    private var voiceFooter: some View {
        let me = BillingCenter.shared.me
        return VStack(alignment: .leading, spacing: 6) {
            if let notice = voice.notice {
                Label {
                    Text(verbatim: notice)
                } icon: {
                    Image(systemName: "text.bubble").accessibilityHidden(true)
                }
                .foregroundStyle(Theme.ink)
            }
            Text(String(format: "Голос один — живой, его озвучивает наш сервер: каждая новая фраза — в счёт бесплатных ответов помощника (%lld в день), дальше %@; частые фразы — бесплатно. Без связи, без кредитов или если сервер не успел, ответ приходит текстом — другим голосом помощник не говорит.".tr,
                        me?.helperFreePerDay ?? 20, CreditsText.count(me?.prices["tts"] ?? 1)))
        }
    }
}

// MARK: - «Ника · что помнит и что видит» (макет nmem)
// Свой экран вместо системного списка: шапка-капсула (имя помощника / «что помнит и что видит»), карточка «Запоминать, что
// вам нравится» с шаром, что помощник помнит (× — забыть), что он видит в объекте, примечание о приватности и красная ссылка
// «Стереть всё…» (с тем же подтверждением, что в «Помощнике»). Голос, имя и обращение, «Разговоры», «Что можно сказать»
// и «Конфиденциальность» — в меню «Ещё» справа в шапке.
// Открывается переходом в стеке или корнем NavigationStack в листе: «Назад» — `dismiss` (назад в стеке или закрыть лист).
// Лист, показанный из UIKit (`UIHostingController`), может передать `close` — тогда «Назад» зовёт его.

struct NikaMemoryView: View {
    /// Закрыть экран самому (лист из UIKit); nil — обычный `dismiss`.
    private let close: (() -> Void)?

    @ObservedObject private var memory = AssistantMemory.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false
    @State private var showsSettings = false
    @State private var showsSkills = false
    @State private var showsPrivacy = false

    init(close: (() -> Void)? = nil) {
        self.close = close
    }

    var body: some View {
        page
            .scrollIndicators(.hidden)
            .background { MeshBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .navigationDestination(isPresented: $showsSettings) { AssistantSettingsView() }
            .navigationDestination(isPresented: $showsSkills) { VoiceSkillsView() }
            .navigationDestination(isPresented: $showsPrivacy) { AIConsentSettingsView() }
            .confirmationDialog("Забыть всё, что помощник знает о вас?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Стереть всё", role: .destructive) {
                    memory.clear()
                    Haptics.success()
                }
            } message: {
                Text("Имя помощника и обращение останутся.")
            }
    }

    private var page: some View {
        let items = memory.items
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MaketTopBar(title: memory.name, subtitle: "что помнит и что видит".tr, back: { leave() }) {
                    moreMenu
                }
                learnCard
                    .padding(.top, 12)
                NikaMemSectionHeader(title: String(format: "Помнит · %lld".tr, items.count),
                                     note: items.isEmpty ? nil : "удалите, что не так".tr)
                factsBlock(items)
                NikaMemSectionHeader(title: String(format: "Что видит %@".tr, memory.name), note: "только этот объект".tr)
                accessCard
                privacyNote
                    .padding(.top, 12)
                if !items.isEmpty {
                    eraseLink
                        .padding(.top, 14)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
    }

    // MARK: Шапка

    /// «Ещё»: всё, что было в «Помощнике» и не поместилось на экран макета.
    @ViewBuilder private var moreMenu: some View {
        Button { showsSettings = true } label: {
            Label("Голос, имя и ответы", systemImage: "waveform")
        }
        Button { VoiceAssistantModel.shared.openConversations() } label: {
            Label("Разговоры", systemImage: "bubble.left.and.bubble.right")
        }
        Button { showsSkills = true } label: {
            Label("Что можно сказать", systemImage: "text.bubble")
        }
        Button { showsPrivacy = true } label: {
            Label("Конфиденциальность", systemImage: "hand.raised.fill")
        }
    }

    private func leave() {
        if let close { close() } else { dismiss() }
    }

    // MARK: Карточки

    /// Шар 40 · «Запоминать, что вам нравится» · переключатель.
    private var learnCard: some View {
        HStack(spacing: 12) {
            NikaOrb(size: 40)
            Toggle(isOn: $memory.learns) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Запоминать, что вам нравится")
                        .font(NikaInk.font(15.5, NikaInk.w650))
                        .foregroundStyle(Theme.ink)
                    Text(verbatim: String(format: "%@ предложит похожее в других комнатах".tr, memory.name))
                        .maketFont(13, .regular, relativeTo: .footnote)
                        .foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(NikaMemSwitchStyle())
        }
        .modifier(NikaMemCard(vertical: 12))
    }

    /// Что помощник помнит: строка на факт, × — забыть. Пусто — короткая подсказка без карточки.
    @ViewBuilder private func factsBlock(_ items: [AssistantMemory.Item]) -> some View {
        if items.isEmpty {
            Text("Пока ничего. Расскажите о себе в разговоре — например, «меня зовут Анна» или «ремонт у меня в квартире на Ленина».")
                .maketFont(13.5, .regular, relativeTo: .footnote)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        } else {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    NikaMemFactRow(item: item, first: item.id == items.first?.id) { forget(item) }
                }
            }
            .modifier(NikaMemCard(vertical: 0))
        }
    }

    private func forget(_ item: AssistantMemory.Item) {
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.25)) { memory.remove(id: item.id) }
    }

    /// Что помощник видит в открытом объекте.
    private var accessCard: some View {
        VStack(spacing: 0) {
            NikaMemAccessRow(icon: "banknote", title: "Смета, платежи, закупка", first: true, isOn: $memory.access.money)
            NikaMemAccessRow(icon: "photo.on.rectangle", title: "Фото и акты", first: false, isOn: $memory.access.photos)
            // `team`: роли команды и последняя запись дневника объекта (VoiceAssistant, сводка объекта). Переписки с бригадой
            // в приложении нет — подпись макета «Переписка с бригадой» вводила бы в заблуждение, поэтому честное название.
            NikaMemAccessRow(icon: "person.2", title: "Команда и дневник", first: false, isOn: $memory.access.team)
        }
        .modifier(NikaMemCard(vertical: 0))
    }

    /// Плашка `--panel-2` с замком.
    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lock")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(height: 18)
                .accessibilityHidden(true)
            Text(verbatim: noteText)
                .maketFont(13, .regular, relativeTo: .footnote)
                .lineSpacing(2.5)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 12)
        .background(NikaInk.panel2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Что видят мастера и что уходит ИИ‑сервисам — как в «Помощнике». Фраза макета «Разговоры … не уходят из приложения
    /// в чужие руки» неверна: просьба и сводка объекта идут через наш сервер внешним ИИ‑сервисам (полностью — в
    /// «Конфиденциальность»), поэтому здесь прежний честный текст.
    private var noteText: String {
        "Мастера и бригада это не видят. Выключенное помощник не получает и не передаёт ИИ‑сервисам; задачи, этапы и планы он видит всегда.".tr
    }

    /// Красная ссылка текстом, без кнопки; подтверждение — как в «Помощнике».
    private var eraseLink: some View {
        Button { confirmForget = true } label: {
            Text(verbatim: String(format: "Стереть всё, что помнит %@".tr, memory.name))
                .font(NikaInk.font(15, NikaInk.w650))
                .foregroundStyle(Theme.danger)
                .multilineTextAlignment(.leading)
                .tapArea(13, .vertical)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 2)
    }
}

// MARK: Части экрана «Что помнит и что видит»

/// Карточка `.crd`: `--panel`, линия `--line`, радиус 22, тень `--sh-1`, по бокам 14.
private struct NikaMemCard: ViewModifier {
    var vertical: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return content
            .padding(.vertical, vertical)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Theme.panel)
                    .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                    .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 6)
            }
            .overlay { shape.strokeBorder(Theme.hairline, lineWidth: 1) }
    }
}

/// Заголовок раздела — как у `SectionHeader`: 22, самый жирный; справа подпись 15.
private struct NikaMemSectionHeader: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
                .font(.sectionTitle)
                .tracking(-0.6)
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            if let note {
                Text(verbatim: note)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Линия между строками карточки (`.n-li + .n-li`).
private struct NikaMemLine: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// Строка памяти: факт 15/600, «из разговора · дата» 12.5/500, круглая × 30.
private struct NikaMemFactRow: View {
    let item: AssistantMemory.Item
    let first: Bool
    let forget: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.text)
                    .maketFont(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = item.date {
                    // Факты приходят только из разговора: «Запомнить это?» → «Да» или «запомни…» (AssistantMemory.learn).
                    Text(verbatim: String(format: "из разговора · %@".tr, AssistantSettingsView.day(date)))
                        .maketFont(13, .medium, relativeTo: .footnote)
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: Text("Забыть")) { forget() }
            Button(action: forget) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 30, height: 30)
                    .background(NikaInk.panel2, in: MaketPlate())
                    .tapArea(7)
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel(Text("Забыть"))
            .accessibilityValue(Text(verbatim: item.text))
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            if !first { NikaMemLine() }
        }
    }
}

/// Строка «что видит»: плитка 34 со значком, название 15/600 («выключено» под ним), переключатель.
private struct NikaMemAccessRow: View {
    let icon: String
    let title: LocalizedStringKey
    let first: Bool
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34)
                .background(NikaInk.panel2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .maketFont(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(Theme.ink)
                    if !isOn {
                        // Состояние VoiceOver читает из значения переключателя — здесь не повторяем.
                        Text("выключено")
                            .maketFont(13, .medium, relativeTo: .footnote)
                            .foregroundStyle(Theme.muted)
                            .accessibilityHidden(true)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(NikaMemSwitchStyle())
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            if !first { NikaMemLine() }
        }
    }
}

/// Переключатель макета: дорожка 46×28 (`--accent` / `--line-2`), белый кружок 22 с тенью, переезд .25 с.
/// Для VoiceOver — переключатель: название, «включено» / «выключено», двойное касание переключает.
private struct NikaMemSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.25)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                NikaMemSwitch(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: (configuration.isOn ? "включено" : "выключено").tr))
        .accessibilityAddTraits(.isToggle)
    }
}

private struct NikaMemSwitch: View {
    let isOn: Bool

    var body: some View {
        MaketPlate()
            .fill(isOn ? Theme.fill : Theme.stroke)
            .frame(width: 46, height: 28)
            .overlay {
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: Color.black.opacity(0.25), radius: 1.5, x: 0, y: 1)
                    .offset(x: isOn ? 9 : -9)
            }
            .animation(.easeInOut(duration: 0.25), value: isOn)
            .accessibilityHidden(true)
    }
}
