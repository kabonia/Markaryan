import SwiftUI
import AudioToolbox

// MARK: - «Руки заняты»
// Дело по шагам на весь экран: крупные слова, часы и голос. Пока Ника говорит, микрофон молчит, чтобы не слышать себя; договорила —
// слушает «дальше», «назад», «повтори», «таймер». Без микрофона всё то же кнопками. Шаги и слова — Core/HandsFree.swift.

struct HandsFreeView: View {
    @State private var run: HandsFreeRun?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Телефон прочитает шаги вслух и сам засечёт время. Говорите «дальше», «назад» или «повтори».").font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                MaketActionGroup {
                    ForEach(HandsFree.all) { guide in
                        MaketActionRow(symbol: "hand.raised", title: guide.title, detail: guide.note, separator: guide.id != HandsFree.all.last?.id, clip: guide.clip) {
                            run = HandsFreeRun(guide)
                        }
                    }
                }
                Text("Сколько воды и сколько ждать, у каждого материала своё: верьте мешку и банке.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 92)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Руки заняты")
        .helperScreen("Руки заняты")
        .fullScreenCover(item: $run) { HandsFreeSteps(run: $0) }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "hands" { HomeDemo.sheet = nil; run = HandsFreeRun(HandsFree.all[0]) } }
        #endif
    }
}

extension HandsFreeRun: Identifiable { var id: String { guide.id } }

private struct HandsFreeSteps: View {
    @State var run: HandsFreeRun
    @StateObject private var ear = VoiceCommandRecognizer()
    @ObservedObject private var voice = HumanVoice.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    /// Сколько знаков услышанного уже разобрали.
    @State private var heard = 0
    /// Читаем шаг: меняется — прошлое чтение обрывается.
    @State private var reading = 0
    @State private var deaf = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CircleGlassButton("xmark", label: "Закрыть") { dismiss() }.padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: String(format: "%lld из %lld".tr, run.index + 1, run.guide.steps.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(run.step.title.tr).maketFont(46, .semibold, relativeTo: .largeTitle).tracking(-1.6).foregroundStyle(Theme.ink).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Text(run.step.text.tr).maketFont(25, .regular, relativeTo: .title2).tracking(-0.4).foregroundStyle(Theme.inkSecondary)
                    if run.step.seconds != nil { clock }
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
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; ear.stop(); voice.stop() }
        .task(id: "\(run.index)-\(reading)") { await read() }
        .task(id: "\(voice.isSpeaking)-\(ear.listening)-\(deaf)-\(phase == .active)") { await listen() }
        .onChange(of: ear.text) { _, text in hear(text) }
        .onChange(of: run.finished) { _, done in if done { Haptics.success(); dismiss() } }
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
            Text(ear.problem.map { LocalizedStringKey($0) } ?? (deaf ? "Микрофон выключен: листайте кнопками" : "Скажите «дальше», «назад» или «повтори»"))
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
        withAnimation(.easeInOut(duration: 0.25)) { _ = run.apply(command) }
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
        guard text.count > heard else { heard = min(heard, text.count); return }
        let fresh = String(text.dropFirst(heard))
        guard let command = HandsFree.command(fresh) else { return }
        heard = text.count
        act(command)
    }

    private func ring(_ now: Date) {
        guard run.rings(now: now) else { return }
        Haptics.success()
        AudioServicesPlayAlertSound(1005)
        ear.stop()
        Task { await voice.say("Время вышло.".tr) }
    }
}
