import SwiftUI

// MARK: - Вход по номеру и почте
// Номер или почта → код → новому человеку имя, знакомому «С возвращением». Тот же путь добавляет способ входа к своему аккаунту.
// Стоит в первом знакомстве (`MaketOnboardingView`) и в «Профиль» → «Аккаунт». Что ввели и что ответил сервер — Core/SignIn.swift.

/// Чем кончился вход.
enum SignInResult { case new, known, linked }

struct SignInFlow: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var login = LoginCenter.shared
    @ObservedObject private var keeper = ObjectKeeper.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let kind: LoginKind
    /// Добавить способ к аккаунту, а не войти.
    var link = false
    let back: () -> Void
    let done: (SignInResult) -> Void

    enum Step: Equatable { case contact, code, name, welcome }
    @State private var step = Step.contact
    @State private var phone: PhoneInput
    @State private var mail = ""
    @State private var sent: LoginSent?
    @State private var code = ""
    @State private var busy = false
    @State private var trouble: LoginRefusal?
    /// Когда можно просить код ещё раз.
    @State private var again = Date.distantPast
    @State private var name = ""
    @State private var agreed = false
    @State private var joined = 0
    @State private var pickingCountry = false
    /// Куда прислать код; не выбирали — первый из подключённых.
    @State private var chosen: LoginChannel?
    @FocusState private var focused: Bool

    init(_ kind: LoginKind, link: Bool = false, back: @escaping () -> Void, done: @escaping (SignInResult) -> Void) {
        self.kind = kind
        self.link = link
        self.back = back
        self.done = done
        let countries = PhoneCountry.offered(LoginCenter.shared.state.ways?.countries)
        _phone = State(initialValue: PhoneInput(country: .start(region: Locale.current.region?.identifier, among: countries)))
        #if DEBUG
        if let sample = SignInRoute.sample { _step = State(initialValue: sample.step); sample.fill(&_phone, &_mail, &_code, &_trouble, &_name); _chosen = State(initialValue: sample.via) }
        #endif
    }

    private var countries: [PhoneCountry] { PhoneCountry.offered(login.state.ways?.countries) }
    private var channels: [LoginChannel] { login.state.channels }
    private var via: LoginChannel { chosen.flatMap { channels.contains($0) ? $0 : nil } ?? channels[0] }
    private var whole: Bool { kind == .phone ? phone.isWhole : MailInput.isWhole(mail) }
    private var contact: String { kind == .phone ? phone.shown : mail }

    var body: some View {
        ZStack(alignment: .top) {
            backdrop
            ScrollView {
                VStack(spacing: 22) {
                    switch step {
                    case .contact: contactStep
                    case .code: codeStep
                    case .name: nameStep
                    case .welcome: welcomeStep
                    }
                }
                .padding(.horizontal, 20).padding(.top, step == .name ? 44 : 84).padding(.bottom, 24)
                .readableWidth(480)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottom.padding(.horizontal, 20).padding(.vertical, 12).readableWidth(480) }
            if step == .contact || step == .code { top }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .holdsScreen(busy)
        .sheet(isPresented: $pickingCountry) { CountrySheet(countries: countries, picked: phone.country) { phone.move(to: $0); focused = true } }
        .onAppear { KeyboardHelper.paused = true; if step != .welcome { focused = true } }
        .onDisappear { KeyboardHelper.paused = false }
        .task(id: step) { if step == .welcome { await keeper.look(store) } }
    }

    private var backdrop: some View {
        ZStack {
            Theme.background
            Color.clear.overlay { MaketClipPicture(clip: step == .name || step == .welcome ? "home-living" : "home-login") }.clipped()
            Color.black.opacity(step == .name || step == .welcome ? 0.62 : 0.78)
            LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var top: some View {
        HStack {
            CircleGlassButton("chevron.left", label: "Назад", tone: .dark) {
                if step == .code { turn(to: .contact) } else { back() }
            }
            .disabled(busy)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.top, 6)
        .readableWidth(720)
    }

    /// Заголовок и строка под ним — уже переведены.
    private func heading(_ title: String, _ note: String) -> some View {
        VStack(spacing: 8) {
            Text(verbatim: title.held).maketFont(34, .semibold, relativeTo: .largeTitle).tracking(-1.1).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: note.held).font(.body).foregroundStyle(Theme.inkSecondary)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var problem: some View {
        if let trouble {
            // Что случилось и что делать — каждое своей строкой.
            Text(verbatim: trouble.text.replacingOccurrences(of: ". ", with: ".\n")).font(.headline).foregroundStyle(Theme.danger)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Номер или почта

    @ViewBuilder private var contactStep: some View {
        heading((kind == .phone ? "Ваш номер" : "Ваша почта").tr, (kind == .phone ? "Пришлём код из шести цифр" : "Пришлём код в письме").tr)
        if kind == .phone { phoneField } else { mailField }
        if kind == .phone, channels.count > 1 {
            MaketSegments(selection: Binding { via } set: { chosen = $0; trouble = nil }, items: channels.map { ($0, $0.title, nil) }, fill: true)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Куда прислать код"))
        }
        problem
    }

    private var phoneField: some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); focused = false; pickingCountry = true } label: {
                HStack(spacing: 5) {
                    Text(verbatim: "+" + phone.country.code).maketFont(28, .medium, relativeTo: .title, digits: true)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.ink).frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityLabel(Text("Страна"))
            .accessibilityValue(Text(verbatim: phone.country.name() + ", +" + phone.country.code))
            TextField(text: Binding { phone.pretty } set: { phone.type($0, among: countries); trouble = nil },
                      prompt: Text(verbatim: phone.country.pretty(String(repeating: "0", count: phone.country.length))).foregroundStyle(Theme.faint)) { Text("Номер телефона") }
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .focused($focused)
                .maketFont(28, .medium, relativeTo: .title, digits: true).foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.6)
                .frame(minHeight: 60)
        }
        .padding(.horizontal, 18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var mailField: some View {
        TextField(text: Binding { mail } set: { mail = MailInput.clean($0); trouble = nil }, prompt: Text(verbatim: "имя@почта.ru".tr).foregroundStyle(Theme.faint)) { Text("Почта") }
            .keyboardType(.emailAddress)
            .textContentType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.send)
            .onSubmit { if whole { send() } }
            .focused($focused)
            .maketFont(22, .medium, relativeTo: .title2).foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center).minimumScaleFactor(0.6)
            .padding(.horizontal, 18).frame(minHeight: 64)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Код

    @ViewBuilder private var codeStep: some View {
        heading(kind == .phone ? via.codeTitle : "Код из письма".tr, contact)
        cells
        problem
        if trouble?.needsNewCode != true {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                let left = Int(again.timeIntervalSince(clock.date).rounded(.up))
                if left > 0 {
                    Text(verbatim: String(format: "Новый код через %@".tr, String(format: "%d:%02d", left / 60, left % 60)))
                        .font(.body.monospacedDigit()).foregroundStyle(Theme.muted)
                        .accessibilityAddTraits(.updatesFrequently)
                } else {
                    MaketLink("Отправить ещё раз", chevron: false) { send() }.disabled(busy)
                }
            }
        }
        if kind == .phone, channels.count > 1 {
            VStack(spacing: 4) {
                if let hint = via.hint { Text(verbatim: hint).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center) }
                MaketLink("Прислать по-другому", chevron: false) { turn(to: .contact) }.disabled(busy)
            }
        }
        if kind == .email {
            Text("Письма нет — проверьте «Спам».").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
    }

    /// Шесть клеток, а под ними — обычное поле: код из сообщения iPhone подставляет сам, «Вставить» и VoiceOver работают как везде.
    private var cells: some View {
        let digits = Array(code), shape = RoundedRectangle(cornerRadius: 16, style: .continuous), wrong = trouble != nil && code.isEmpty
        return ZStack {
            HStack(spacing: 8) {
                ForEach(0..<LoginCode.length, id: \.self) { index in
                    let next = focused && index == digits.count
                    Text(verbatim: index < digits.count ? String(digits[index]) : "")
                        .maketFont(28, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.ink).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(Theme.panel, in: shape)
                        .overlay { shape.strokeBorder(wrong ? Theme.danger : next ? Theme.fill : Theme.outline, lineWidth: next || wrong ? 2.5 : 1) }
                }
            }
            .accessibilityHidden(true)
            TextField(text: $code, prompt: Text(verbatim: " ")) { Text("Код из шести цифр") }
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .font(.system(size: 24))
                .foregroundStyle(Color.clear).tint(Color.clear)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 64)
                .contentShape(Rectangle())
                .disabled(busy || trouble?.needsNewCode == true)
                .accessibilityLabel(Text("Код из шести цифр"))
                .onChange(of: code) { _, value in
                    let clean = LoginCode.typed(value)
                    if clean != value { code = clean; return }
                    if !clean.isEmpty, trouble != nil { trouble = nil }
                    if clean.count == LoginCode.length { check() }
                }
        }
        .animation(.easeOut(duration: 0.12), value: code)
    }

    // MARK: Имя и «С возвращением»

    @ViewBuilder private var nameStep: some View {
        heading("Как к вам обращаться?".tr, "Так вас увидят мастера и близкие".tr)
        TextField(text: $name, prompt: Text("Имя").foregroundStyle(Theme.faint)) { Text("Имя") }
            .textContentType(.givenName)
            .submitLabel(.done)
            .focused($focused)
            .maketFont(24, .semibold, relativeTo: .title2).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 18).frame(minHeight: 64)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Согласие стоит над кнопкой и не прячется за клавиатурой: без него «Готово» не нажать.
    private var consent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.selection(); agreed.toggle() } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().strokeBorder(agreed ? Color.clear : Theme.faint, lineWidth: 1.5)
                        if agreed {
                            Circle().fill(Theme.fill)
                            Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        }
                    }
                    .frame(width: 27, height: 27)
                    Text("Согласен на обработку персональных данных").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityAddTraits(agreed ? .isSelected : [])
            if let privacy = BillingView.privacyURL {
                Link(destination: privacy) { Text("Политика данных").underline() }.font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    .frame(minHeight: 44).padding(.leading, 39)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var welcomeStep: some View {
        Spacer(minLength: 160)
        heading(LoginWelcome.title(login.me?.name ?? ""), (joined > 0 ? "Кредиты с этого iPhone — уже в аккаунте" : "Всё на месте").tr)
        MaketNumbers(items: numbers)
        problem
    }

    private var numbers: [(value: String, label: String)] {
        var items: [(value: String, label: String)] = []
        let count = store.objects.filter { !store.isSpare($0) }.count + keeper.missing
        if count > 0 { items.append((String(count), "объекты".tr)) }
        if let credits = BillingCenter.shared.me?.credits { items.append((String(credits), "кредиты".tr)) }
        items.append((String(login.me?.phones ?? 1), "телефоны".tr))
        return items
    }

    // MARK: Низ экрана

    @ViewBuilder private var bottom: some View {
        switch step {
        case .contact:
            button("Получить код", on: whole) { send() }
        case .code:
            if trouble?.needsNewCode == true { button("Отправить новый код", on: true) { send() } }
        case .name:
            VStack(spacing: 6) {
                consent
                button("Готово", on: agreed) { finishName() }
            }
            .background {
                LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0), .init(color: Theme.background.opacity(0.9), location: 0.2)],
                               startPoint: .top, endPoint: .bottom)
                    .padding(.top, -24).padding(.horizontal, -400).padding(.bottom, -200)
            }
        case .welcome:
            VStack(spacing: 10) {
                button(keeper.missing == 0 ? "Продолжить" : "Открыть мои объекты", on: true) { openObjects() }
                if trouble != nil, !busy { MaketLink("Потом", chevron: false) { done(.known) } }
            }
        }
    }

    private func button(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            ZStack {
                MaketButtonFace(title: title, kind: .primary).opacity(busy ? 0.35 : 1)
                if busy { ProgressView().tint(Theme.onAccent) }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(!on || busy)
    }

    // MARK: Действия

    private func turn(to next: Step) {
        trouble = nil
        code = ""
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { step = next }
        focused = next != .welcome
    }

    private func send() {
        guard whole, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let answer = try await login.send(kind, to: kind == .phone ? phone.full : mail, via: via)
                sent = answer
                if let real = answer.via.flatMap(LoginChannel.init(rawValue:)) { chosen = real }
                again = Date().addingTimeInterval(TimeInterval(answer.wait ?? 45))
                if step == .code { trouble = nil; code = ""; focused = true } else { turn(to: .code) }
                Haptics.success()
            } catch { fail(error) }
        }
    }

    private func check() {
        guard let sent, !busy, code.count == LoginCode.length else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let answer = try await login.enter(sent.id, code: code, link: link)
                Haptics.success()
                joined = answer.joinedCredits ?? 0
                store.track("login_\(kind.rawValue)_\(answer.status)")
                switch answer.status {
                case "linked": focused = false; done(.linked)
                case "new":
                    name = UserName.clean(UserDefaults.standard.string(forKey: MaketUserName.key) ?? "")
                    turn(to: .name)
                default: turn(to: .welcome)
                }
            } catch { fail(error) }
        }
    }

    private func fail(_ error: Error) {
        Haptics.warning()
        code = ""
        trouble = error as? LoginRefusal ?? LoginRefusal(text: "Сервер не ответил.".tr)
        focused = step == .contact || trouble?.needsNewCode != true
    }

    /// Имя — по желанию; связь пропала — уйдёт при следующем запуске.
    private func finishName() {
        focused = false
        let clean = UserName.clean(name)
        if !clean.isEmpty {
            UserDefaults.standard.set(clean, forKey: MaketUserName.key)
            Task { try? await login.rename(clean) }
        }
        Haptics.success()
        done(.new)
    }

    private func openObjects() {
        guard keeper.missing > 0 else { return done(.known) }
        busy = true
        trouble = nil
        Task {
            await keeper.refresh(store, force: true)
            busy = false
            if keeper.missing == 0 { Haptics.success(); done(.known) } else {
                Haptics.warning()
                trouble = LoginRefusal(text: "Открылись не все объекты. Проверьте интернет и повторите.".tr)
            }
        }
    }
}

// MARK: - Страна номера

struct CountrySheet: View {
    @Environment(\.dismiss) private var dismiss
    let countries: [PhoneCountry]
    let picked: PhoneCountry
    let choose: (PhoneCountry) -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    /// Выбранная — первой: её видно, как только лист открылся.
    private var shown: [PhoneCountry] {
        query.isEmpty ? [picked] + countries.filter { $0 != picked } : PhoneCountry.found(query, in: countries)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Страна").maketFont(27, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            field
            ScrollView {
                if shown.isEmpty {
                    Text("Такой страны нет. Попробуйте код, например +374.").font(.body).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                LazyVStack(spacing: 0) {
                    ForEach(shown) { country in
                        row(country)
                        if country != shown.last { Divider().overlay(Theme.hairline).padding(.leading, 52) }
                    }
                }
                .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 20).padding(.top, 24)
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("Название или код", text: $query)
                .font(.body).foregroundStyle(Theme.ink).tint(Theme.accent)
                .focused($searching).submitLabel(.search).autocorrectionDisabled()
            if !query.isEmpty {
                Button { Haptics.tap(); query = "" } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить поиск"))
            }
        }
        .padding(.leading, 15).padding(.trailing, 4)
        .frame(minHeight: 52)
        .fieldSurface()
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
    }

    private func row(_ country: PhoneCountry) -> some View {
        Button { Haptics.selection(); choose(country); dismiss() } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").font(.headline).foregroundStyle(Theme.accent).opacity(country == picked ? 1 : 0).frame(width: 24)
                Text(verbatim: country.name()).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: "+" + country.code).font(.body.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityAddTraits(country == picked ? .isSelected : [])
    }
}

// MARK: - «Войти как гость»

struct GuestSheet: View {
    @Environment(\.dismiss) private var dismiss
    let enter: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Войти как гость").maketFont(27, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                line("checkmark", "Все функции открыты сразу")
                line("lock", "Объекты хранятся только на этом iPhone. Потеряете его — потеряете и их")
                line("square.and.arrow.up", "Войти можно позже: сделанное перейдёт в аккаунт")
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        // Крупный шрифт: слова прокручиваются, а кнопки всегда на виду.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                MaketButton(title: "Продолжить как гость", fill: true) { dismiss(); enter() }
                MaketButton(title: "Вернуться ко входу", primary: false, fill: true) { dismiss() }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Theme.background)
        }
        .screenBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accent).frame(width: 40, height: 40).background(Theme.panel, in: Circle())
                .accessibilityHidden(true)
            Text(verbatim: text.tr.held).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
