import SwiftUI
import AudioToolbox

// MARK: - «Руки заняты»
// Дело по шагам на весь экран: крупные слова, часы и голос. Пока Ника говорит, микрофон молчит, чтобы не слышать себя; договорила —
// слушает «дальше», «назад», «повтори», «таймер». Без микрофона всё то же кнопками. Шаги и слова — Core/HandsFree.swift.

struct HandsFreeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = HandsFreeCenter.shared
    @State private var open = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Телефон читает шаги вслух и сам засекает время. Скажите «дальше» или спросите: «какой шов?», «сколько осталось?».").font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let run = center.run {
                    MaketActionGroup {
                        MaketActionRow(symbol: "play.fill", title: String(format: "Продолжить: %@".tr, run.guide.title.tr), detail: String(format: "Шаг %1$lld из %2$lld".tr, run.index + 1, run.guide.steps.count)) { open = true }
                    }
                }
                MaketActionGroup {
                    ForEach(HandsFree.all) { guide in
                        MaketActionRow(symbol: "hand.raised", title: guide.title, detail: guide.note, separator: guide.id != HandsFree.all.last?.id, clip: guide.clip) {
                            start(guide)
                        }
                    }
                }
                Text("Сколько воды и сколько ждать, у каждого материала своё: верьте мешку и банке.").captionStyle().fixedSize(horizontal: false, vertical: true)
                Label("Заблокируйте iPhone — таймер и «Дальше» придут на Apple Watch уведомлением", systemImage: "applewatch").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 92)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Руки заняты")
        .helperScreen("Руки заняты")
        .fullScreenCover(isPresented: $open) { if let run = center.run { HandsFreeSteps(run: run) } }
        // Дело закончили кнопкой на закрытом экране.
        .onChange(of: center.run == nil) { _, over in if over { open = false } }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "hands" { HomeDemo.sheet = nil; start(HandsFree.all[0]) } }
        #endif
    }

    private func start(_ guide: HandsFree.Guide) {
        center.start(guide, facts: store.handsFreeFacts)
        open = true
    }
}

private struct HandsFreeSteps: View {
    /// Последний показанный шаг: дело закончилось — экран закрывается, а не мигает пустым.
    @State var run: HandsFreeRun
    @ObservedObject private var center = HandsFreeCenter.shared
    @StateObject private var ear = VoiceCommandRecognizer()
    @ObservedObject private var voice = HumanVoice.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    /// Сколько знаков услышанного уже разобрали.
    @State private var heard = 0
    /// Читаем шаг: меняется — прошлое чтение обрывается.
    @State private var reading = 0
    @State private var deaf = false
    /// Ответ на вопрос — и словами на экране.
    @State private var answer = ""
    @State private var listening: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CircleGlassButton("xmark", label: "Закрыть") { center.stop(); dismiss() }.padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: String(format: "%lld из %lld".tr, run.index + 1, run.guide.steps.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(run.step.title.tr).maketFont(46, .semibold, relativeTo: .largeTitle).tracking(-1.6).foregroundStyle(Theme.ink).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Text(run.step.text.tr).maketFont(25, .regular, relativeTo: .title2).tracking(-0.4).foregroundStyle(Theme.inkSecondary)
                    if run.step.seconds != nil { clock }
                    if !answer.isEmpty {
                        Text(verbatim: answer).font(.title3.weight(.medium)).foregroundStyle(Theme.ink).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
                .id(run.index).transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            hint
            MaketButtonRow {
                MaketButton(title: "Назад", icon: "chevron.left", primary: false, fill: true) { act(.back) }.disabled(run.index == 0)
                MaketButton(title: run.isLast ? "Готово" : "Дальше", icon: run.isLast ? "checkmark" : "chevron.right", fill: true) { act(.next) }
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .readableWidth(720)
        .screenBackground()
        .helperScreen("Руки заняты")
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; center.onScreen = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; center.onScreen = false; ear.stop(); voice.stop() }
        .task(id: "\(run.index)-\(reading)") { await read() }
        .task(id: "\(voice.isSpeaking)-\(ear.listening)-\(deaf)-\(phase == .active)") { await listen() }
        .onChange(of: ear.text) { _, text in hear(text) }
        .onChange(of: center.run) { _, now in
            guard let now else { Haptics.success(); dismiss(); return }
            if now.index != run.index { answer = "" }
            withAnimation(.easeInOut(duration: 0.25)) { run = now }
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { time in
            Button { act(.timer) } label: {
                HStack(spacing: 16) {
                    Text(verbatim: HandsFree.clock(run.left(now: time.date) ?? 0)).maketFont(76, .light, relativeTo: .largeTitle, digits: true).tracking(-3).foregroundStyle(Theme.accent)
                    Image(systemName: run.ends == nil ? "play.fill" : "stop.fill").font(.title2.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 58, height: 58).background(Theme.fill, in: Circle())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityLabel(Text(run.ends == nil ? "Засечь время" : "Остановить часы"))
            .onChange(of: time.date) { _, now in ring(now) }
        }
    }

    private var hint: some View {
        HStack(spacing: 14) {
            NikaRing(size: 62, line: 0, big: true).accessibilityHidden(true)
            Text((deaf ? ear.problem : nil).map { LocalizedStringKey($0) } ?? (deaf ? "Микрофон выключен: листайте кнопками" : "Скажите «дальше» или спросите: «сколько осталось?»"))
                .font(.headline.weight(.medium)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CircleGlassButton(deaf ? "mic.slash.fill" : "mic.fill", label: deaf ? "Включить микрофон" : "Выключить микрофон", size: 48) { deaf.toggle(); if deaf { ear.stop() } }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func act(_ command: HandsFree.Command) {
        Haptics.tap()
        voice.stop()
        if command == .again { reading += 1; return }
        // Часы засекли: чтобы вздрогнули и закрытый iPhone, и Apple Watch, нужны уведомления.
        if command == .timer { TaskReminders.askIfNeeded() }
        center.act(command)
    }

    /// Микрофон молчит, пока говорим.
    private func read() async {
        ear.stop()
        let step = run.step
        await voice.say(step.title.tr + ". " + step.text.tr)
    }

    private func listen() async {
        guard phase == .active, !deaf, !voice.isSpeaking, !ear.listening else { return }
        // Речь только что кончилась — дать звуку освободиться; служба речи сама замолкает раз в минуту — включаем снова.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, !voice.isSpeaking else { return }
        heard = 0
        await ear.start()
        if ear.problem != nil { deaf = true }
    }

    private func hear(_ text: String) {
        listening?.cancel()
        guard text.count > heard else { heard = min(heard, text.count); return }
        let fresh = String(text.dropFirst(heard))
        // «Что дальше» — вопрос, а не «дальше»: вопрос дослушиваем, команду делаем сразу.
        if HandsFree.question(fresh) == nil, !HandsFree.isAsking(fresh), let command = HandsFree.command(fresh) {
            heard = text.count
            act(command)
            return
        }
        listening = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let question = HandsFree.question(fresh)
            guard question != nil || HandsFree.isAsking(fresh) else { return }
            heard = text.count
            await say(question.map { HandsFree.answer($0, run, facts: center.facts) { $0.tr } } ?? "Этого не знаю. Скажите «дальше» или «повтори».".tr)
        }
    }

    private func say(_ words: String) async {
        withAnimation(.snappy) { answer = words }
        ear.stop()
        await voice.say(words)
    }

    private func ring(_ now: Date) {
        guard center.rings(now: now) else { return }
        Haptics.success()
        AudioServicesPlayAlertSound(1005)
        ear.stop()
        Task { await voice.say("Время вышло.".tr + " " + (run.isLast ? "" : "Скажите «дальше».".tr)) }
    }
}
