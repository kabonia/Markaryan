import SwiftUI

// MARK: - Настройки голосового помощника (Профиль → Помощник)
// Голос (женский/мужской, «Послушать»), темп речи, отвечать голосом, слушать дальше после ответа, имя помощника,
// обращение «ты»/«вы»/авто, что помощник знает о человеке (смахнуть — забыть, «Забыть всё») и коротко о приватности.
// Без своего NavigationStack: экран открывается внутри стека Профиля.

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
        List {
            Section { hero }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            Section {
                Picker("Голос", selection: $gender) {
                    Text("Женский").tag("female")
                    Text("Мужской").tag("male")
                }
                .pickerStyle(.segmented)
                .onChange(of: gender) { _, _ in Haptics.selection(); preview() }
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
                    .tint(Theme.assistant)
                }
                Button {
                    if previewing && voice.isSpeaking { voice.stop(); previewing = false } else { preview() }
                } label: {
                    Label((previewing && voice.isSpeaking ? "Стоп" : "Послушать").tr,
                          systemImage: previewing && voice.isSpeaking ? "stop.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.assistant)
                }
            } header: {
                Text("Голос")
            } footer: {
                voiceFooter
            }

            Section {
                Toggle("Отвечать голосом", isOn: $speaks)
                Toggle("Слушать дальше после ответа", isOn: $continuous)
            } header: {
                Text("Разговор")
            } footer: {
                Text("Без голоса ответ только появляется в панели. «Слушать дальше» — после ответа микрофон включается сам. Разговор идёт, пока панель открыта: «спасибо, всё», крестик или 3 минуты без обращений — и он закончен. Шумно — нажмите клавиатуру в панели и напишите.")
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
                if memory.items.isEmpty {
                    Text("Пока ничего. Расскажите о себе в разговоре — например, «меня зовут Анна» или «ремонт у меня в квартире на Ленина».")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                } else {
                    ForEach(memory.items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: item.text)
                                .font(.body)
                                .foregroundStyle(Theme.ink)
                            if let date = item.date {
                                Text(date, format: .dateTime.day().month().year())
                                    .font(.caption)
                                    .foregroundStyle(Theme.faint)
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: Text("Забыть")) { memory.remove(id: item.id) }
                    }
                    .onDelete { offsets in
                        let items = memory.items
                        for index in offsets where index < items.count { memory.remove(id: items[index].id) }
                    }
                }
            } header: {
                Text("Что помощник знает обо мне")
            } footer: {
                Text("Смахните влево, чтобы помощник забыл. Можно и голосом: «забудь, что…».")
            }

            if !memory.items.isEmpty {
                Section {
                    Button(role: .destructive) { confirmForget = true } label: {
                        Text("Забыть всё")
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
                    Text("Речь распознаёт служба Apple: с интернетом звук может уходить на серверы Apple, без интернета её распознаёт сам iPhone. Текст фразы, несколько последних реплик, описание открытого экрана, краткая сводка ваших объектов (названия, город, площадь, этаж, стадия, бюджет и траты, задачи, этапы, планы и комнаты — без адреса объекта и контактов) и то, что помощник о вас помнит, наш сервер передаёт сторонним ИИ‑сервисам — OpenRouter (Anthropic, Google, OpenAI), GigaChat или YandexGPT — только чтобы ответить. Голос помощника — синтез речи: текст ответа озвучивают ElevenLabs, Microsoft или Яндекс SpeechKit. Память о вас хранится на этом iPhone; наш сервер её не сохраняет.")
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
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Помощник")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Забыть всё, что помощник знает о вас?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Забыть всё", role: .destructive) {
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
            VoiceOrb(size: 60, listening: previewing && voice.isSpeaking, level: voice.level)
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

    /// Под голосом: живой голос сейчас недоступен — почему; откуда живой голос и когда вместо него говорит голос
    /// iPhone; голос iPhone упрощённый — где бесплатно скачать улучшенный.
    private var voiceFooter: some View {
        let me = BillingCenter.shared.me
        let language = Locale.current.localizedString(forLanguageCode: HumanVoice.languageCode)?.capitalized ?? HumanVoice.languageCode
        return VStack(alignment: .leading, spacing: 6) {
            if let notice = voice.notice {
                Label {
                    Text(verbatim: notice)
                } icon: {
                    Image(systemName: "iphone").accessibilityHidden(true)
                }
                .foregroundStyle(Theme.ink)
            }
            Text(String(format: "Живой голос озвучивает наш сервер: каждая новая фраза — в счёт бесплатных ответов помощника (%lld в день), дальше %lld кр.; знакомые фразы — бесплатно. Без связи, без кредитов или если сервер не успел, отвечает голос iPhone.".tr,
                        me?.helperFreePerDay ?? 20, me?.prices["tts"] ?? 1))
            if HumanVoice.deviceVoiceIsBasic(male: gender == "male") {
                Text(String(format: "Голос iPhone сейчас упрощённый и звучит как робот. Улучшенный — бесплатно: Настройки iPhone → Универсальный доступ → Устный контент → Голоса → %@, скачайте голос лучшего качества.".tr, language))
            }
        }
    }
}
