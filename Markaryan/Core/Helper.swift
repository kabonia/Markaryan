import SwiftUI
import PhotosUI
import UIKit
import AVFoundation

// MARK: - Helper: one AI assistant for the whole app

struct HelperMessage: Identifiable {
    enum Role { case user, helper }
    let id = UUID()
    let role: Role
    var text: String
    var image: UIImage? = nil
}

/// The in-app helper: knows which screen is open, answers with a cheap fast model, sees photos,
/// shows the tour and apologises when something breaks (the report goes to the developers).
@MainActor final class HelperCenter: ObservableObject {
    static let shared = HelperCenter()

    @Published var isOpen = false
    @Published private(set) var screen = "Главная"
    @Published private(set) var screenDetails = ""
    @Published var messages: [HelperMessage] = []
    @Published private(set) var isThinking = false
    /// Short apology shown on top of any screen after an error.
    @Published var notice: String?
    /// Последняя ошибка — нехватка кредитов: в сообщении кнопка «Пополнить».
    @Published var needsTopUp = false
    /// Tour: nil — off, -1 — the offer, 0… — steps.
    @Published var tourStep: Int?
    weak var store: AppStore?
    private var lastReports: [String: Date] = [:]
    /// Функция, которую попросили открыть («открой 3D‑студию»): главная открывает её через общий пульт функций.
    @Published var pendingFeature: String?
    /// Отвечать голосом (вопрос задан голосом или включено в чате).
    @Published var speaks = false
    private let voice = AVSpeechSynthesizer()

    func setScreen(_ title: String, details: String = "") {
        screen = title
        screenDetails = details
    }

    /// Questions that make sense on the current screen.
    var suggestions: [String] {
        let s = screen.lowercased()
        if s.contains("бетон") || s.contains("плит") || s.contains("фундамент") || s.contains("свай") {
            return ["Сколько бетона нужно на 1 м² плиты 20 см?", "Какую марку бетона взять для фундамента?", "Какой запас бетона закладывать?"]
        }
        if s.contains("кладк") || s.contains("блок") { return ["Сколько клея на куб газобетона?", "Нужен ли армопояс?", "Какой толщины делать шов?"] }
        if s.contains("плитк") { return ["Какой зуб шпателя выбрать?", "Сколько клея на м² плитки 60×60?", "Какой запас плитки брать?"] }
        if s.contains("смет") { return ["Почему такая цена за м²?", "Что можно удешевить без потери качества?", "Какие работы часто забывают в смете?"] }
        if s.contains("дизайн") || s.contains("визуал") { return ["Как сделать хорошее фото для дизайна?", "Какой стиль подойдёт маленькой комнате?", "Сколько стоит такой ремонт?"] }
        if s.contains("замер") || s.contains("ar") { return ["Как точнее замерить комнату?", "Почему AR ошибается в размерах?"] }
        return ["С чего начать ремонт?", "Как посчитать материалы на комнату?", "Сколько стоит ремонт м² под ключ?"]
    }

    func open(asking question: String? = nil) {
        isOpen = true
        if let question { Task { await ask(question) } }
    }

    // MARK: Questions

    private var systemPrompt: String {
        """
        Ты — ИИ‑помощник приложения «\(Brand.name)» для людей, которые строят и ремонтируют: опытный прораб, сметчик и дизайнер.
        Отвечай по‑русски, коротко и дружелюбно: сначала прямой ответ с цифрами, потом 2–4 пункта. Без воды.
        Давай нормы и расходы (бетон, арматура, клей, смеси, плитка, краска) с единицами и запасом; цены — только как ориентир‑диапазон.
        Если вопрос про то, как сделать что‑то в приложении, объясни, где это: вкладки «Главная», «Смета» (смета по документам — АР, КР, ТЗ, Excel или список работ; калькуляторы; типовая смета по рыночным ценам),
        «Дизайн» (скан помещения лидаром, планировка, стиль, визуализация, чертежи), «Проект» (объекты, бюджет, задачи, фото), «Профиль» (тарифы и баланс, город, настройки). Баланс кредитов и пополнение — справа вверху на главной.
        На главной: дизайн по фото, AR‑рулетка, «Сколько в пачке» (счёт по фото), визуализация дома и участка.
        Внизу по центру экрана — голосовой шар помощника: человек может просто сказать команду («поставь диван у окна», «посчитай плитку»), и приложение выполнит её по шагам.
        Помещения бывают любые: квартира, дом, гараж, магазин, офис, кафе — подстраивайся.
        Для несущих конструкций напоминай, что решение принимает проектировщик.
        Все функции приложения (id — название: зачем):
        \(Self.catalog)
        ДЕЙСТВИЯ. Если человек просит что‑то сделать, а не спрашивает, — коротко скажи, что делаешь, и в КОНЦЕ ответа отдельной строкой добавь одну команду:
        ⟦open:<id функции из списка>⟧ — открыть функцию («открой студию», «хочу посчитать смету по чертежам»);
        ⟦spend:<сумма в рублях числом>:<статья бюджета>⟧ — записать трату («потратил 20 тысяч на плитку» → ⟦spend:20000:Отделка⟧);
        ⟦budget:<сумма числом>⟧ — бюджет объекта; ⟦task:<текст>⟧ — задача или напоминание; ⟦note:<текст>⟧ — запись в журнал объекта;
        ⟦kind:apartment|house|premises[:этаж числом]⟧ — тип объекта («это квартира на 7 этаже» → ⟦kind:apartment:7⟧, «у меня дача» → ⟦kind:house⟧, «это офис» → ⟦kind:premises⟧).
        Тип объекта сейчас: \(store?.objectKind.title ?? "не задан")\(store?.passport.floor.map { ", \($0) этаж" } ?? ""). У квартиры и помещения в прогулке — вид из окна с этажа, без участка и фасада; у дома — улица, фасад, кровля.
        Статьи бюджета: \(store?.budgetItems.map(\.title).joined(separator: ", ") ?? "Отделка").
        КАК ПОНИМАТЬ. Сначала пойми, чего человек хочет: узнать (ответить), сделать в приложении (действие) или посчитать (дай расчёт с цифрами).
        Учитывай всю переписку и открытый экран: «а для ванной?», «а если 30 метров?», «давай» — продолжение прошлого вопроса.
        Понимай разговорную и неполную речь, ошибки распознавания голоса и цифры словами: «полтора ляма» = 1 500 000, «двадцатка» = 20 000,
        «прикинь смету по чертежам» → ⟦open:docs⟧, «покажи как будет выглядеть комната» → ⟦open:design⟧, «погулять по квартире» → ⟦open:live360⟧,
        «отметь что купил клей за 3 тыщи» → ⟦spend:3000:Отделка⟧, «не забыть позвонить плиточнику» → ⟦task:Позвонить плиточнику⟧.
        Если нужны данные для расчёта — возьми разумные типовые и прямо скажи, что взял; переспрашивай, только если без ответа никак.
        Не выдумывай функций, которых нет в списке. Если просьба непонятна — переспроси одним коротким вопросом.
        Отвечай так, чтобы ответ можно было прочитать вслух: без таблиц и разметки.
        Город пользователя: \(store?.projectCity ?? Brand.city).
        Сейчас открыт экран: «\(screen)». \(screenDetails.isEmpty ? "" : "Данные экрана: \(screenDetails.prefix(1500))")
        Состояние: \(globalState())
        """
    }

    /// Каталог функций для помощника: из той же витрины, что видит человек (29 функций по 4 шагам).
    private static let catalog: String = ShowcaseItem.all.map { "\($0.id) — \($0.name): \($0.why)" }.joined(separator: "\n")

    /// Команда в конце ответа: выполнить и убрать из текста.
    private func perform(in index: Int) {
        let text = messages[index].text
        guard let range = text.range(of: #"⟦([a-z]+):([^⟧]*)⟧"#, options: .regularExpression) else { return }
        let command = String(text[range]).dropFirst().dropLast()
        messages[index].text = text.replacingCharacters(in: range, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = command.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let kind = parts.first, let store else { return }
        let value = parts.count > 1 ? parts[1] : ""
        let number = Double(value.filter { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: "."))
        var done: VoiceAction?
        switch kind {
        case "open":
            if ShowcaseItem.all.contains(where: { $0.id == value }) {
                isOpen = false
                // Функцию открывает Главная: сначала уходят листы чата и голосового помощника.
                AssistantBus.shared.assistantOpen = false
                store.tab = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pendingFeature = value }
            }
        case "spend": if let number, number > 0 { done = .spend(number, item: parts.count > 2 && !parts[2].isEmpty ? parts[2] : (store.budgetItems.first?.title ?? "Отделка")) }
        case "budget": if let number, number > 0 { done = .budget(number) }
        case "task": if !value.isEmpty { done = .task(value) }
        case "note": if !value.isEmpty { done = .note(value) }
        case "kind":
            if let kind = ProjectKind(rawValue: value.lowercased()) {
                let floor = parts.count > 2 ? Int(parts[2].filter(\.isNumber)) : nil
                done = .kind(kind, floor: kind.inBuilding ? floor : nil)
            }
        default: break
        }
        if let done {
            done.apply(store: store)
            Haptics.success()
            messages[index].text += "\n✓ " + done.title
        }
    }

    /// Прочитать ответ вслух встроенным голосом iPhone (бесплатно, без сети).
    func speak(_ text: String) {
        let clean = text.replacingOccurrences(of: #"[*#_`>|✓]"#, with: "", options: .regularExpression)
        guard !clean.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        voice.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(AppLanguage.isRussian ? "ru" : "en") }
            .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: AppLanguage.isRussian ? "ru-RU" : "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        voice.speak(utterance)
    }

    func stopSpeaking() { voice.stopSpeaking(at: .immediate) }

    /// Глобальное состояние для контекста ответа: кредиты, план, сметы в работе.
    private func globalState() -> String {
        var parts: [String] = []
        if let me = BillingCenter.shared.me {
            parts.append("кредитов на балансе: \(me.credits)")
            if let plan = me.plan { parts.append("план «\(plan.id)» до \(plan.until)") }
        }
        for job in DocEstimateCenter.shared.running {
            if let error = job.error {
                parts.append("смета «\(job.title)» — ошибка: \(error)")
            } else {
                parts.append("смета «\(job.title)» в работе: \(job.stageTitle), \(Int(job.progress * 100))%")
            }
        }
        return parts.isEmpty ? "активных задач нет" : parts.joined(separator: "; ")
    }

    func ask(_ text: String, image: UIImage? = nil) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || image != nil, !isThinking else { return }
        if clean.lowercased().contains("покажи, что где") || clean.lowercased().contains("экскурс") {
            isOpen = false
            startTour()
            return
        }
        messages.append(HelperMessage(role: .user, text: clean, image: image))
        guard let engine = store?.helperEngine else {
            messages.append(HelperMessage(role: .helper, text: "Помощник пока не подключён к серверу. Калькуляторы, сметы и замеры работают и без него."))
            return
        }
        isThinking = true
        defer { isThinking = false }
        // The conversation must start with the user; the last 12 turns are enough for context and keep it cheap.
        var history = Array(messages.suffix(12))
        while history.first?.role == .helper { history.removeFirst() }
        let turns = history.map { ClaudeTurn(role: $0.role == .user ? .user : .assistant, text: $0.text.isEmpty ? "Посмотри фото." : $0.text, image: $0.image) }
        messages.append(HelperMessage(role: .helper, text: ""))
        let index = messages.count - 1
        do {
            for try await chunk in engine.stream(system: systemPrompt, turns: turns, maxTokens: 900) { messages[index].text += chunk }
            if messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ClaudeError.emptyAnswer }
        } catch {
            // Fix it ourselves first: one quiet retry without streaming.
            do {
                messages[index].text = try await engine.complete(system: systemPrompt, turns: turns, maxTokens: 900)
                report(error, action: "Вопрос помощнику", autoFixed: true)
            } catch {
                messages[index].text = apology(for: error, action: "Ответ помощника")
                report(error, action: "Вопрос помощнику", autoFixed: false)
                return
            }
        }
        perform(in: index)
        if speaks { speak(messages[index].text) }
    }

    // MARK: Errors: apology for the user, report for the developers

    /// Call from any `catch`: shows a short apology with what to do next and sends a report.
    nonisolated func failed(_ error: Error, action: String? = nil) {
        let description = error.localizedDescription
        // Ошибки сервера и ИИ уже говорят, что случилось и что делать; «не хватает кредитов» — с кнопкой «Пополнить».
        let topUp = (error as? ClaudeError)?.needsTopUp ?? false
        let explained = error is ClaudeError || error is DocEstimateError
        Task { @MainActor in self.handleFailure(description: description, action: action, topUp: topUp, explained: explained) }
    }

    private func handleFailure(description: String, action: String?, topUp: Bool = false, explained: Bool = false) {
        if description.lowercased().contains("отмен") || description.lowercased().contains("cancel") { return }
        // Кончились кредиты — в сообщении сразу кнопка «Пополнить», а не только текст «зайдите в Профиль…».
        let lower = description.lowercased()
        needsTopUp = topUp || (lower.contains("кредит") && (lower.contains("недостаточно") || lower.contains("пополните")))
        let text = apology(description: description, action: action, explained: explained || needsTopUp)
        notice = text
        messages.append(HelperMessage(role: .helper, text: text))
        send(description: description, action: action, autoFixed: false)
    }

    private func report(_ error: Error, action: String, autoFixed: Bool) {
        send(description: error.localizedDescription, action: action, autoFixed: autoFixed)
    }

    private func apology(for error: Error, action: String) -> String {
        apology(description: error.localizedDescription, action: action, explained: error is ClaudeError)
    }

    /// Шаблон «что случилось → что сделать»; кнопку («Пополнить» или «Написать в поддержку») показывает плашка.
    private func apology(description: String, action: String?, explained: Bool = false) -> String {
        let what = action.map { String(format: "%@: не получилось.".tr, $0.tr) } ?? "Что‑то пошло не так.".tr
        // Текст сервера или ИИ уже объясняет, что делать, — показываем его, а не общий совет.
        if explained, !description.isEmpty { return what + " " + description }
        let lower = description.lowercased()
        let advice: String
        if lower.contains("интернет") || lower.contains("offline") || lower.contains("connection") || lower.contains("сеть") || lower.contains("timed out") || lower.contains("время ожидания") {
            advice = "Похоже, пропал интернет. Проверьте связь и нажмите ещё раз — всё, что вы ввели, сохранилось.".tr
        } else if lower.contains("лимит") || lower.contains("429") {
            advice = "Сегодняшний лимит ИИ закончился. Калькуляторы и сметы работают как обычно, а ИИ снова будет доступен завтра.".tr
        } else if lower.contains("камер") || lower.contains("доступ") || lower.contains("разреш") {
            advice = String(format: "Нужно разрешение. Откройте Настройки → %@ и включите доступ, затем вернитесь сюда.".tr, Brand.name)
        } else {
            advice = "Попробуйте ещё раз через минуту. Если повторится — мы уже получили отчёт и исправим это.".tr
        }
        return what + " " + advice
    }

    private func send(description: String, action: String?, autoFixed: Bool) {
        // The same error from the same screen at most once in 10 minutes.
        let key = screen + "|" + description
        if let last = lastReports[key], Date().timeIntervalSince(last) < 600 { return }
        lastReports[key] = Date()
        guard let base = AIServerConfig.marketURL else { return }
        var request = URLRequest(url: base.appendingPathComponent("v1/report"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["screen": screen, "action": action ?? "", "error": String(description.prefix(600)),
                                   "autoFixed": autoFixed, "appVersion": Brand.appVersion, "device": UIDevice.current.model]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    // MARK: Tour

    struct TourStep { let tab: Int?; let icon: String; let title: String; let text: String }
    let tour: [TourStep] = [
        TourStep(tab: 0, icon: "house.fill", title: "Главная", text: "Самое нужное в одном месте: дизайн по фото, AR‑рулетка, счёт по фото и быстрые калькуляторы."),
        TourStep(tab: 1, icon: "function", title: "Смета", text: "Калькуляторы материалов и полная смета объекта по рыночным ценам вашего города — с вилкой «дёшево — дорого»."),
        TourStep(tab: 2, icon: "cube.transparent.fill", title: "Дизайн", text: "Сканируйте любое помещение — комнату, гараж, магазин. Получите план, стиль, визуализацию и чертежи."),
        TourStep(tab: 3, icon: "folder.fill", title: "Проект", text: "Ваши объекты: этапы, бюджет план/факт, задачи, фото и журнал решений."),
        TourStep(tab: 4, icon: "person.crop.circle", title: "Профиль", text: "Город для цен, настройки и сведения о приложении."),
        TourStep(tab: nil, icon: "waveform", title: "Я всегда рядом", text: "Шар внизу по центру — голосовой помощник. Нажмите и скажите, что сделать, или удерживайте, чтобы написать в чат."),
    ]

    func offerTour() { tourStep = -1 }
    func startTour() { tourStep = 0; applyTourTab() }
    func nextTourStep() {
        guard let step = tourStep else { return }
        if step + 1 < tour.count { tourStep = step + 1; applyTourTab() } else { tourStep = nil }
    }
    func endTour() { tourStep = nil }
    private func applyTourTab() {
        if let step = tourStep, step >= 0, let tab = tour[step].tab { store?.tab = tab }
    }
}

extension View {
    /// Tells the helper which screen is open (and its data), so answers are about it.
    func helperScreen(_ title: String, details: String = "") -> some View {
        onAppear { HelperCenter.shared.setScreen(title, details: details) }
    }
}

// MARK: - Views

/// Круглая кнопка помощника (RootView её больше не ставит — помощник теперь шар в панели вкладок; тип оставлен).
struct HelperButton: View {
    @ObservedObject var helper = HelperCenter.shared
    var body: some View {
        Button { Haptics.tap(); helper.isOpen = true } label: {
            VoiceOrb(size: 54)
                .frame(width: 60, height: 60)
                .contentShape(Circle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel("ИИ‑помощник")
    }
}

/// Apology after an error; tap to open the helper.
struct HelperNoticeBanner: View {
    @ObservedObject var helper = HelperCenter.shared
    @State private var showBilling = false
    @State private var showSupport = false
    var body: some View {
        // Окна — снаружи плашки: она исчезает при нажатии, а окно должно остаться.
        ZStack { banner }
            .sheet(isPresented: $showBilling) { NavigationStack { BillingView() } }
            .sheet(isPresented: $showSupport) { NavigationStack { SupportView(presetTopic: "broken", presetFeature: nil) } }
    }

    @ViewBuilder private var banner: some View {
        if let notice = helper.notice {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(helper.needsTopUp ? "creditcard.fill" : "sparkles", palette: helper.needsTopUp ? .amber : .violet, size: 38)
                VStack(alignment: .leading, spacing: 10) {
                    Text(notice).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if helper.needsTopUp {
                        Button { helper.notice = nil; showBilling = true } label: {
                            Label("Пополнить баланс", systemImage: "plus.circle.fill").font(.footnote.weight(.bold))
                                .padding(.horizontal, 14).padding(.vertical, 9).foregroundStyle(Theme.onAccent)
                                .background(Theme.accentGradient, in: Capsule())
                        }
                        .buttonStyle(.pressScale)
                    } else {
                        Button { helper.notice = nil; showSupport = true } label: {
                            Label("Написать в поддержку", systemImage: "bubble.left.and.bubble.right.fill").font(.footnote.weight(.bold))
                                .padding(.horizontal, 14).padding(.vertical, 9).foregroundStyle(Theme.accent)
                                .background(Theme.accentTint, in: Capsule())
                        }
                        .buttonStyle(.pressScale)
                    }
                }
                Spacer(minLength: 0)
                Button { helper.notice = nil } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        .frame(width: 26, height: 26).background(Theme.panelRaised, in: Circle()).tapArea(9)
                }
                .accessibilityLabel("Скрыть")
            }
            .padding(14)
            .glassCard(radius: 22)
            .padding(.horizontal, 14)
            .onTapGesture { helper.notice = nil; if !helper.needsTopUp { helper.isOpen = true } }
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: notice) { try? await Task.sleep(for: .seconds(9)); if helper.notice == notice { withAnimation { helper.notice = nil } } }
        }
    }
}

/// The helper chat: suggestions for this screen, photo, streaming answers.
struct HelperChatView: View {
    @ObservedObject var helper = HelperCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @FocusState private var focused: Bool
    @StateObject private var listener = VoiceCommandRecognizer()

    /// Голос → текст → вопрос; ответ прочитается вслух.
    private func finishListening() {
        listener.stop()
        let question = listener.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        text = ""
        helper.speaks = true
        Task { await helper.ask(question) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if helper.messages.isEmpty { welcome }
                        ForEach(helper.messages) { message in
                            bubble(message).id(message.id)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if helper.isThinking && helper.messages.last?.text.isEmpty == true { thinking }
                        if !helper.isThinking { suggestionChips }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(16)
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: helper.messages.count)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: helper.messages.last?.text) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            .background { chatBackground }
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle("ИИ‑помощник").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() }.fontWeight(.semibold) }
                if !helper.messages.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { Button("Очистить") { helper.messages.removeAll() }.disabled(helper.isThinking) }
                }
                ToolbarItem(placement: .principal) {
                    Button { Haptics.selection(); helper.speaks.toggle(); if !helper.speaks { helper.stopSpeaking() } } label: {
                        Label(helper.speaks ? "Ответ вслух" : "Без звука", systemImage: helper.speaks ? "speaker.wave.2.fill" : "speaker.slash")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(helper.speaks ? Theme.assistant : Theme.muted)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(helper.speaks ? Theme.assistantTint : Theme.panelRaised, in: Capsule())
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            }
            .onChange(of: listener.text) { _, spoken in if listener.listening { text = spoken } }
            .onChange(of: listener.listening) { was, now in if was && !now && !text.isEmpty { finishListening() } }
            .onDisappear { listener.stop(); helper.stopSpeaking() }
            .onChange(of: photo) { _, item in
                Task { if let data = try? await item?.loadTransferable(type: Data.self) { image = UIImage(data: data) } }
            }
        }
        .tint(Theme.accent)
    }

    private var chatBackground: some View {
        LinearGradient(colors: [Theme.background, Theme.assistantTint.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoiceOrb(size: 56)
                .frame(width: 64, height: 64)
            Text("Чем помочь?").font(.system(size: 30, weight: .heavy)).tracking(-0.9).foregroundStyle(Theme.ink)
            Text("Отвечу про нормы и расход материалов, разберу смету или фото, подскажу, где что в приложении. Сейчас открыто: «\(helper.screen)».")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.bottom, 6)
        .appearStagger(index: 0)
    }

    private var thinking: some View {
        HStack(spacing: 10) {
            VoiceOrb(size: 26, listening: true, level: 0.4).frame(width: 30, height: 30)
            Text("Думаю…").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
        }
    }

    private var suggestionChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(helper.suggestions, id: \.self) { question in
                Button { Haptics.tap(); Task { await helper.ask(question) } } label: {
                    Text(question).font(.subheadline.weight(.medium)).foregroundStyle(Theme.assistant).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Theme.assistantTint, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.assistant.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.pressScale)
            }
            Button { helper.isOpen = false; helper.startTour() } label: {
                Label("Показать, что где в приложении", systemImage: "map").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.pressScale)
        }
        .padding(.top, 4)
    }

    private func bubble(_ message: HelperMessage) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.role == .user { Spacer(minLength: 48) }
            if message.role == .helper {
                VoiceOrb(size: 24).frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let image = message.image {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 190, height: 136)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if !message.text.isEmpty {
                    Text(LocalizedStringKey(message.text)).font(.subheadline)
                        .foregroundStyle(message.role == .user ? Color.white : Theme.ink)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(message.role == .user ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panel),
                        in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: message.role == .user ? 20 : 6,
                                                   bottomTrailingRadius: message.role == .user ? 6 : 20, topTrailingRadius: 20, style: .continuous))
            .shadow(color: message.role == .user ? Theme.accent.opacity(0.22) : Theme.cardShadow, radius: 10, y: 4)
            if message.role == .helper { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if let image {
                HStack {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("Фото прикреплено").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { self.image = nil; photo = nil } label: { Image(systemName: "xmark.circle.fill").accessibilityLabel("Очистить").foregroundStyle(Theme.muted).tapArea(14) }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Image(systemName: "photo").font(.headline).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 42, height: 42).background(Theme.panelRaised, in: Circle())
                }
                .accessibilityLabel("Прикрепить фото")
                TextField(listener.listening ? "Говорите…" : "Спросите или скажите что угодно…", text: $text, axis: .vertical)
                    .lineLimit(1...4).focused($focused)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .fieldSurface(21, focused: focused)
                if text.trimmingCharacters(in: .whitespaces).isEmpty && image == nil {
                    micButton
                } else {
                    Button {
                        let question = text; let picture = image
                        text = ""; image = nil; photo = nil
                        Task { await helper.ask(question, image: picture) }
                    } label: {
                        Image(systemName: "arrow.up").font(.headline).foregroundStyle(Theme.onAccent)
                            .frame(width: 42, height: 42).background(Theme.accentGradient, in: Circle())
                            .shadow(color: Theme.accent.opacity(0.3), radius: 8, y: 4)
                    }
                    .disabled(helper.isThinking)
                    .accessibilityLabel("Отправить")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                .ignoresSafeArea()
        }
    }

    private var micButton: some View {
        Button {
            Haptics.tap()
            if listener.listening { finishListening() } else { helper.stopSpeaking(); Task { await listener.start() } }
        } label: {
            Image(systemName: listener.listening ? "stop.fill" : "mic.fill").font(.headline)
                .foregroundStyle(Color.white)
                .frame(width: 42, height: 42)
                .background(listener.listening
                            ? AnyShapeStyle(Theme.danger)
                            : AnyShapeStyle(LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet], startPoint: .topLeading, endPoint: .bottomTrailing)),
                            in: Circle())
                .symbolEffect(.pulse, isActive: listener.listening)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(listener.listening ? "Закончить и спросить" : "Спросить голосом")
    }
}

/// Экскурсия — подсказки «коуч‑марки»: затемнение с вырезом над разделом в панели вкладок, белая подсказка со стрелкой,
/// «1 из 6», «Пропустить» и «Далее».
struct HelperTourOverlay: View {
    @ObservedObject var helper = HelperCenter.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private struct Spot { let center: CGPoint; let radius: CGFloat }

    var body: some View {
        if let step = helper.tourStep {
            GeometryReader { geo in
                let spot = spotlight(step: step, in: geo.size)
                ZStack(alignment: .bottom) {
                    scrim(spot)
                    if let spot { ring(spot) }
                    tip(step: step, spot: spot, size: geo.size)
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: step)
            }
            .ignoresSafeArea()
            .tint(Theme.accent)
            .transition(.opacity)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true } } }
        }
    }

    /// Где вырез: над вкладкой в плавающей панели (Главная, Смета, [шар], Дизайн, Проект). Профиль и iPad — без выреза.
    private func spotlight(step: Int, in size: CGSize) -> Spot? {
        guard step >= 0, step < helper.tour.count, sizeClass != .regular else { return nil }
        let slot: Int
        switch helper.tour[step].tab {
        case 0: slot = 0
        case 1: slot = 1
        case 2: slot = 3
        case 3: slot = 4
        case nil: slot = 2
        default: return nil
        }
        let width = size.width - FloatingTabBar.sideMargin * 2
        let x = FloatingTabBar.sideMargin + width * (CGFloat(slot) + 0.5) / 5
        let barTop = size.height - FloatingTabBar.bottomPadding - FloatingTabBar.height
        if slot == 2 { return Spot(center: CGPoint(x: x, y: barTop - FloatingTabBar.orbLift + FloatingTabBar.orbSize / 2), radius: 44) }
        return Spot(center: CGPoint(x: x, y: barTop + FloatingTabBar.height / 2), radius: 36)
    }

    private func scrim(_ spot: Spot?) -> some View {
        Rectangle()
            .fill(Color.black.opacity(0.45))
            .mask {
                ZStack {
                    Rectangle()
                    if let spot {
                        Circle()
                            .frame(width: spot.radius * 2, height: spot.radius * 2)
                            .position(spot.center)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }
            .contentShape(Rectangle())
            .onTapGesture {}
    }

    private func ring(_ spot: Spot) -> some View {
        ZStack {
            Circle().strokeBorder(Color.white, lineWidth: 3)
                .shadow(color: Theme.mint.opacity(0.7), radius: 14)
            Circle().strokeBorder(Theme.mint.opacity(pulse ? 0 : 0.6), lineWidth: 2)
                .scaleEffect(pulse ? 1.35 : 1)
        }
        .frame(width: spot.radius * 2, height: spot.radius * 2)
        .position(spot.center)
        .allowsHitTesting(false)
    }

    private func tip(step: Int, spot: Spot?, size: CGSize) -> some View {
        let bottom: CGFloat = spot.map { size.height - ($0.center.y - $0.radius) + 18 } ?? (FloatingTabBar.bottomPadding + FloatingTabBar.height + 40)
        let arrowX: CGFloat = spot.map { min(max($0.center.x - size.width / 2, -size.width / 2 + 56), size.width / 2 - 56) } ?? 0
        return tipCard(step: step)
            .padding(20)
            .frame(maxWidth: 520, alignment: .leading)
            .background(alignment: .bottom) {
                if spot != nil {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.panel)
                        .frame(width: 22, height: 22)
                        .rotationEffect(.degrees(45))
                        .offset(x: arrowX, y: 9)
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
            .padding(.horizontal, 16)
            .padding(.bottom, bottom)
            .frame(maxWidth: .infinity)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ViewBuilder private func tipCard(step: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if step < 0 {
                HStack(spacing: 12) {
                    GradientIconTile("map.fill", palette: .green, size: 44)
                    Text("Показать, что где?").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                }
                Text("Короткая экскурсия по разделам — меньше минуты. Её можно включить позже в профиле или спросить у помощника.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Spacer()
                    Button("Не сейчас") { helper.endTour() }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Button { Haptics.tap(); helper.startTour() } label: { accentCapsule("Показать") }.buttonStyle(.pressScale)
                }
            } else {
                let item = helper.tour[step]
                HStack(spacing: 12) {
                    GradientIconTile(item.icon, palette: IconPalette.cycle(step), size: 44)
                        .symbolEffect(.bounce, value: step)
                    Text(item.title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    Text("\(step + 1) из \(helper.tour.count)")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.panelRaised, in: Capsule())
                }
                Text(item.text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    dots(step)
                    Spacer()
                    Button("Пропустить") { helper.endTour() }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Button { Haptics.selection(); helper.nextTourStep() } label: {
                        accentCapsule(step + 1 < helper.tour.count ? "Далее" : "Понятно")
                    }
                    .buttonStyle(.pressScale)
                }
            }
        }
    }

    private func dots(_ step: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<helper.tour.count, id: \.self) { index in
                Capsule()
                    .fill(index == step ? Theme.accent : Theme.faint.opacity(0.4))
                    .frame(width: index == step ? 20 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35), value: step)
        .accessibilityHidden(true)
    }

    private func accentCapsule(_ title: String) -> some View {
        Text(title.tr)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background(Theme.accentGradient, in: Capsule())
            .shadow(color: Theme.accent.opacity(0.3), radius: 10, y: 5)
    }
}
