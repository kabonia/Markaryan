import SwiftUI
import PhotosUI

/// «Поддержка» (Профиль → Поддержка): сверху «Помощник поддержки» — ИИ ответит сразу, 24/7; ниже — оператор (живой
/// человек, обращения и переписка; менеджер получает их в Telegram).
struct SupportView: View {
    @ObservedObject private var support = SupportCenter.shared
    @State private var composing = false
    /// Обращение с темой (из «Сообщить о проблеме») открывается само один раз — после загрузки обращений.
    @State private var autoOpened = false
    /// Вопрос из подсказки под карточкой помощника ("" — просто открыть чат).
    @State private var ask: String?
    var presetTopic: String? = nil
    var presetFeature: String? = nil

    private static let examples = ["Списались кредиты, а результата нет?", "Как сделать смету по чертежам?", "Не работает скан комнаты"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                assistantCard.appearStagger(index: 0)
                operatorCard.appearStagger(index: 1)

                if support.tickets.isEmpty {
                    if support.loading { ProgressView().frame(maxWidth: .infinity).padding(.top, 20) }
                } else {
                    SectionHeader("Мои обращения").padding(.top, 6)
                    ForEach(Array(support.tickets.enumerated()), id: \.element.id) { index, ticket in
                        NavigationLink { SupportTicketView(ticketID: ticket.id) } label: { SupportTicketRow(ticket: ticket, unread: support.isUnread(ticket)) }
                            .buttonStyle(PremiumCardPressStyle())
                            .appearStagger(index: index + 2)
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Поддержка")
        // Пришли с плашки ошибки — сразу форма обращения, без памятки поверх.
        .featureIntro(.support, auto: presetTopic == nil)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await support.refresh() }
        .task {
            await support.refresh()
            if presetTopic != nil && support.tickets.isEmpty && !autoOpened {
                autoOpened = true
                composing = true
            }
        }
        .navigationDestination(item: $ask) { question in SupportAssistantChat(question: question.isEmpty ? nil : question) }
        .sheet(isPresented: $composing) {
            NavigationStack { SupportComposeView(topic: presetTopic ?? "broken", feature: presetFeature) }
        }
    }

    /// «Помощник поддержки — ответит сразу, 24/7»: переход в чат; подсказки сразу задают вопрос.
    private var assistantCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.tap(); ask = "" } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                LiveDot(color: Theme.mint, size: 7)
                                Text("Ответит сразу, 24/7").textCase(.uppercase).font(.caption.weight(.heavy)).tracking(1.0)
                                    .foregroundStyle(Color.white.opacity(0.9))
                            }
                            Text("Помощник поддержки").font(.title2.weight(.heavy)).tracking(-0.5).foregroundStyle(Color.white)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "lifepreserver.fill").font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                    Text("Подскажет, как пользоваться приложением и где что найти, поможет, если что‑то не работает, объяснит оплату и кредиты. Не справится — позовёт оператора.")
                        .font(.footnote).foregroundStyle(Color.white.opacity(0.88)).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Опишите вопрос или проблему…").font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(Color.white)
                            .frame(width: 38, height: 38).background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.leading, 16).padding(.trailing, 6).frame(height: 50)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel("Помощник поддержки")
            .accessibilityHint(Text("Ответит сразу, 24/7"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.examples, id: \.self) { example in
                        Button { Haptics.tap(); ask = example.tr } label: {
                            Text(example.tr).font(.footnote.weight(.semibold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color.white.opacity(0.16), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                        }
                        .buttonStyle(.pressScale)
                    }
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                Theme.heroGradient
                Circle().fill(Theme.mint.opacity(0.3)).frame(width: 200, height: 200).blur(radius: 55).offset(x: 60, y: -70)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.25), radius: 20, y: 12)
    }

    /// Оператор — живой человек: видит аккаунт и списания, ответ приходит сюда.
    private var operatorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("headphones", palette: .green, size: 44)
                    .symbolEffect(.bounce, value: support.unread)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Нужен человек?").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Обычно отвечаем в течение часа в рабочее время").font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Что‑то не работает, оплатили функцию и не получили результат или не разобрались — опишите, что случилось. Менеджер видит ваш аккаунт и списания, ответ придёт сюда. Если функция сломалась по нашей вине — вернём кредиты.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Написать оператору", icon: "square.and.pencil") { composing = true }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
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
            .navigationTitle("Помощник поддержки")
            .navigationBarTitleDisplayMode(.inline)
            .hidesFloatingTabBar()
            .toolbar {
                if showsDone {
                    ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() }.fontWeight(.semibold) }
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .sheet(item: $draft, onDismiss: { showSentTicket() }) { draft in
                NavigationStack { SupportComposeView(draft: draft) { ticket in sentTicket = ticket.id } }
            }
            .navigationDestination(item: $openTicket) { id in SupportTicketView(ticketID: id) }
            .navigationDestination(isPresented: $showTickets) { SupportView() }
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
            Button { callOperator() } label: { Label("Позвать оператора", systemImage: "headphones") }
            Toggle(isOn: $helper.speaks) { Label("Ответ вслух", systemImage: "speaker.wave.2.fill") }
            if showsDone {
                Button { showTickets = true } label: { Label("Мои обращения", systemImage: "tray.full") }
            }
            if !helper.messages.isEmpty {
                Button(role: .destructive) { helper.stopSpeaking(); helper.messages.removeAll() } label: {
                    Label("Очистить переписку", systemImage: "trash")
                }
                .disabled(helper.isThinking)
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.body.weight(.semibold))
        }
        .accessibilityLabel("Ещё")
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

struct SupportTicketRow: View {
    let ticket: SupportTicket
    let unread: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            let icon = SupportCenter.topics.first { $0.key == ticket.topic }?.icon ?? "bubble.left.fill"
            GradientIconTile(icon, palette: IconPalette.forSymbol(icon), size: 42)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("№\(ticket.number) · \(ticket.topicTitle.tr)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    if unread { Circle().fill(Theme.danger).frame(width: 9, height: 9).accessibilityLabel("Новый ответ") }
                }
                Text(ticket.messages.last?.text ?? "").font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                Text(ticket.statusTitle.tr).font(.caption2.weight(.bold)).foregroundStyle(ticket.statusColor)
            }
        }
        .padding(14).panelCard(Theme.Radius.card)
    }
}

/// Новое обращение: тема, функция, описание, снимок экрана, контакт. Из «Помощника поддержки» — уже заполнено перепиской
/// (`init(draft:onSent:)`): после отправки лист закрывается и `onSent` открывает обращение.
struct SupportComposeView: View {
    @ObservedObject private var support = SupportCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var topic: String
    @State private var feature: String?
    @State private var text: String
    @State private var contact = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var sending = false
    @State private var created: SupportTicket?
    @State private var confirmDiscard = false
    /// Текст и снимок, с которыми форма открылась (черновик из помощника), и экран для менеджера.
    private let initialText: String
    private let initialPhoto: UIImage?
    private let screen: String?
    private let fromAssistant: Bool
    private let onSent: ((SupportTicket) -> Void)?

    init(topic: String, feature: String?, text: String = "", photo: UIImage? = nil, screen: String? = nil,
         fromAssistant: Bool = false, onSent: ((SupportTicket) -> Void)? = nil) {
        _topic = State(initialValue: topic)
        _feature = State(initialValue: feature)
        _text = State(initialValue: text)
        _photo = State(initialValue: photo)
        initialText = text
        initialPhoto = photo
        self.screen = screen
        self.fromAssistant = fromAssistant
        self.onSent = onSent
    }

    /// Черновик из «Помощника поддержки»: тема, функция, вопрос с перепиской, снимок и экран.
    init(draft: SupportOperatorDraft, onSent: ((SupportTicket) -> Void)? = nil) {
        self.init(topic: draft.topic, feature: draft.feature, text: draft.text, photo: draft.photo, screen: draft.screen,
                  fromAssistant: true, onSent: onSent)
    }

    /// Написано или изменено что‑то — «Отмена» и смахивание листа не теряют черновик молча.
    private var hasDraft: Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!typed.isEmpty && text != initialText) || photo !== initialPhoto
    }

    var body: some View {
        Form {
            Section("Что случилось") {
                Picker("Тема", selection: $topic) {
                    ForEach(SupportCenter.topics, id: \.key) { t in Label(t.title.tr, systemImage: t.icon).tag(t.key) }
                }
                Picker("Функция", selection: $feature) {
                    Text("Не выбрана").tag(String?.none)
                    ForEach(SupportCenter.features, id: \.self) { Text($0.tr).tag(String?.some($0)) }
                }
            }
            Section {
                TextField("Опишите: что делали, что ожидали и что получилось", text: $text, axis: .vertical)
                    .lineLimit(4...10)
            } header: { Text("Описание") } footer: {
                if fromAssistant {
                    Text("Мы добавили ваш вопрос и переписку с помощником — оператор увидит, что уже пробовали. Можно дописать или поправить.")
                } else {
                    Text(topic == "paid" ? "Менеджер видит ваши списания — проверит и вернёт кредиты, если результат не получен." : "Чем подробнее, тем быстрее поможем.")
                }
            }
            Section {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(photo == nil ? "Приложить снимок экрана" : "Заменить снимок", systemImage: "photo.on.rectangle")
                }
                if let photo {
                    HStack {
                        Image(uiImage: photo).resizable().scaledToFit().frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 10))
                        Spacer()
                        Button(role: .destructive) { self.photo = nil; pickerItem = nil } label: { Image(systemName: "trash").tapArea(12) }
                            .accessibilityLabel("Убрать фото")
                    }
                }
            } footer: { Text("Необязательно. Снимок экрана помогает понять, что пошло не так.") }
            Section {
                TextField("Телефон, Telegram или e‑mail", text: $contact)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: { Text("Как с вами связаться") } footer: {
                Text("Необязательно: ответ в любом случае придёт сюда, в «Поддержку».")
            }
            if let error = support.error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) } }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .tint(Theme.accent)
        .navigationTitle(fromAssistant ? Text("Обращение к оператору") : Text("Новое обращение"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { if hasDraft { confirmDiscard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else {
                    Button("Отправить") { Task { await send() } }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                }
            }
        }
        .onChange(of: pickerItem) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self) { photo = UIImage(data: data) } }
        }
        .interactiveDismissDisabled(hasDraft)
        .confirmationDialog("Удалить черновик?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { dismiss() }
            Button("Продолжить писать", role: .cancel) {}
        }
        .alert("Обращение отправлено", isPresented: Binding(get: { created != nil }, set: { if !$0 { created = nil; dismiss() } })) {
            Button("Хорошо") { created = nil; dismiss() }
        } message: {
            Text("Номер обращения — \(created?.number ?? 0). Менеджер ответит здесь, в «Поддержке».")
        }
    }

    private func send() async {
        sending = true; defer { sending = false }
        let ticket = await support.create(topic: topic, feature: feature, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                          contact: contact.trimmingCharacters(in: .whitespacesAndNewlines), photo: photo, screen: screen)
        guard let ticket else { return }
        Haptics.success()
        // Из помощника — сразу к обращению (его покажет чат), без лишнего окна.
        if let onSent { onSent(ticket); dismiss() } else { created = ticket }
    }
}

/// Переписка по обращению; новые ответы подтягиваются, пока экран открыт.
struct SupportTicketView: View {
    let ticketID: String
    @ObservedObject private var support = SupportCenter.shared
    @State private var text = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var sending = false
    /// «Помогли?» уже ответили для последнего ответа оператора.
    @State private var rated = false
    private var ticket: SupportTicket? { support.tickets.first { $0.id == ticketID } }
    private var rateKey: String { "support.rated.\(ticketID).\(ticket?.messages.count ?? 0)" }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let ticket {
                            HStack {
                                Text(ticket.topicTitle.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                                if let f = ticket.feature { Text("· \(f.tr)").font(.footnote).foregroundStyle(Theme.muted) }
                                Spacer()
                                Text(ticket.statusTitle.tr).font(.caption.weight(.bold)).foregroundStyle(ticket.statusColor)
                            }
                            ForEach(ticket.messages) { m in SupportBubble(message: m).id(m.id) }
                            if ticket.messages.last?.isManager == true && !rated {
                                HStack {
                                    Text("Помогли?").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                                    Spacer()
                                    Button("Нет") { rate(false) }.buttonStyle(.bordered)
                                    Button("Да") { rate(true) }.buttonStyle(.borderedProminent).tint(Theme.accent)
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                    .padding(16)
                    .readableWidth()
                }
                .onChange(of: ticket?.messages.count) { _, _ in
                    if let last = ticket?.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                .onAppear { if let last = ticket?.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            if let error = support.error { Text(error).font(.caption).foregroundStyle(Theme.danger).padding(.horizontal, 16) }
            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: photo == nil ? "photo" : "photo.fill").font(.title3).foregroundStyle(Theme.accent)
                        .frame(width: 40, height: 40).background(Theme.accentTint, in: Circle())
                }
                .accessibilityLabel("Приложить снимок")
                TextField("Сообщение менеджеру", text: $text, axis: .vertical).lineLimit(1...5)
                    .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                Button { Task { await send() } } label: {
                    if sending { ProgressView().frame(width: 40, height: 40) } else {
                        Image(systemName: "arrow.up").font(.headline.weight(.bold)).foregroundStyle(Color.white)
                            .frame(width: 40, height: 40).background(Theme.accentGradient, in: Circle())
                    }
                }
                .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Отправить")
            }
            .padding(12).background(.ultraThinMaterial)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
        .background(Theme.background.ignoresSafeArea())
        .hidesFloatingTabBar()
        .navigationTitle("Обращение №\(ticket?.number ?? 0)")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self) { photo = UIImage(data: data) } }
        }
        .onChange(of: ticket) { _, t in
            if let t { support.markSeen(t) }
            rated = UserDefaults.standard.bool(forKey: rateKey)
        }
        .onAppear { rated = UserDefaults.standard.bool(forKey: rateKey) }
        .task {
            if let ticket { support.markSeen(ticket) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await support.refresh()
            }
        }
    }

    /// «Да» — короткое «помогли» оператору; «Нет» — поле ответа с началом фразы.
    private func rate(_ helped: Bool) {
        Haptics.selection()
        UserDefaults.standard.set(true, forKey: rateKey)
        rated = true
        if helped {
            text = "Помогли, спасибо!".tr
            Task { await send() }
        } else {
            text = "Не помогло: ".tr
        }
    }

    private func send() async {
        guard let ticket else { return }
        sending = true; defer { sending = false }
        if await support.reply(ticket, text: text.trimmingCharacters(in: .whitespacesAndNewlines), photo: photo) {
            text = ""; photo = nil; pickerItem = nil
        }
    }
}

struct SupportBubble: View {
    let message: SupportTicket.Message
    var body: some View {
        HStack {
            if !message.isManager { Spacer(minLength: 40) }
            VStack(alignment: message.isManager ? .leading : .trailing, spacing: 4) {
                if message.isManager { Text("Оператор").font(.caption2.weight(.bold)).foregroundStyle(Theme.accent) }
                Text(message.text).font(.subheadline).foregroundStyle(message.isManager ? Theme.ink : Theme.onAccent)
                    .fixedSize(horizontal: false, vertical: true)
                if let credits = message.credits {
                    Label("+" + CreditsText.count(credits), systemImage: "gift.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                }
                HStack(spacing: 6) {
                    if message.photo == true { Image(systemName: "photo") }
                    if let date = message.date { Text(date.formatted(date: .abbreviated, time: .shortened)) }
                }
                .font(.caption2).foregroundStyle(message.isManager ? Theme.muted : Theme.onAccent.opacity(0.75))
            }
            .padding(12)
            .background(message.isManager ? AnyShapeStyle(Theme.panel) : AnyShapeStyle(Theme.accentGradient), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, y: 4)
            if message.isManager { Spacer(minLength: 40) }
        }
    }
}
