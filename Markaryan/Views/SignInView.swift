import SwiftUI

// MARK: - Вход
// Способы → номер или почта → код → новому человеку имя, знакомому «С возвращением». Складной метр по дороге перекладывается: дом,
// телефон или конверт, линейка, галочка. Стоит в первом знакомстве (`MaketOnboardingView`) и в «Профиль» → «Аккаунт».
// Что ввели и что ответил сервер — Core/SignIn.swift, окна Apple и Google — Core/PartnerSignIn.swift.

/// Чем кончился вход.
enum SignInResult { case new, known, linked, guest, invited }

struct SignInView: View {
    /// Первый запуск, «Войти» в профиле или ещё один способ для своего аккаунта.
    enum Purpose: Equatable { case first, profile, link(LoginKind) }
    enum Step: Equatable { case ways, contact, code, name, ready, welcome }

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var login = LoginCenter.shared
    @ObservedObject private var keeper = ObjectKeeper.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let purpose: Purpose
    let close: () -> Void
    let done: (SignInResult) -> Void

    @State private var step: Step
    @State private var kind: LoginKind
    @State private var phone: PhoneInput
    @State private var mail = ""
    @State private var sent: LoginSent?
    @State private var code = ""
    /// Код подошёл — клетки чернеют, и только потом следующий экран.
    @State private var accepted = false
    @State private var shakes = 0
    /// Чьего ответа ждём.
    @State private var busy: LoginKind?
    @State private var trouble: LoginRefusal?
    @Environment(\.horizontalSizeClass) private var width
    /// Когда можно просить код ещё раз.
    @State private var again = Date.distantPast
    @State private var name = ""
    @State private var agreed = false
    /// Сколько раз нажали «Создать аккаунт» без галочки: под ней — что сделать.
    @State private var asked = 0
    @State private var joined = 0
    /// Куда прислать код; не выбирали — первый из подключённых.
    @State private var chosen: LoginChannel?
    @State private var picking: Picking?
    @State private var forward = true
    /// Заставка ушла, и дом с неё переехал на своё место.
    @State private var settled: Bool
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Picking: String, Identifiable { case country, guest; var id: String { rawValue } }

    init(_ purpose: Purpose, close: @escaping () -> Void = {}, done: @escaping (SignInResult) -> Void) {
        self.purpose = purpose
        self.close = close
        self.done = done
        var first = Step.ways, kind = LoginKind.phone
        if case .link(let way) = purpose { first = .contact; kind = way }
        let countries = PhoneCountry.offered(LoginCenter.shared.state.ways?.countries)
        _phone = State(initialValue: PhoneInput(country: .start(region: Locale.current.region?.identifier, among: countries)))
        _settled = State(initialValue: purpose != .first || AppLaunch.done || ScreenshotMode.active || UIAccessibility.isReduceMotionEnabled)
        #if DEBUG
        if let sample = SignInRoute.sample {
            (first, kind) = (sample.step, sample.kind)
            sample.fill(&_phone, &_mail, &_code, &_trouble, &_name)
            _chosen = State(initialValue: sample.via)
            _agreed = State(initialValue: sample.agreed)
        }
        #endif
        _step = State(initialValue: first)
        _kind = State(initialValue: kind)
    }

    private var countries: [PhoneCountry] { PhoneCountry.offered(login.state.ways?.countries) }
    private var channels: [LoginChannel] { login.state.channels }
    private var via: LoginChannel { chosen.flatMap { channels.contains($0) ? $0 : nil } ?? channels[0] }
    private var whole: Bool { kind == .phone ? phone.isWhole : MailInput.isWhole(mail) }
    private var contact: String { kind == .phone ? phone.shown : mail }
    private var linking: Bool { if case .link = purpose { return true } else { return false } }

    private var figure: RulerFigure {
        switch step {
        case .ways, .welcome: return .house
        case .contact, .code: return kind == .email ? .letter : .phone
        case .name: return .line
        case .ready: return .tick
        }
    }

    var body: some View {
        GeometryReader { box in
            let tight = isTight(box.size.height)
            ScrollViewReader { line in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: spot(box.size.height)).anchorPreference(key: RulerSpot.self, value: .bounds) { $0 }
                        page(tight).id(step).transition(turning)
                            .opacity(settled ? 1 : 0).offset(y: settled ? 0 : 26)
                    }
                    .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, step == .ways ? 4 : tight ? 8 : 20)
                    .readableWidth(440)
                    .frame(minHeight: step == .ways ? box.size.height : nil, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottom.padding(.horizontal, 24).padding(.vertical, step == .ways ? 0 : 12).readableWidth(440)
                        // Крупный шрифт с клавиатурой: страница прокручивается под кнопкой, а не сквозь неё.
                        .background { if step == .name || step == .contact, typeSize.isBig { EntryLook.sun.ignoresSafeArea() } }
                }
                // Клавиатура поднялась, и места всё равно мало — показываем галочку, а не заголовок.
                .onChange(of: box.size.height) { _, _ in if tight { showConsent(line) } }
                .onChange(of: asked) { _, now in if now > 0 { showConsent(line) } }
            }
        }
        .overlayPreferenceValue(RulerSpot.self) { spot in
            GeometryReader { box in
                if let spot { RulerDrawing(pose: pose(box, spot)) }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { top }
        .background { EntryBackdrop() }
        .foregroundStyle(EntryLook.ink)
        .tint(EntryLook.ink)
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .holdsScreen(busy != nil)
        .sheet(item: $picking) { sheet in
            switch sheet {
            case .country: CountrySheet(countries: countries, picked: phone.country) { phone.move(to: $0); focused = true }
            case .guest: GuestSheet { done(.guest) }
            }
        }
        .onAppear { KeyboardHelper.paused = true }
        .onDisappear { KeyboardHelper.paused = false }
        .task { await settle() }
        .task(id: step) { await arrive() }
    }

    // MARK: Метр

    private struct RulerSpot: PreferenceKey {
        static let defaultValue: Anchor<CGRect>? = nil
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }

    /// Крупный шрифт, и половину экрана заняла клавиатура: метр и заголовок уступают место полю и тому, что под ним.
    private func isTight(_ height: CGFloat) -> Bool { typeSize.isBig && height < 600 }

    /// Сколько места метру: на первом экране и в конце он главный, над полем — знак того, что вводим.
    private func spot(_ height: CGFloat) -> CGFloat {
        switch step {
        case .ways: return min(max(height - 500, 124), 280)
        case .welcome: return min(max(height - 400, 110), 240)
        case .ready: return min(max(height * 0.42, 150), 330)
        // Под именем ещё и согласие: на низком экране метр уступает ему место.
        case .name where height < 430 || isTight(height): return 26
        case .contact where isTight(height): return 52
        case .contact, .code, .name: return min(max(height * 0.23, 52), 104)
        }
    }

    private func pose(_ box: GeometryProxy, _ spot: Anchor<CGRect>) -> RulerPose {
        guard !settled else { return figure.pose(in: box[spot]) }
        // Ровно там, где стоит дом заставки: она растворяется, а он остаётся.
        let zoom = UIDevice.current.userInterfaceIdiom == .pad ? LaunchMark.pad : 1
        let low = LaunchMark.houseTop + LaunchMark.houseHeight / 2 - LaunchMark.height / 2
        return RulerFigure.house.pose(base: LaunchMark.base * zoom, x: box.size.width / 2, y: box.size.height / 2 + low * zoom)
    }

    private func settle() async {
        guard !settled else { return }
        await AppLaunch.shown()
        // Заставка растворяется четверть секунды: до тех пор дом стоит, иначе он двоится.
        try? await Task.sleep(for: .milliseconds(240))
        withAnimation(.spring(response: 0.7, dampingFraction: 0.84)) { settled = true }
    }

    private var turning: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .offset(x: forward ? 56 : -56).combined(with: .opacity), removal: .opacity)
    }

    // MARK: Верх: назад и беда на экране способов

    private var top: some View {
        VStack(spacing: 10) {
            HStack {
                if step == .contact || step == .code || (step == .ways && purpose == .profile) {
                    Button { Haptics.tap(); back() } label: {
                        Image(systemName: step == .ways ? "xmark" : "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(EntryLook.ink)
                            .frame(width: 44, height: 44).background(EntryLook.plate, in: Circle()).contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .disabled(busy != nil)
                    .accessibilityLabel(Text(step == .ways ? "Закрыть" : "Назад"))
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            if step == .ways, width != .regular { troubleCard }
        }
        .padding(.horizontal, 18).padding(.top, 4)
        .readableWidth(480)
    }

    /// Что не так со входом: на телефоне — сверху, на iPad — над кнопками, чтобы не закрывать знак.
    @ViewBuilder private var troubleCard: some View {
        if let trouble {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle.fill").font(.title3).foregroundStyle(EntryLook.danger).accessibilityHidden(true)
                Text(verbatim: trouble.text.held).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background { EntryCard() }
            .onTapGesture { withAnimation { self.trouble = nil } }
            .transition(width == .regular ? .opacity : .move(edge: .top).combined(with: .opacity))
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Страницы

    @ViewBuilder private func page(_ tight: Bool) -> some View {
        switch step {
        case .ways: ways
        case .contact: contactPage(tight)
        case .code: codePage
        case .name: namePage(tight)
        case .ready: heading(LoginWelcome.done(UserName.clean(name)), "Аккаунт создан".tr)
        case .welcome: welcomePage
        }
    }

    /// Заголовок и строка под ним — уже переведены. `tight` — места мало: каждая в одну строку.
    private func heading(_ title: String, _ note: String, tight: Bool = false) -> some View {
        VStack(spacing: tight ? 2 : 7) {
            Text(verbatim: title.held).maketFont(31, .bold, relativeTo: .largeTitle).tracking(-1.1).accessibilityAddTraits(.isHeader)
            Text(verbatim: note.held).font(.body).foregroundStyle(EntryLook.soft)
        }
        .lineLimit(tight ? 1 : nil).minimumScaleFactor(tight ? 0.6 : 1)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }

    @ViewBuilder private var problem: some View {
        if let trouble {
            // Что случилось и что делать — каждое своей строкой.
            Text(verbatim: trouble.text.replacingOccurrences(of: ". ", with: ".\n")).font(.headline).foregroundStyle(EntryLook.danger)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity).padding(.top, 14)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Способы

    private func offers(_ kind: LoginKind) -> Bool { login.state.offers(kind, trial: AppChannel.current != "appstore") }

    private var ways: some View {
        VStack(spacing: 0) {
            Text(verbatim: Brand.name).maketFont(40, .heavy, relativeTo: .largeTitle).tracking(-1.7).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, 8).accessibilityAddTraits(.isHeader)
            Text(verbatim: "Весь ремонт — в телефоне".tr.held).font(.title3).foregroundStyle(EntryLook.soft).multilineTextAlignment(.center).padding(.top, 3)
            Spacer(minLength: 22)
            if width == .regular { troubleCard.padding(.bottom, 14) }
            VStack(spacing: 10) {
                if offers(.apple) {
                    way(.apple) { EntryButtonFace(title: "Продолжить с Apple", symbol: "applelogo", look: .apple, busy: busy == .apple) }
                }
                if offers(.google) {
                    way(.google) { EntryButtonFace(title: "Продолжить с Google", look: .white, busy: busy == .google) }
                }
                if offers(.apple) || offers(.google) {
                    HStack(spacing: 10) {
                        if offers(.phone) { way(.phone) { EntryButtonFace(title: "Телефон", symbol: "iphone", look: .plate) } }
                        if offers(.email) { way(.email) { EntryButtonFace(title: "Почта", symbol: "envelope", look: .plate) } }
                    }
                } else {
                    if offers(.phone) { way(.phone) { EntryButtonFace(title: "Продолжить по номеру", symbol: "iphone") } }
                    if offers(.email) { way(.email) { EntryButtonFace(title: "Продолжить по почте", symbol: "envelope", look: offers(.phone) ? .plate : .main) } }
                }
            }
            if purpose == .first {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { withoutAccount }
                    VStack(spacing: 0) { withoutAccount }
                }
                .padding(.top, 6)
            }
            legal.padding(.top, purpose == .first ? 4 : 14)
        }
    }

    private func way(_ kind: LoginKind, @ViewBuilder _ face: () -> EntryButtonFace) -> some View {
        Button { Haptics.tap(); choose(kind) } label: { face() }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .disabled(busy != nil)
    }

    @ViewBuilder private var withoutAccount: some View {
        EntryLink(title: "Войти как гость") { picking = .guest }.fixedSize().frame(maxWidth: .infinity)
        EntryLink(title: "По приглашению") { done(.invited) }.fixedSize().frame(maxWidth: .infinity)
    }

    private var legal: some View {
        VStack(spacing: 2) {
            Text("Продолжая, вы принимаете")
            HStack(spacing: 5) {
                Link(destination: BillingView.termsURL) { Text("условия").underline().frame(minHeight: 32) }
                if let privacy = BillingView.privacyURL {
                    Text("и")
                    Link(destination: privacy) { Text("политику данных").underline().frame(minHeight: 32) }
                }
            }
        }
        .font(.footnote).foregroundStyle(EntryLook.soft)
    }

    // MARK: Номер или почта

    private func contactPage(_ tight: Bool) -> some View {
        VStack(spacing: 0) {
            heading((kind == .phone ? "Ваш номер" : "Ваша почта").tr, (kind == .phone ? "Пришлём код из шести цифр" : "Пришлём код в письме").tr, tight: tight)
            Group { if kind == .phone { phoneField } else { mailField } }.padding(.top, tight ? 12 : 20)
            if kind == .phone, channels.count > 1 { channelPicker.padding(.top, 14) }
            problem
        }
    }

    private var phoneField: some View {
        EntryField(marks: phone.country.length, filled: Double(phone.digits.count) / Double(max(phone.country.length, 1))) {
            HStack(spacing: 12) {
                Button { Haptics.tap(); focused = false; picking = .country } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: phone.country.flag).font(.system(size: 25))
                        Text(verbatim: "+" + phone.country.code).maketFont(21, .semibold, digits: true).lineLimit(1).fixedSize()
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(EntryLook.grey)
                    }
                    .frame(minHeight: 46).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text("Страна"))
                .accessibilityValue(Text(verbatim: phone.country.name() + ", +" + phone.country.code))
                Rectangle().fill(EntryLook.line).frame(width: 1.5, height: 34)
                TextField(text: Binding { phone.pretty } set: { phone.type($0, among: countries); trouble = nil },
                          prompt: Text(verbatim: phone.country.pretty(String(repeating: "0", count: phone.country.length))).foregroundStyle(Color(white: 0.74))) { Text("Номер телефона") }
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .focused($focused)
                    .maketFont(26, .bold, relativeTo: .title2, digits: true)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private var mailField: some View {
        EntryField(marks: 10, filled: MailInput.isWhole(mail) ? 1 : min(0.8, Double(mail.count) / 22)) {
            TextField(text: Binding { mail } set: { mail = MailInput.clean($0); trouble = nil }, prompt: Text(verbatim: "имя@почта.ru".tr).foregroundStyle(Color(white: 0.74))) { Text("Почта") }
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit { if whole { send() } }
                .focused($focused)
                .maketFont(22, .bold, relativeTo: .title2)
                .minimumScaleFactor(0.6)
        }
    }

    /// Все способы в одну строку и на крупном шрифте: вторая строка пряталась под кнопкой.
    private var channelPicker: some View {
        HStack(spacing: 8) {
            ForEach(channels, id: \.self) { channel in
                let on = channel == via
                Button { Haptics.selection(); chosen = channel; trouble = nil } label: {
                    Text(channel.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? Color.white : EntryLook.ink)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? EntryLook.ink : EntryLook.plate, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Куда прислать код"))
    }

    // MARK: Код

    private var codePage: some View {
        VStack(spacing: 0) {
            heading(kind == .phone ? via.codeTitle : "Код из письма".tr, contact)
            cells.padding(.top, 20)
            problem
            if trouble?.needsNewCode != true { repeatCode.padding(.top, 8) }
            if kind == .phone, channels.count > 1 {
                if let hint = via.hint { Text(verbatim: hint).font(.subheadline).foregroundStyle(EntryLook.soft).multilineTextAlignment(.center) }
                EntryLink(title: "Прислать по-другому", underlined: true) { turn(to: .contact, forward: false) }.disabled(busy != nil)
            }
            if kind == .email {
                Text("Письма нет — проверьте «Спам».").font(.subheadline).foregroundStyle(EntryLook.soft).multilineTextAlignment(.center)
            }
        }
    }

    private var repeatCode: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let left = Int(again.timeIntervalSince(clock.date).rounded(.up))
            if left > 0 {
                Text(verbatim: String(format: "Новый код через %@".tr, String(format: "%d:%02d", left / 60, left % 60)))
                    .font(.body.monospacedDigit()).foregroundStyle(EntryLook.soft).frame(minHeight: 44)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                EntryLink(title: "Отправить ещё раз", underlined: true) { send() }.disabled(busy != nil)
            }
        }
    }

    /// Шесть клеток, а под ними — обычное поле: код из сообщения iPhone подставляет сам, «Вставить» и VoiceOver работают как везде.
    private var cells: some View {
        let digits = Array(code), shape = RoundedRectangle(cornerRadius: 15, style: .continuous), wrong = trouble != nil && code.isEmpty
        return ZStack {
            HStack(spacing: 8) {
                ForEach(0..<LoginCode.length, id: \.self) { index in
                    let next = focused && index == digits.count
                    Text(verbatim: index < digits.count ? String(digits[index]) : "")
                        .maketFont(29, .bold, relativeTo: .title, digits: true).minimumScaleFactor(0.6)
                        .foregroundStyle(accepted ? EntryLook.sun : EntryLook.ink)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(accepted ? EntryLook.ink : Color.white, in: shape)
                        .overlay { shape.strokeBorder(wrong ? EntryLook.danger : next ? EntryLook.ink : Color.clear, lineWidth: 2.5) }
                        .shadow(color: Color(red: 0.43, green: 0.27, blue: 0).opacity(0.2), radius: 8, y: 7)
                }
            }
            .modifier(Shake(turns: Double(shakes)))
            .accessibilityHidden(true)
            TextField(text: $code, prompt: Text(verbatim: " ")) { Text("Код из шести цифр") }
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .font(.system(size: 24))
                .foregroundStyle(Color.clear).tint(Color.clear)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 62)
                .contentShape(Rectangle())
                .disabled(busy != nil || accepted || trouble?.needsNewCode == true)
                .accessibilityLabel(Text("Код из шести цифр"))
                .onChange(of: code) { _, value in
                    let clean = LoginCode.typed(value)
                    if clean != value { code = clean; return }
                    if !clean.isEmpty, trouble != nil { trouble = nil }
                    if clean.count == LoginCode.length { check() }
                }
        }
        .animation(.easeOut(duration: 0.15), value: code)
        .animation(.easeOut(duration: 0.2), value: accepted)
    }

    /// Неверный код: клетки качают головой.
    private struct Shake: ViewModifier, Animatable {
        var turns: Double
        var animatableData: Double {
            get { turns }
            set { turns = newValue }
        }
        func body(content: Content) -> some View { content.offset(x: 8 * sin(turns * .pi * 6)) }
    }

    // MARK: Имя и «С возвращением»

    private func namePage(_ tight: Bool) -> some View {
        VStack(spacing: 0) {
            heading("Как к вам обращаться?".tr, "Так вас увидят мастера и близкие".tr, tight: tight)
            EntryField(marks: 10, filled: Double(name.count) / 4) {
                TextField(text: $name, prompt: Text("Имя").foregroundStyle(Color(white: 0.74))) { Text("Имя") }
                    .textContentType(.givenName)
                    .submitLabel(.done)
                    .focused($focused)
                    .maketFont(26, .bold, relativeTo: .title2)
            }
            .padding(.top, tight ? 12 : 20)
            if typeSize.isBig { consent.padding(.top, tight ? 6 : 14).id(Self.consentID) }
        }
    }

    private static let consentID = "consent"

    private func showConsent(_ line: ScrollViewProxy) {
        guard step == .name else { return }
        // Следующим кадром: прокрутка уже знает, сколько места оставила клавиатура.
        DispatchQueue.main.async { withAnimation(reduceMotion ? nil : .snappy) { line.scrollTo(Self.consentID, anchor: .bottom) } }
    }

    /// Согласие стоит над кнопкой и не прячется за клавиатурой: без него аккаунт не создать. На крупном шрифте —
    /// под полем: внизу вместе с кнопкой оно ложилось на имя.
    private var consent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.selection(); agreed.toggle(); withAnimation(.snappy) { asked = 0 } } label: {
                HStack(spacing: 12) {
                    let box = RoundedRectangle(cornerRadius: 9, style: .continuous)
                    box.fill(agreed ? EntryLook.ink : Color.white.opacity(0.75)).frame(width: 28, height: 28)
                        .overlay { if asked > 0 { box.strokeBorder(EntryLook.danger, lineWidth: 2.5) } }
                        .overlay { if agreed { Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(EntryLook.sun) } }
                    Text("Согласен на обработку персональных данных").font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityAddTraits(agreed ? .isSelected : [])
            if asked > 0 {
                Text("Поставьте галочку").font(.subheadline.weight(.semibold)).foregroundStyle(EntryLook.danger).padding(.leading, 40)
            }
            if let privacy = BillingView.privacyURL {
                Link(destination: privacy) { Text("Политика данных").underline() }.font(.subheadline).foregroundStyle(EntryLook.soft)
                    .frame(minHeight: 40).padding(.leading, 40)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var welcomePage: some View {
        VStack(spacing: 0) {
            heading(LoginWelcome.title(login.me?.name ?? ""), (joined > 0 ? "Кредиты с этого iPhone — уже в аккаунте" : "Всё на месте").tr)
            HStack(alignment: .top, spacing: 8) {
                ForEach(numbers, id: \.label) { item in
                    VStack(spacing: 2) {
                        Text(verbatim: item.value).maketFont(28, .bold, relativeTo: .title, digits: true).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.6)
                        Text(verbatim: item.label).font(.subheadline).foregroundStyle(EntryLook.grey).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 18)
            .background { EntryCard() }
            .padding(.top, 22)
            problem
        }
    }

    private var numbers: [(value: String, label: String)] {
        var items: [(value: String, label: String)] = []
        let count = store.ownObjects + keeper.missing
        if count > 0 { items.append((String(count), "объекты".tr)) }
        if let credits = BillingCenter.shared.me?.credits { items.append((String(credits), "кредиты".tr)) }
        items.append((String(login.me?.phones ?? 1), "телефоны".tr))
        return items
    }

    // MARK: Низ экрана

    @ViewBuilder private var bottom: some View {
        switch step {
        case .ways, .ready: EmptyView()
        case .contact: button("Получить код", on: whole) { send() }
        case .code: if trouble?.needsNewCode == true { button("Отправить новый код", on: true) { send() } }
        case .name:
            VStack(spacing: 6) {
                if !typeSize.isBig { consent }
                button("Создать аккаунт", on: true) { if agreed { finishName() } else { askConsent() } }
            }
        case .welcome:
            VStack(spacing: 6) {
                button(keeper.missing == 0 ? "Продолжить" : "Открыть мои объекты", on: true) { openObjects() }
                if trouble != nil, busy == nil { EntryLink(title: "Потом") { done(.known) } }
            }
        }
    }

    private func button(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        EntryButton(title: title, busy: busy != nil, action: action).disabled(!on || busy != nil)
    }

    // MARK: Действия

    private func back() {
        switch step {
        case .code: turn(to: .contact, forward: false)
        case .contact where !linking: turn(to: .ways, forward: false)
        default: close()
        }
    }

    private func turn(to next: Step, forward: Bool = true) {
        self.forward = forward
        focused = false
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86)) {
            trouble = nil
            step = next
        }
        code = ""
        accepted = false
    }

    /// Экран открылся: курсор — в поле, галочка — на миг.
    private func arrive() async {
        switch step {
        case .contact, .code, .name:
            guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return }
            focused = true
        case .ready:
            guard !ScreenshotMode.active, (try? await Task.sleep(for: .seconds(1.3))) != nil else { return }
            done(.new)
        case .welcome: await keeper.look(store)
        case .ways: break
        }
    }

    private func choose(_ way: LoginKind) {
        guard busy == nil else { return }
        withAnimation { trouble = nil }
        guard !way.byCode else { kind = way; return turn(to: .contact) }
        busy = way
        Task {
            defer { busy = nil }
            do {
                let (answer, called) = try await login.enter(with: way, link: false)
                finish(answer, way, called)
            } catch is PartnerSignIn.Closed {
            } catch { fail(error) }
        }
    }

    private func send() {
        guard whole, busy == nil else { return }
        busy = kind
        Task {
            defer { busy = nil }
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
        guard let sent, busy == nil, !accepted, code.count == LoginCode.length else { return }
        busy = kind
        Task {
            defer { busy = nil }
            do {
                let answer = try await login.enter(sent.id, code: code, link: linking)
                accepted = true
                Haptics.success()
                try? await Task.sleep(for: .milliseconds(420))
                finish(answer, kind, "")
            } catch { fail(error) }
        }
    }

    private func finish(_ answer: LoginDone, _ way: LoginKind, _ called: String) {
        joined = answer.joinedCredits ?? 0
        store.track("login_\(way.rawValue)_\(answer.status)")
        switch answer.status {
        case "linked": focused = false; done(.linked)
        case "new":
            name = UserName.clean(UserDefaults.standard.string(forKey: MaketUserName.key) ?? "")
            if name.isEmpty { name = UserName.clean(called) }
            turn(to: .name)
        default: turn(to: .welcome)
        }
    }

    private func fail(_ error: Error) {
        Haptics.warning()
        code = ""
        let refusal = error as? LoginRefusal ?? LoginRefusal(text: "Сервер не ответил.".tr)
        withAnimation(.snappy) { trouble = refusal }
        if step == .code, !reduceMotion { withAnimation(.linear(duration: 0.4)) { shakes += 1 } }
        UIAccessibility.post(notification: .announcement, argument: refusal.text)
        if step != .ways { focused = step == .contact || !refusal.needsNewCode }
    }

    /// Без галочки не создаём, но и не молчим: говорим, что сделать, и показываем где.
    private func askConsent() {
        Haptics.warning()
        withAnimation(.snappy) { asked += 1 }
        UIAccessibility.post(notification: .announcement, argument: "Поставьте галочку".tr)
    }

    /// Имя — по желанию; связь пропала — уйдёт при следующем запуске.
    private func finishName() {
        let clean = UserName.clean(name)
        if !clean.isEmpty {
            UserDefaults.standard.set(clean, forKey: MaketUserName.key)
            Task { try? await login.rename(clean) }
        }
        Haptics.success()
        turn(to: .ready)
    }

    private func openObjects() {
        guard keeper.missing > 0 else { return done(.known) }
        busy = kind
        trouble = nil
        Task {
            await keeper.refresh(store, force: true)
            busy = nil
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
            Text("Страна").maketFont(27, .bold, relativeTo: .title).tracking(-0.9).accessibilityAddTraits(.isHeader)
            field
            ScrollView {
                if shown.isEmpty {
                    Text("Такой страны нет. Попробуйте код, например +374.").font(.body).foregroundStyle(EntryLook.grey)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                LazyVStack(spacing: 0) {
                    ForEach(shown) { country in
                        row(country)
                        if country != shown.last { Divider().overlay(EntryLook.line).padding(.leading, 44) }
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 22).padding(.top, 26)
        .foregroundStyle(EntryLook.ink)
        .background(Color.white.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(EntryLook.grey).accessibilityHidden(true)
            TextField(text: $query, prompt: Text("Название или код").foregroundStyle(EntryLook.grey)) { Text("Название или код") }
                .font(.body).tint(EntryLook.ink)
                .focused($searching).submitLabel(.search).autocorrectionDisabled()
            if !query.isEmpty {
                Button { Haptics.tap(); query = "" } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить поиск"))
            }
        }
        .padding(.leading, 15).padding(.trailing, 4)
        .frame(minHeight: 52)
        .background(Color(red: 0.945, green: 0.945, blue: 0.933), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
    }

    private func row(_ country: PhoneCountry) -> some View {
        Button { Haptics.selection(); choose(country); dismiss() } label: {
            HStack(spacing: 14) {
                Text(verbatim: country.flag).font(.system(size: 26)).frame(width: 30)
                Text(verbatim: country.name()).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                if country == picked { Image(systemName: "checkmark").font(.subheadline.weight(.bold)) }
                Spacer(minLength: 8)
                Text(verbatim: "+" + country.code).font(.body.monospacedDigit()).foregroundStyle(EntryLook.grey)
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityAddTraits(country == picked ? .isSelected : [])
    }
}

// MARK: - «Войти как гость»

struct GuestSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let enter: () -> Void

    var body: some View {
        EntrySheet(title: "Войти как гость") {
            line("checkmark", "Все функции открыты сразу", bright: true)
            line("lock", "Объекты хранятся только на этом iPhone. Потеряете его — потеряете и их")
            line("icloud", "Войти можно позже: сделанное перейдёт в аккаунт")
        } actions: {
            EntryButton(title: "Продолжить как гость") { dismiss(); enter() }
            EntryButton(title: "Вернуться ко входу", look: .quiet) { dismiss() }
        }
        .presentationDetents(typeSize > .xxLarge ? [.large] : [.height(440), .large])
    }

    private func line(_ symbol: String, _ text: String, bright: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.headline).frame(width: 42, height: 42)
                .background(bright ? EntryLook.sun : Color(red: 0.945, green: 0.945, blue: 0.933), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            Text(verbatim: text.tr.held).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
