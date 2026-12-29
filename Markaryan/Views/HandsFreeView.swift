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
                Text("Телефон читает шаги вслух. Скажите «дальше», «таймер» или спросите: «какой шов?», «сколько осталось?».").font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let run = center.run {
                    MaketActionGroup {
                        MaketActionRow(symbol: "play.fill", title: String(format: "Продолжить: %@".tr, run.guide.title.tr), detail: String(format: "Шаг %1$lld из %2$lld".tr, run.index + 1, run.guide.steps.count), separator: true) {
                            // После перезапуска плитку комнаты взять заново.
                            center.facts = store.handsFreeFacts
                            warm(run.guide)
                            open = true
                        }
                        MaketActionRow(symbol: "checkmark", title: "Закончить", chevron: false) { center.stop() }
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
                // Часы работают в паре только с iPhone: на iPad этого не обещаем.
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Label("Заблокируйте iPhone — таймер и «Дальше» придут на Apple Watch уведомлением", systemImage: "applewatch").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
        warm(guide)
        open = true
    }

    /// Все шаги — голосом заранее: на стройке и в подвале связи может не быть.
    private func warm(_ guide: HandsFree.Guide) { HumanVoice.shared.warmUp(guide.steps.map(\.spoken) + [HandsFree.timeUp(last: false), HandsFree.timeUp(last: true)], asked: true) }
}

private extension HandsFree {
    static func timeUp(last: Bool) -> String { "Время вышло.".tr + (last ? "" : " " + "Скажите «дальше».".tr) }
}

private extension HandsFree.Step {
    /// Шаг вслух — на языке приложения.
    var spoken: String { title.tr + ". " + text.tr }
}

private struct HandsFreeSteps: View {
    /// Последний показанный шаг: дело закончилось — экран закрывается, а не мигает пустым.
    @State var run: HandsFreeRun
    @ObservedObject private var center = HandsFreeCenter.shared
    @StateObject private var ear = VoiceCommandRecognizer()
    @ObservedObject private var voice = HumanVoice.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Сколько знаков услышанного уже разобрали и когда послушались в прошлый раз.
    @State private var heard = 0
    @State private var doneAt = Date.distantPast
    /// Читаем шаг: меняется — прошлое чтение обрывается.
    @State private var reading = 0
    @State private var deaf = false
    /// Сами остановили микрофон: последние слова распознавание присылает и после этого — их уже разобрали.
    @State private var hushed = false
    /// Ответ на вопрос — и словами на экране.
    @State private var answer = ""
    @State private var listening: Task<Void, Never>?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CircleGlassButton("xmark", label: "Закрыть") { leave() }.padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: String(format: "%lld из %lld".tr, run.index + 1, run.guide.steps.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(run.step.title.tr).maketFont(46, .semibold, relativeTo: .largeTitle).tracking(-1.6).foregroundStyle(Theme.ink).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    // На крупном шрифте слова занимают весь экран: часы — сразу под названием шага.
                    if run.step.seconds != nil, typeSize.isBig { clock }
                    Text(run.step.text.tr).maketFont(25, .regular, relativeTo: .title2).tracking(-0.4).foregroundStyle(Theme.inkSecondary)
                    if run.step.seconds != nil, !typeSize.isBig { clock }
                    if !answer.isEmpty {
                        Text(verbatim: answer).font(.title3.weight(.medium)).foregroundStyle(Theme.ink).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, typeSize.isBig ? 12 : 34).padding(.bottom, 24)
                .id(run.index).transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Мягкий край: видно, что шаг продолжается ниже.
            .overlay(alignment: .bottom) { LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom).frame(height: 24).allowsHitTesting(false) }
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
        // Слушает сам экран: второй микрофон и шар поверх кнопок здесь ни к чему.
        .hidesAssistantOrb()
        // Читает VoiceOver: микрофон слушал бы его самого, листают кнопками.
        .onAppear { ScreenAwake.hold("hands-free"); center.onScreen = true; if voiceOver { deaf = true } }
        .onDisappear { ScreenAwake.release("hands-free"); center.onScreen = false; ear.stop(); voice.stop() }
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
            NikaRing(size: typeSize.isBig ? 44 : 62, line: 0, big: true).accessibilityHidden(true)
            Text(verbatim: tip).font(.headline.weight(.medium)).foregroundStyle(Theme.muted)
                .lineLimit(typeSize.isBig ? 2 : nil).minimumScaleFactor(typeSize.isBig ? 0.6 : 1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CircleGlassButton(deaf ? "mic.slash.fill" : "mic.fill", label: deaf ? "Включить микрофон" : "Выключить микрофон", size: 48) { deaf.toggle(); if deaf { ear.stop() } }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    /// Что сказать сейчас; шаг не прозвучал — почему и что делать.
    private var tip: String {
        if let problem = ear.problem { return problem }
        if voice.unspoken, !voiceOver {
            let why = AppNetwork.shared.online ? voice.silentReason ?? "голос не ответил" : "Нет интернета"
            return String(format: "%@ — читайте на экране".tr, VoiceAssistantModel.upperFirst(why.tr))
        }
        if deaf { return "Микрофон выключен: листайте кнопками".tr }
        if typeSize.isBig, run.step.seconds == nil || run.ends != nil { return "Скажите «дальше».".tr }
        return (run.step.seconds != nil && run.ends == nil ? "Скажите «таймер» или «дальше»" : "Скажите «дальше» или спросите: «сколько осталось?»").tr
    }

    /// Дело не закончено: шаг и часы остаются, вернуться — «Продолжить».
    private func leave() {
        if run.index == 0, run.ends == nil { center.stop() }
        dismiss()
    }

    private func act(_ command: HandsFree.Command) {
        Haptics.tap()
        voice.stop()
        if command == .stop { leave(); return }
        if command == .again { reading += 1; return }
        // Часы засекли: чтобы вздрогнули и закрытый iPhone, и Apple Watch, нужны уведомления.
        if command == .timer { TaskReminders.askIfNeeded() }
        center.act(command)
    }

    /// Микрофон молчит, пока говорим.
    private func read() async { await speak(run.step.spoken) }

    /// Вслух — о том и просили, поэтому и при выключенных ответах голосом; включён VoiceOver — говорит он.
    private func speak(_ words: String) async {
        hush()
        if voiceOver { UIAccessibility.post(notification: .announcement, argument: words) } else { await voice.read(words) }
    }

    private func listen() async {
        guard phase == .active, !deaf, !voice.isSpeaking, !ear.listening else { return }
        // Речь только что кончилась — дать звуку освободиться; служба речи сама замолкает раз в минуту — включаем снова.
        try? await Task.sleep(for: .milliseconds(450))
        while !Task.isCancelled, !voice.isSpeaking {
            heard = 0
            hushed = false
            await ear.start()
            guard ear.problem != nil else { return }
            guard VoiceCommandRecognizer.allowed else { deaf = true; return }
            // Микрофон занят звонком — попробуем ещё: нажать на кнопку некому.
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func hush() {
        hushed = true
        ear.stop()
    }

    private func hear(_ text: String) {
        listening?.cancel()
        guard !hushed, !deaf else { return }
        guard text.count > heard else { heard = min(heard, text.count); return }
        let fresh = String(text.dropFirst(heard))
        // «Что дальше» — вопрос, а не «дальше»: вопрос дослушиваем, команду делаем сразу. «Закончи» тоже дослушиваем: это бывает «закончил».
        let command = HandsFree.question(fresh) == nil && !HandsFree.isAsking(fresh) ? HandsFree.command(fresh) : nil
        if let command, command != .stop {
            heard = text.count
            // «Готово, дальше» и «засеки таймер» приходят по слову, а просьба одна; идущие часы выключают касанием.
            guard Date().timeIntervalSince(doneAt) > 1.5, command != .timer || run.ends == nil else { return }
            doneAt = Date()
            act(command)
            return
        }
        listening = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            if command == .stop { act(.stop); return }
            let question = HandsFree.question(fresh)
            // Замолчали: разговор рядом следующей команде не мешает.
            heard = text.count
            guard question != nil || HandsFree.isAsking(fresh) else { return }
            await say(question.map { HandsFree.answer($0, run, facts: center.facts) { $0.tr } } ?? "Этого не знаю. Скажите «дальше» или «повтори».".tr)
        }
    }

    private func say(_ words: String) async {
        withAnimation(.snappy) { answer = words }
        await speak(words)
    }

    private func ring(_ now: Date) {
        guard center.rings(now: now) else { return }
        hush()
        Task {
            // Микрофон отпускает звук не сразу, а при нём звонка не слышно.
            try? await Task.sleep(for: .milliseconds(350))
            Haptics.success()
            AudioServicesPlayAlertSound(1005)
            await speak(HandsFree.timeUp(last: run.isLast))
        }
    }
}
