import SwiftUI

// MARK: - Задание функции до её запуска
// Любая функция ИИ сначала слушает: человек говорит, что ему нужно, — и только потом она начинает, уже с этим заданием. Записать
// его можно здесь (микрофон в карточке) или просто сказать Нике: она видит функцию на экране, её цену и загруженное.
// Кнопка с ценой `AIGateBox` заводит задание сама; своему экрану — `AITask` в `@StateObject`, карточка `AITaskCard` и `.aiTask(…)`.

@MainActor final class AITask: ObservableObject {
    let id = UUID()
    /// Слова человека: «только материалы, кухню не трогай».
    @Published var wish = ""

    // Ниже — живые сведения о кнопке. Экран обновляет их на каждой перерисовке, поэтому они не публикуются.
    /// Уже переведено: «Проверить смету мастера».
    fileprivate(set) var title = ""
    fileprivate(set) var price: AIPrice?
    fileprivate(set) var blocked: String?
    fileprivate(set) var running = false
    fileprivate(set) var start = AITask.nothing
    private static let nothing: () -> AssistantOutcome = { AssistantOutcome(title: "", detail: nil, ok: false, undoable: false) }

    /// Экран с функцией виден. `start` держит весь экран, а экран — это задание: ушёл — отпускаем, иначе в памяти остались бы оба.
    @Published fileprivate var shown = false { didSet { if !shown { start = Self.nothing } } }

    /// Задание без пустот — таким оно уходит в запуск.
    var words: String { wish.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Что на кнопке сейчас. Зовётся из `body`: ничего не публикует.
    func now(_ title: String, price: AIPrice?, blocked: String?, running: Bool, start: @escaping () -> AssistantOutcome) {
        self.title = title
        self.price = price
        self.blocked = blocked
        self.running = running
        if shown { self.start = start }
    }

    /// «Начинаю: Дизайн по фото» — запуск своей кнопкой экрана.
    static func started(_ title: String, _ work: () -> Void) -> AssistantOutcome {
        work()
        return AssistantScreenText.done(String(format: "Начинаю: %@".tr, title))
    }

    var sight: NikaSight.Task { NikaSight.Task(title: title, price: priceText, wish: words, blocked: blocked, running: running) }

    /// «4 кредита», «бесплатно»; цена ещё грузится — nil.
    var priceText: String? {
        switch price {
        case .free: return "бесплатно".tr
        case .pack: return "из пакета".tr
        case .credits(let n, _): return CreditsText.count(n)
        default: return nil
        }
    }
}

// MARK: - Для Ники

/// Функции, которые сейчас на экране и ждут запуска. Верхняя — та, о которой говорит человек.
@MainActor final class AITaskDesk: ObservableObject {
    static let shared = AITaskDesk()
    @Published private(set) var tasks: [AITask] = []

    var top: AITask? { tasks.last }
    var sight: NikaSight.Task? { top.map(\.sight) }

    fileprivate func show(_ task: AITask) {
        tasks.removeAll { $0.id == task.id }
        tasks.append(task)
    }

    fileprivate func hide(_ task: AITask) { tasks.removeAll { $0.id == task.id } }

    static let wishTool = "task.wish", startTool = "task.start"

    /// Что Ника может с функцией на экране: записать задание и начать.
    var tools: [AssistantTool] {
        guard let task = top, !task.title.isEmpty else { return [] }
        return [
            AssistantTool(Self.wishTool, "Записать задание для функции «\(task.title)» на экране — до её запуска",
                          args: ["text": "string — что нужно, словами человека, полностью", "add": "bool? — true: дописать к прежнему заданию"]),
            AssistantTool(Self.startTool, "Начать: «\(task.title)» — только когда человек просит начать")
        ]
    }

    func handles(_ name: String) -> Bool { top != nil && (name == Self.wishTool || name == Self.startTool) }

    func perform(_ action: AssistantAction) -> AssistantOutcome {
        guard let task = top else { return AssistantScreenText.failed("Это на этом экране не получилось".tr) }
        if action.name == Self.startTool {
            if let blocked = task.blocked { return AssistantScreenText.failed(blocked.tr) }
            guard !task.running else { return AssistantScreenText.failed("Уже работаю над этим".tr) }
            // Цены ещё нет — спросить о ней не вышло бы, а потолка у списания не было бы.
            switch task.price {
            case .loading?, .failed?, nil:
                Task { await BillingCenter.shared.refreshBalance() }
                return AssistantScreenText.failed("Баланс ещё загружается — скажите ещё раз через пару секунд".tr)
            default: return task.start()
            }
        }
        let text = (action.string("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return AssistantScreenText.failed("Скажите, что нужно сделать".tr) }
        withAnimation(.snappy) {
            task.wish = String((action.bool("add") == true ? NikaSight.adding(text, to: task.wish) : text).prefix(NikaSight.wishLimit))
        }
        return AssistantScreenText.done("Задание записано".tr, detail: task.words)
    }
}

private struct AITaskModifier: ViewModifier {
    let task: AITask

    func body(content: Content) -> some View {
        content
            .onAppear { task.shown = true; AITaskDesk.shared.show(task) }
            .onDisappear { AITaskDesk.shared.hide(task); task.shown = false }
    }
}

extension View {
    /// Функция на этом экране: Ника видит её и может записать задание и начать.
    func aiTask(_ task: AITask) -> some View { modifier(AITaskModifier(task: task)) }

    /// У экрана своё поле «Пожелания»: оно и задание Ники — одно и то же.
    func aiTask(_ task: AITask, words: Binding<String>) -> some View {
        aiTask(task)
            .onAppear { if task.wish != words.wrappedValue { task.wish = words.wrappedValue } }
            .onChange(of: words.wrappedValue) { _, now in if task.wish != now { task.wish = now } }
            .onChange(of: task.wish) { _, now in if words.wrappedValue != now { words.wrappedValue = now } }
    }
}

// MARK: - Карточка

/// «Сказать, что нужно» — одной строкой над кнопкой с ценой; большая — когда файл уже загружен и дальше ждём слов человека.
struct AITaskCard: View {
    @ObservedObject var task: AITask
    /// Русские ключи.
    var title = "Скажите, что нужно"
    var note = "голосом, до начала работы"
    var example = "Например: посчитай только материалы, кухню не трогай"
    var large = false
    /// Готовые задания одним касанием.
    var ready: [String] = []
    /// Что ИИ просит уточнить (уже переведено): вопросы — в окне над полем.
    var asks: [String] = []
    /// Задание поменяли в окне и закрыли его.
    var changed: () -> Void = {}
    @State private var open = false
    @State private var before = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.tap(); before = task.words; open = true } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            if large, !ready.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(ready, id: \.self) { item in
                        GlassChip(item.tr, selected: task.words == item.tr) {
                            before = task.words
                            withAnimation(.snappy) { task.wish = task.words == item.tr ? "" : item.tr }
                            changed()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $open, onDismiss: { if task.words != before { changed() } }) { AITaskSheet(task: task, example: example, asks: asks) }
    }

    private var face: some View {
        let empty = task.words.isEmpty, side: CGFloat = large ? 60 : 44
        return HStack(spacing: 14) {
            Image(systemName: empty ? "mic.fill" : "text.bubble").font(large ? .title2.weight(.semibold) : .headline.weight(.semibold))
                .foregroundStyle(large && empty ? Theme.onAccent : Theme.accent)
                .frame(width: side, height: side)
                .background { Circle().fill(large && empty ? Theme.fill : Theme.accentTint) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if empty {
                    Text(title.tr).font(large ? .title3.weight(.semibold) : .headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    Text("Ваше задание").font(.subheadline).foregroundStyle(Theme.muted)
                    Text(verbatim: task.words).font(.headline.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(large ? 6 : 2)
                }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: empty ? "chevron.right" : "pencil").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(large ? 16 : 10)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Окно: говорим

/// Микрофон включается сам: окно открыли, чтобы сказать. Слова видно сразу, поправить можно пальцем; «Готово» — и они в задании.
struct AITaskSheet: View {
    @ObservedObject var task: AITask
    let example: String
    var asks: [String] = []
    @StateObject private var voice = VoiceCommandRecognizer()
    @ObservedObject private var eyes = NikaEyes.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    /// Что было до нынешней диктовки: новые слова дописываются.
    @State private var said = ""
    @State private var pulse = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                Text("Что нужно сделать?").windowTitleStyle(lines: 2).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !eyes.here.isEmpty { NikaSeesRow(seen: eyes.here) }
                    ForEach(asks, id: \.self) { question in
                        Label { Text(verbatim: question).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "questionmark.circle").foregroundStyle(Theme.accentDeep) }
                            .font(.headline.weight(.medium)).foregroundStyle(Theme.ink)
                    }
                    TextField(example.tr, text: $text, axis: .vertical)
                        .font(.title3).foregroundStyle(Theme.ink).lineLimit(4...12).padding(16).fieldSurface()
                        .focused($typing)
                        .accessibilityLabel(Text("Задание"))
                    DictationProblem(voice: voice)
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
                .readableWidth()
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .screenBackground()
        .maketPinned { bar }
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            text = task.wish
            #if DEBUG
            if ScreenshotRoute.current != nil { return }
            #endif
            talk()
        }
        .onDisappear { voice.stop() }
        // Окно могут закрыть и крестиком, и пальцем вниз: сказанное сразу в задании.
        .onChange(of: text) { _, now in task.wish = String(now.trimmingCharacters(in: .whitespacesAndNewlines).prefix(NikaSight.wishLimit)) }
        .onChange(of: voice.text) { _, heard in
            guard !heard.isEmpty else { return }
            text = String(NikaSight.adding(heard, to: said).prefix(NikaSight.wishLimit))
        }
        .onChange(of: typing) { _, on in if on { voice.stop() } }
        .onChange(of: voice.listening) { _, on in pulse = on && !reduceMotion }
    }

    private var bar: some View {
        VStack(spacing: 12) {
            Button { Haptics.tap(); if voice.listening { voice.stop() } else { talk() } } label: {
                VStack(spacing: 8) {
                    Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.title.weight(.semibold))
                        .foregroundStyle(voice.listening ? Theme.onStatus : Theme.onAccent)
                        .frame(width: 84, height: 84)
                        .background {
                            Circle().fill(voice.listening ? Theme.danger : Theme.fill)
                            Circle().stroke(Theme.danger.opacity(voice.listening ? 0.35 : 0), lineWidth: 6).padding(pulse ? -12 : -4)
                                .animation(.easeInOut(duration: 0.9), value: pulse)
                        }
                    Text(voice.listening ? "Говорите… Нажмите, когда закончите" : text.isEmpty ? "Нажмите и говорите" : "Добавить голосом")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                }
                .padding(.top, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            PrimaryButton(title: "Готово", icon: "checkmark") { done() }
        }
    }

    private func talk() {
        typing = false
        said = text
        Task { await voice.start() }
    }

    private func done() {
        voice.stop()
        Haptics.success()
        dismiss()
    }
}

/// «Ника видит: Смета.xlsx, 84 строки» — загруженное на этом экране, с картинкой.
struct NikaSeesRow: View {
    let seen: [NikaEyes.Seen]

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let picture = seen.first(where: { $0.picture != nil })?.picture { Image(uiImage: picture).resizable().scaledToFill() } else {
                    Image(systemName: "eye").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 48, height: 48, alignment: .top).background(Theme.accentTint).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%@ видит".tr, AssistantMemory.shared.name)).font(.subheadline).foregroundStyle(Theme.muted)
                Text(verbatim: names).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var names: String {
        let first = seen.prefix(2).map { $0.item.note.isEmpty ? $0.item.name : $0.item.name + ", " + $0.item.note }.joined(separator: "; ")
        return seen.count > 2 ? first + " " + String(format: "и ещё %lld".tr, seen.count - 2) : first
    }
}

// MARK: - Микрофон у поля

/// Поле «Пожелания» с микрофоном: говорить удобнее, чем печатать.
struct WishField: View {
    /// Уже переведено.
    let example: String
    @Binding var text: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(example, text: $text, axis: .vertical).lineLimit(2...6).frame(maxWidth: .infinity, alignment: .leading)
            DictateButton(text: $text)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10).fieldSurface()
    }
}

/// Микрофон в поле: сказанное дописывается к тому, что уже есть.
struct DictateButton: View {
    @Binding var text: String
    @StateObject private var voice = VoiceCommandRecognizer()
    @State private var said = ""

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button {
                Haptics.tap()
                if voice.listening { voice.stop() } else { said = text; Task { await voice.start() } }
            } label: {
                Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.headline.weight(.semibold))
                    .foregroundStyle(voice.listening ? Theme.onStatus : Theme.accent)
                    .frame(width: 44, height: 44)
                    .background { Circle().fill(voice.listening ? Theme.danger : Theme.accentTint) }
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel(voice.listening ? Text("Остановить запись") : Text("Надиктовать"))
            DictationProblem(voice: voice, side: .trailing)
        }
        .onChange(of: voice.text) { _, heard in if !heard.isEmpty { text = NikaSight.adding(heard, to: said) } }
        .onDisappear { voice.stop() }
    }
}

/// Почему диктовка не идёт. Доступ запрещён — рядом «Открыть Настройки».
struct DictationProblem: View {
    @ObservedObject var voice: VoiceCommandRecognizer
    var side = HorizontalAlignment.leading

    var body: some View {
        if let problem = voice.problem {
            VStack(alignment: side, spacing: 8) {
                Text(verbatim: voice.needsSettings ? "Разрешите микрофон и распознавание речи".tr : problem).font(.subheadline).foregroundStyle(Theme.danger)
                    .multilineTextAlignment(side == .trailing ? .trailing : .leading).fixedSize(horizontal: false, vertical: true)
                if voice.needsSettings { MaketLink("Открыть Настройки", chevron: false) { openPhoneSettings() } }
            }
        }
    }
}
