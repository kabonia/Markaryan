import SwiftUI
import PhotosUI

// MARK: - «Помощь и видеоуроки» и «Написать нам»
// Одна страница помощи: поиск, вопрос Нике, видеоуроки, инструкции, частые вопросы (ответ раскрывается на месте, под ним — кнопка,
// которая сразу открывает нужное) и ваши обращения. Внизу всегда «Написать оператору» — живой человек. Слова вопросов —
// Core/HelpContent.swift, инструкции — HelpGuides.swift, обращения — Core/Support.swift.

/// «Помощь». С темой (пришли из ошибки — «Сообщить о проблеме») — сразу форма обращения.
struct SupportView: View {
    var presetTopic: String? = nil
    var presetFeature: String? = nil

    var body: some View {
        if let presetTopic {
            SupportComposeView(topic: presetTopic, feature: presetFeature)
        } else {
            HelpScreen()
        }
    }
}

private struct HelpScreen: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    /// Вопрос Нике ("" — просто открыть чат).
    @State private var ask: String?
    @State private var lesson: ShowcaseItem?
    @State private var opened: String?
    @State private var allGuides = false
    @State private var scanHelp = false
    @State private var greeting = false
    @State private var overview = false
    @State private var hintsBack = false

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var searching: Bool { !needle.isEmpty }

    private func hit(_ texts: [String]) -> Bool {
        guard searching else { return true }
        let text = texts.flatMap { [$0, $0.tr] }.joined(separator: " ").lowercased()
        return needle.split(separator: " ").allSatisfy { text.contains($0) }
    }

    private var lessons: [ShowcaseItem] {
        HelpGuide.lessonIDs.compactMap { id in ShowcaseItem.all.first { $0.id == id } }.filter { hit([$0.name, $0.why]) }
    }
    private var guides: [HelpGuide] { HelpGuide.all.filter { hit([$0.title, $0.item?.name ?? "", $0.item?.why ?? ""]) } }
    private var questions: [HelpContent.Question] { HelpContent.find(query) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HelpSearchField(text: $query, prompt: "Смета, скан, кредиты…")
                    if !searching {
                        nika
                        troubles(reader)
                    }
                    found
                    if !searching {
                        around
                        SupportTicketsCard()
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .readableWidth(720)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: "Написать оператору", icon: "bubble.left.fill") { open(.support) }
            Text(HelpContent.operatorHours.tr).font(.footnote).foregroundStyle(Theme.muted)
        }
        .pageTitle(Text("Помощь"))
        .helperScreen("Помощь")
        .featureIntro(.support)
        .refreshable { await support.refresh() }
        .task { await support.refresh() }
        .navigationDestination(item: $ask) { question in SupportAssistantChat(question: question.isEmpty ? nil : question) }
        .modifier(HelpLessonCover(lesson: $lesson))
        .sheet(isPresented: $scanHelp) { ScanGuideHelpSheet(kind: .room, hasLiDAR: RoomScanView.lidarAvailable) }
        .sheet(isPresented: $overview) { FeatureIntroSheet(intro: .home) }
        .fullScreenCover(isPresented: $greeting) { MaketOnboardingView(again: true) { greeting = false }.environmentObject(store) }
    }

    // MARK: Нике

    private var nika: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "sparkles", title: "Спросить Нику", detail: "ответит сразу", clip: "nika") { ask = "" }
            Text(verbatim: NikaPayText.footer(billing.me?.questions)).font(.footnote).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
        }
    }

    /// Четыре частые беды — сразу к ответу ниже, а не в форму.
    private func troubles(_ reader: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Что‑то не так?")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isBig ? 1 : 2), spacing: 10) {
                trouble("refund", "creditcard", "Списались кредиты", reader)
                trouble("scan", "viewfinder", "Не работает скан", reader)
                trouble("price", "tag", "Что сколько стоит", reader)
                trouble("access", "person.2", "Доступ мастеру", reader)
            }
        }
    }

    private func trouble(_ id: String, _ symbol: String, _ title: String, _ reader: ScrollViewProxy) -> some View {
        Button {
            Haptics.tap()
            withAnimation(.snappy) { opened = id; reader.scrollTo("faq-" + id, anchor: .top) }
        } label: {
            Label(title.tr, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .softCard(radius: 14)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    // MARK: Уроки, инструкции, вопросы

    @ViewBuilder private var found: some View {
        if lessons.isEmpty, guides.isEmpty, questions.isEmpty {
            MaketEmptyState(symbol: "magnifyingglass", title: "Ничего не нашлось", text: "Спросите своими словами — Ника ответит сразу.",
                            button: "Спросить Нику", icon: "sparkles") { ask = query }
        }
        if !lessons.isEmpty { videos }
        if !guides.isEmpty { guideList }
        if !questions.isEmpty { faq }
    }

    private var videos: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Видеоуроки")
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(lessons) { item in
                        Button { Haptics.tap(); lesson = item } label: { HelpLessonCard(item: item) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                            .accessibilityLabel(Text(String(format: "Видеоурок: %@".tr, item.name.tr)))
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -20)
        }
    }

    /// Первые пять; остальные — по кнопке, чтобы до частых вопросов не листать.
    private var guideList: some View {
        let short = !allGuides && !searching && guides.count > 6
        let shown = short ? Array(guides.prefix(5)) : guides
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Инструкции")
            MaketActionGroup {
                ForEach(shown) { guide in guideRow(guide, last: guide.id == shown.last?.id) }
            }
            if short { MaketLink(String(format: "Ещё инструкции: %lld".tr, guides.count - shown.count), chevron: false) { withAnimation(.snappy) { allGuides = true } } }
        }
    }

    /// «Как снять комнату» — живой гид по съёмке, тот же, что перед сканом; остальное — шаги.
    @ViewBuilder private func guideRow(_ guide: HelpGuide, last: Bool) -> some View {
        if guide.id == "room" {
            MaketActionRow(symbol: "viewfinder", title: guide.title, separator: !last, clip: guide.clip) { scanHelp = true }
        } else {
            NavigationLink { HelpGuideView(guide: guide) } label: {
                MaketActionRowLabel(symbol: "list.number", title: guide.title, separator: !last, clip: guide.clip)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private var faq: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Частые вопросы")
            VStack(spacing: 0) {
                ForEach(questions) { question in
                    HelpAnswerRow(question: question, open: opened == question.id, last: question.id == questions.last?.id,
                                  toggle: { withAnimation(.snappy) { opened = opened == question.id ? nil : question.id } },
                                  follow: { follow($0) })
                        .id("faq-" + question.id)
                }
            }
            .padding(.horizontal, 14).softCard(radius: 22)
        }
    }

    private func follow(_ place: HelpContent.Place) {
        switch place {
        case .scanHelp: scanHelp = true
        case .history: open(.creditsHistory)
        case .credits: open(.credits)
        case .access: open(.invite)
        case .city: open(.city)
        case .nika: open(.nikaSettings)
        case .data: open(.privacy)
        case .notifications: open(.notifications)
        }
    }

    // MARK: Освоиться

    private var around: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Освоиться")
            MaketActionGroup {
                MaketActionRow(symbol: "map", title: "Что где находится", detail: "покажем по вкладкам за минуту", separator: true, clip: "tour") { HelperCenter.shared.startTour() }
                MaketActionRow(symbol: "square.grid.2x2", title: "Как всё устроено", detail: "пять вкладок и что в них", separator: true) { overview = true }
                PlaceRow(.allFunctions, "list.bullet", "Все функции", "с ценами и роликами")
                PlaceRow(.clips(), "play.rectangle", "Смотреть все ролики", "подряд, без звука")
                MaketActionRow(symbol: "hand.wave", title: "Знакомство ещё раз", detail: "ролик и с чего начать", separator: true) { greeting = true }
                MaketActionRow(symbol: "lightbulb", title: "Показать подсказки заново", detail: hintsBack ? "готово — подсказки снова появятся" : "закрытые подсказки вернутся на экраны",
                               chevron: false) {
                    MaketHintStore.resetAll()
                    FeatureIntro.resetAll()
                    Haptics.success()
                    withAnimation(.snappy) { hintsBack = true }
                }
            }
        }
    }
}

/// Поле поиска «Помощи».
private struct HelpSearchField: View {
    @Binding var text: String
    /// Русский ключ.
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(prompt.tr, text: $text).submitLabel(.search).foregroundStyle(Theme.ink)
            if !text.isEmpty {
                Button { withAnimation(.snappy) { text = "" } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).tapArea(12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        .softCard(radius: 14)
    }
}

/// Вопрос строкой; касание раскрывает ответ здесь же, под ним — кнопка в нужное место.
private struct HelpAnswerRow: View {
    let question: HelpContent.Question
    let open: Bool
    let last: Bool
    let toggle: () -> Void
    let follow: (HelpContent.Place) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.selection(); toggle() } label: {
                HStack(spacing: 12) {
                    Text(question.title.tr).font(.headline).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                }
                .padding(.vertical, 12).frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(open ? "Развёрнуто" : "Свёрнуто"))
            if open {
                VStack(alignment: .leading, spacing: 12) {
                    Text(question.answer.tr).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    if let place = question.place, let title = question.button {
                        MaketButton(title: title, icon: "arrow.right", primary: false) { follow(place) }
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }
}

// MARK: - Мои обращения

/// Обращения списком: номер, тема, последняя фраза и чем кончилось. Обращений нет — ничего не занимает.
struct SupportTicketsCard: View {
    @ObservedObject private var support = SupportCenter.shared

    var body: some View {
        if !support.tickets.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Мои обращения")
                VStack(spacing: 0) {
                    ForEach(support.tickets) { ticket in
                        PlaceLink(place: .ticket(ticket.id)) { SupportTicketRow(ticket: ticket, unread: support.isUnread(ticket), last: ticket.id == support.tickets.last?.id) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .padding(.horizontal, 14).softCard(radius: 22)
            }
        }
    }
}

/// «Мои обращения» отдельной страницей — из чата, который открыт листом.
struct SupportTicketsView: View {
    @ObservedObject private var support = SupportCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if support.tickets.isEmpty {
                    if support.loading {
                        SkeletonBlock(height: 120, radius: Theme.Radius.card).accessibilityLabel(Text("Загрузка"))
                    } else {
                        MaketEmptyState(symbol: "tray", title: "Обращений пока нет", text: "Напишете оператору — переписка будет здесь.")
                    }
                }
                SupportTicketsCard()
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Мои обращения"))
        .refreshable { await support.refresh() }
        .task { await support.refresh() }
    }
}

private struct SupportTicketRow: View {
    let ticket: SupportTicket
    let unread: Bool
    let last: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "№\(ticket.number) · \(ticket.topicTitle.tr)").font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: ticket.messages.last?.text ?? "").font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            if unread { MaketTag("новый ответ", kind: .action) } else { StatusTag(ticket.statusTitle, kind: ticket.status == "answered" ? .success : .neutral) }
        }
        .padding(.vertical, 12).frame(minHeight: 64)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }
}

/// «Помощник поддержки» листом поверх приложения (RootView: `.sheet(isPresented: $helper.isOpen)`), со своим NavigationStack.
struct SupportAssistantView: View {
    var body: some View {
        NavigationStack { SupportAssistantChat(showsDone: true) }
            .tint(Theme.accent)
    }
}

/// Чат «Помощника поддержки»: ИИ отвечает сразу; «Позвать оператора» — обращение с темой по смыслу, последним вопросом
/// и короткой перепиской; после отправки открывается само обращение. Без своего NavigationStack: в «Поддержке» и «Помощи»
/// открывается переходом, поверх приложения — листом SupportAssistantView. Флаги `SupportCenter.openOperator`
/// (`SupportCenter.callOperator(note:)`, его же зовёт голосовой помощник на «позови оператора») сразу открывает обращение.
struct SupportAssistantChat: View {
    private let showsDone: Bool
    private let question: String?
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SupportOperatorDraft?
    @State private var sentTicket: String?
    @State private var openTicket: String?
    @State private var showTickets = false
    @State private var asked = false

    init(showsDone: Bool = false, question: String? = nil) {
        self.showsDone = showsDone
        self.question = question
    }

    var body: some View {
        HelperChatContent { callOperator() }
            .pageTitle(Text("Ника · поддержка"))
            .windowBar(shown: showsDone) { dismiss() }
            .hidesFloatingTabBar()
            .toolbar {
                // «Позвать оператора» — подписанной кнопкой на виду над полем ввода (HelperChatContent), а не пунктом в «…»;
                // здесь — только второстепенное, под подписанным «Ещё».
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .sheet(item: $draft, onDismiss: { showSentTicket() }) { draft in
                NavigationStack { SupportComposeView(draft: draft) { ticket in sentTicket = ticket.id } }
            }
            .navigationDestination(item: $openTicket) { id in SupportTicketView(ticketID: id) }
            .navigationDestination(isPresented: $showTickets) { SupportTicketsView() }
            .onAppear {
                helper.chatScreens += 1
                if let question, !asked {
                    asked = true
                    Task { await helper.ask(question) }
                }
                // Позвали оператора, пока чата не было на экране (голосом): обращение — когда лист чата уже открылся.
                if support.openOperator {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        takeOperatorRequest()
                    }
                }
            }
            .onDisappear { helper.chatScreens = max(0, helper.chatScreens - 1) }
            .onChange(of: support.openOperator) { _, on in if on { takeOperatorRequest() } }
            .onChange(of: helper.closeRequest) { _, _ in dismiss() }
            .onChange(of: helper.speaks) { _, on in if !on { helper.stopSpeaking() } }
    }

    private var menu: some View {
        Menu {
            Toggle(isOn: $helper.speaks) { Label("Ответ вслух", systemImage: "speaker.wave.2.fill") }
            if showsDone {
                Button { showTickets = true } label: { Label("Мои обращения", systemImage: "tray.full") }
            }
            if !helper.messages.isEmpty {
                Button(role: .destructive) { helper.clearMessages() } label: {
                    Label("Очистить переписку", systemImage: "trash")
                }
                .disabled(helper.isThinking)
            }
        } label: {
            MaketMoreLabel()
        }
        .accessibilityLabel(Text("Ещё"))
    }

    /// Флаг «позвать оператора» (голосом или из ответа помощника) — открыть обращение один раз.
    private func takeOperatorRequest() {
        guard support.openOperator else { return }
        support.openOperator = false
        callOperator()
    }

    /// «Позвать оператора»: черновик обращения из переписки — человек проверяет и отправляет.
    private func callOperator() {
        guard draft == nil else { return }
        helper.stopSpeaking()
        support.error = nil
        draft = support.operatorDraft()
    }

    /// Лист обращения закрылся после отправки — показываем само обращение (ответ оператора придёт туда).
    private func showSentTicket() {
        guard let id = sentTicket else { return }
        sentTicket = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            openTicket = id
        }
    }
}

// MARK: - «Написать нам»

/// Обращение к оператору: что случилось, снимок экрана, как связаться. Отправили — на этом же месте открывается переписка.
/// `sheet` — листом (чат, ошибка, «На что ушли»): своя «Отмена». Окном «Профиля» — без неё: написанное сохраняется само и ждёт.
struct SupportComposeView: View {
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var topic: String
    @State private var feature: String?
    @State private var text: String
    @AppStorage(SupportDraft.contactKey) private var contact = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var sending = false
    @State private var sent: String?
    @State private var confirmDiscard = false
    @State private var copied = false
    /// Текст и снимок, с которыми форма открылась (черновик из помощника), и экран для оператора.
    private let initialText: String
    private let initialPhoto: UIImage?
    private let screen: String?
    private let fromAssistant: Bool
    private let sheet: Bool
    private let onSent: ((SupportTicket) -> Void)?

    init(topic: String, feature: String?, text: String = "", photo: UIImage? = nil, screen: String? = nil,
         fromAssistant: Bool = false, sheet: Bool = true, onSent: ((SupportTicket) -> Void)? = nil) {
        let kept = sheet ? nil : SupportDraft.read()
        _topic = State(initialValue: kept?.topic ?? topic)
        _feature = State(initialValue: kept?.feature ?? feature)
        _text = State(initialValue: kept?.text ?? text)
        _photo = State(initialValue: photo)
        initialText = text
        initialPhoto = photo
        self.screen = screen
        self.fromAssistant = fromAssistant
        self.sheet = sheet
        self.onSent = onSent
    }

    /// Черновик из чата с Никой: тема, функция, вопрос с перепиской, снимок и экран.
    init(draft: SupportOperatorDraft, onSent: ((SupportTicket) -> Void)? = nil) {
        self.init(topic: draft.topic, feature: draft.feature, text: draft.text, photo: draft.photo, screen: draft.screen,
                  fromAssistant: true, onSent: onSent)
    }

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { typed.count >= 3 }

    /// Написано или изменено что‑то — «Отмена» и смахивание листа не теряют черновик молча.
    private var hasDraft: Bool { sent == nil && ((!typed.isEmpty && text != initialText) || photo !== initialPhoto) }

    var body: some View {
        if let sent {
            SupportTicketView(ticketID: sent)
                .windowBar(shown: sheet) { dismiss() }
        } else {
            form
        }
    }

    private var form: some View {
        MaketForm {
            Section {
                choice("Тема", value: SupportCenter.topics.first { $0.key == topic }?.title ?? "") {
                    Picker("Тема", selection: $topic) {
                        ForEach(SupportCenter.topics, id: \.key) { t in Text(t.title.tr).tag(t.key) }
                    }
                }
                choice("Функция", value: feature ?? "Не выбрана") {
                    Picker("Функция", selection: $feature) {
                        Text("Не выбрана").tag(String?.none)
                        ForEach(featureChoices, id: \.self) { Text($0.tr).tag(String?.some($0)) }
                    }
                }
                TextField("Опишите: что делали, что ожидали и что получилось", text: $text, axis: .vertical).lineLimit(4...10)
            } header: { Text("Что случилось") } footer: { Text(hint.tr) }
            Section {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(photo == nil ? "Приложить снимок экрана" : "Заменить снимок", systemImage: "photo.on.rectangle")
                }
                if let photo { attached(photo) }
            } footer: { Text("Необязательно. Снимок экрана помогает понять, что пошло не так.") }
            Section {
                TextField("Телефон, Telegram или e‑mail", text: $contact)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: { Text("Как с вами связаться") } footer: { Text("Необязательно: ответ в любом случае придёт сюда.") }
            if let code = billing.me?.code { account(code) }
        }
        .tint(Theme.accent)
        .maketPinned { bar }
        .pageTitle(Text("Написать нам"))
        .windowBar("Отмена", shown: sheet) { if hasDraft { confirmDiscard = true } else { dismiss() } }
        .helperScreen("Написать нам")
        .onChange(of: pickerItem) { _, item in
            Task { if let data = await item?.seenByNika() { attach(UIImage(data: data)) } }
        }
        .onAppear {
            support.error = nil
            if !sheet, photo == nil { photo = SupportDraft.photo() }
        }
        .onDisappear { keep() }
        .onChange(of: text) { keep() }
        .task { if billing.me == nil { await billing.refreshBalance() } }
        .interactiveDismissDisabled(sending || sheet && hasDraft)
        .holdsScreen(hasDraft || sending)
        .confirmationDialog("Удалить черновик?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { dismiss() }
            Button("Продолжить писать", role: .cancel) {}
        }
    }

    /// Функция из чата или ошибки может называться иначе, чем в списке, — показываем и её, а не пустое поле.
    /// Выбор из списка: длинная тема стоит под названием целиком — системная строка обрезала её посередине.
    private func choice<Options: View>(_ title: String, value: String, @ViewBuilder options: () -> Options) -> some View {
        let picked = HStack(spacing: 6) {
            Text(value.tr).multilineTextAlignment(.leading)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
        return Menu { options().labelsHidden().pickerStyle(.inline) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(title.tr)
                    Spacer(minLength: 12)
                    picked
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    picked.fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title.tr))
        .accessibilityValue(Text(value.tr))
    }

    private var featureChoices: [String] {
        guard let feature, !SupportCenter.features.contains(feature) else { return SupportCenter.features }
        return [feature] + SupportCenter.features
    }

    private var hint: String {
        if fromAssistant { return "Мы добавили ваш вопрос и переписку с Никой — оператор увидит, что уже пробовали. Можно дописать или поправить." }
        return topic == "paid" ? "Оператор видит ваши списания — проверит и вернёт кредиты, если результата не было." : "Чем подробнее, тем быстрее поможем."
    }

    private func attached(_ photo: UIImage) -> some View {
        HStack {
            Image(uiImage: photo).resizable().scaledToFit().frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Spacer()
            Button(role: .destructive) { attach(nil); pickerItem = nil } label: { Image(systemName: "trash").tapArea(12) }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Убрать снимок"))
        }
    }

    /// Номер нужен, когда человек пишет нам не из приложения.
    private func account(_ code: String) -> some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Номер аккаунта").font(.subheadline).foregroundStyle(Theme.muted)
                    Text(verbatim: code).font(.headline).monospacedDigit().foregroundStyle(Theme.ink).textSelection(.enabled)
                }
                Spacer()
                Button(copied ? "Скопировано" : "Скопировать") {
                    UIPasteboard.general.string = code
                    Haptics.success()
                    copied = true
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        } footer: { Text("Назовите его, если пишете нам не отсюда.") }
    }

    @ViewBuilder private var bar: some View {
        if let error = support.error {
            Text(verbatim: error).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
        }
        PrimaryButton(title: sending ? "Отправляем…" : "Отправить", icon: "paperplane.fill") { Task { await send() } }
            .disabled(sending || !ready)
        Text(HelpContent.operatorHours.tr).font(.footnote).foregroundStyle(Theme.muted)
    }

    private func keep() {
        guard !sheet, sent == nil else { return }
        SupportDraft.keep(typed.isEmpty ? nil : SupportDraft(topic: topic, feature: feature, text: text))
    }

    private func attach(_ image: UIImage?) {
        photo = image
        if !sheet { SupportDraft.keep(photo: image) }
    }

    private func send() async {
        guard !sending, ready else { return }
        sending = true
        defer { sending = false }
        let ticket = await support.create(topic: topic, feature: feature, text: typed,
                                          contact: contact.trimmingCharacters(in: .whitespacesAndNewlines), photo: photo, screen: screen)
        guard let ticket else { Haptics.warning(); return }
        Haptics.success()
        if !sheet { SupportDraft.keep(nil); SupportDraft.keep(photo: nil) }
        // Из чата — обращение покажет он сам; иначе переписка открывается здесь же.
        if let onSent { onSent(ticket); dismiss() } else { withAnimation(.snappy) { sent = ticket.id } }
    }
}

// MARK: - Переписка

/// Переписка по обращению; новые ответы подтягиваются, пока экран открыт.
struct SupportTicketView: View {
    let ticketID: String
    @ObservedObject private var support = SupportCenter.shared
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var sending = false
    /// Обращений ещё не прочитали: открыли из уведомления сразу после запуска.
    @State private var looked = false
    /// «Помогли?» уже ответили для последнего ответа оператора.
    @State private var rated = false
    private var ticket: SupportTicket? { support.tickets.first { $0.id == ticketID } }
    private var rateKey: String { "support.rated.\(ticketID).\(ticket?.messages.count ?? 0)" }

    var body: some View {
        Group {
            if let ticket {
                VStack(spacing: 0) {
                    messages(ticket)
                    composer
                }
            } else {
                waiting
            }
        }
        .screenBackground()
        .hidesFloatingTabBar()
        .pageTitle(ticket.map { Text(verbatim: String(format: "Обращение №%lld".tr, $0.number)) } ?? Text("Обращение"))
        .helperScreen("Написать нам")
        .holdsScreen(sending)
        .onChange(of: pickerItem) { _, item in
            Task { if let data = await item?.seenByNika() { attach(UIImage(data: data)) } }
        }
        // Недописанный ответ ждёт: ушли назад или по уведомлению — текст и снимок на месте.
        .onChange(of: text) { _, now in SupportDraft.keep(reply: now, ticketID) }
        .onChange(of: ticket) { _, t in
            if let t { support.markSeen(t) }
            rated = UserDefaults.standard.bool(forKey: rateKey)
        }
        .onAppear {
            support.error = nil
            rated = UserDefaults.standard.bool(forKey: rateKey)
            if text.isEmpty { text = SupportDraft.reply(ticketID) }
            if photo == nil { photo = SupportDraft.photo(ticketID) }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            if let ticket { support.markSeen(ticket) } else { await support.refresh(); looked = true }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { await support.refresh() }
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if looked {
            MaketEmptyState(symbol: "wifi.exclamationmark", title: "Переписка не загрузилась", text: "Проверьте интернет и повторите.",
                            button: "Повторить", icon: "arrow.clockwise", page: true) {
                looked = false
                Task { await support.refresh(); looked = true }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func messages(_ ticket: SupportTicket) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(verbatim: [ticket.topicTitle.tr, ticket.feature?.tr].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        Spacer(minLength: 6)
                        StatusTag(ticket.statusTitle, kind: ticket.status == "answered" ? .success : .neutral)
                    }
                    ForEach(ticket.messages) { m in SupportBubble(message: m).id(m.id) }
                    if ticket.messages.last?.isManager == true { if !rated { helped } } else {
                        Text(HelpContent.operatorHours.tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .readableWidth(720)
            }
            .onChange(of: ticket.messages.count) { _, _ in
                if let last = ticket.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .onAppear { if let last = ticket.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
    }

    private var helped: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Помогли?").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            MaketButtonRow {
                MaketButton(title: "Да", icon: "hand.thumbsup") { rate(true) }
                MaketButton(title: "Нет", icon: nil, primary: false) { rate(false) }
            }
            .disabled(sending)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .padding(.top, 6)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = support.error { Text(verbatim: error).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger) }
            if let photo {
                HStack(spacing: 10) {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("Снимок приложен").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Убрать") { attach(nil); pickerItem = nil }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "photo").font(.title3).foregroundStyle(Theme.ink).frame(width: 48, height: 48).quietPlate()
                }
                .accessibilityLabel(Text("Приложить снимок"))
                TextField("Сообщение оператору", text: $text, axis: .vertical).lineLimit(1...5)
                    .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 48)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                Button { Task { await send() } } label: {
                    Group {
                        if sending { ProgressView() } else { Image(systemName: "arrow.up").font(.headline.weight(.semibold)) }
                    }
                    .frame(width: 48, height: 48).maketActionPlate(canSend)
                }
                .disabled(!canSend)
                .accessibilityLabel(Text("Отправить"))
            }
        }
        .padding(12).background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func attach(_ image: UIImage?) {
        photo = image
        SupportDraft.keep(photo: image, ticketID)
    }

    private var canSend: Bool { !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// «Да» — короткое «помогли» оператору; «Нет» — поле ответа с началом фразы. Уже набранное не затираем.
    private func rate(_ helped: Bool) {
        Haptics.selection()
        let own = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if helped {
            Task {
                guard await send("Помогли, спасибо!".tr) else { return }
                UserDefaults.standard.set(true, forKey: rateKey)
                rated = true
            }
        } else {
            UserDefaults.standard.set(true, forKey: rateKey)
            rated = true
            if own.isEmpty { text = "Не помогло: ".tr }
        }
    }

    /// `words` — готовая фраза вместо набранного: поле и снимок остаются на месте.
    @discardableResult private func send(_ words: String? = nil) async -> Bool {
        guard let ticket, !sending else { return false }
        let message = words ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return false }
        sending = true
        defer { sending = false }
        guard await support.reply(ticket, text: message, photo: words == nil ? photo : nil) else { Haptics.warning(); return false }
        if words == nil { text = ""; attach(nil); pickerItem = nil }
        return true
    }
}

struct SupportBubble: View {
    let message: SupportTicket.Message
    var body: some View {
        HStack {
            if !message.isManager { Spacer(minLength: 40) }
            VStack(alignment: message.isManager ? .leading : .trailing, spacing: 4) {
                if message.isManager { Text("Оператор").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent) }
                Text(message.text).font(.subheadline).foregroundStyle(message.isManager ? Theme.ink : Theme.onAccent)
                    .fixedSize(horizontal: false, vertical: true)
                if let credits = message.credits {
                    Label("+" + CreditsText.count(credits), systemImage: "gift.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                }
                HStack(spacing: 6) {
                    if message.photo == true { Image(systemName: "photo") }
                    if let date = message.date { Text(date.formatted(date: .abbreviated, time: .shortened)) }
                }
                .font(.footnote).foregroundStyle(message.isManager ? Theme.muted : Theme.onAccent)
            }
            .padding(12)
            .background(message.isManager ? AnyShapeStyle(Theme.panel) : AnyShapeStyle(Theme.accentGradient), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, y: 4)
            if message.isManager { Spacer(minLength: 40) }
        }
    }
}
