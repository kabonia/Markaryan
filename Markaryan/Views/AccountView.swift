import SwiftUI

// MARK: - «Аккаунт»: вход, способы входа, объекты в аккаунте, выход
// Гостю — кнопка входа, вошедшему — его номер, почта, Apple и Google. Удаление — в «Данные и аккаунт». Путь входа — SignInView.swift.

struct AccountView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openPlace) private var open
    @ObservedObject private var login = LoginCenter.shared
    @ObservedObject private var keeper = ObjectKeeper.shared
    @State private var entering: Entering?
    @State private var leaving = false
    /// Выключают «Хранить объекты в аккаунте».
    @State private var removing = false
    /// Перед выходом последние правки в аккаунт не ушли; `everywhere` — откуда выходили.
    @State private var unsaved = false
    @State private var everywhere = false
    @State private var busy = false
    @State private var asking = false
    @State private var trouble: String?
    /// Есть снятое «Без объекта»: в аккаунт оно не уходит.
    @State private var loose = false

    /// Что открыто поверх: вход или новый способ.
    private struct Entering: Identifiable {
        let purpose: SignInView.Purpose
        var id: String { if case .link(let kind) = purpose { return kind.id } else { return "enter" } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let me = login.me { signedIn(me) } else { guest }
                if let trouble { Text(verbatim: trouble).font(.headline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle(Text("Аккаунт"))
        .helperScreen("Аккаунт")
        .holdsScreen(busy)
        .interactiveDismissDisabled(busy)
        .onAppear { loose = !store.looseContents().isEmpty }
        .task {
            await login.refresh()
            await keeper.refresh(store)
        }
        .fullScreenCover(item: $entering) { entering in
            SignInView(entering.purpose) { self.entering = nil } done: { _ in
                self.entering = nil
                Task { await keeper.refresh(store, force: true) }
            }
            .environmentObject(store)
        }
        .confirmationDialog(Text("Выйти из аккаунта?"), isPresented: $leaving, titleVisibility: .visible) {
            Button("Выйти на этом iPhone") { leave(everywhere: false) }
            if (login.me?.phones ?? 1) > 1 { Button("Выйти на всех телефонах", role: .destructive) { leave(everywhere: true) } }
            Button(TaskCenter.shared.running.isEmpty ? "Остаться".tr : "Подождать".tr, role: .cancel) {}
        } message: {
            Text(verbatim: leaveNote)
        }
        .confirmationDialog(Text("Убрать объекты из аккаунта?"), isPresented: $removing, titleVisibility: .visible) {
            Button("Убрать", role: .destructive) { keeper.turn(on: false, store) }
            Button("Оставить", role: .cancel) {}
        } message: {
            Text("Копии сотрутся для всех телефонов аккаунта. На iPhone объекты останутся.")
        }
        .alert("Правки не сохранились в аккаунте", isPresented: $unsaved) {
            Button("Повторить") { leave(everywhere: everywhere) }
            Button("Выйти всё равно", role: .destructive) { leave(everywhere: everywhere, anyway: true) }
            Button("Остаться", role: .cancel) {}
        } message: {
            Text("На этом iPhone они останутся, а на других телефонах их не будет.")
        }
    }

    /// Что считается прямо сейчас и где после выхода окажутся объекты: хранение выключено или сорвалось — только здесь.
    private var leaveNote: String {
        let work = TaskCenter.shared.running.map(\.title).joined(separator: ", "), stored = keeper.on && keeper.trouble == nil && keeper.dropped == 0
        let objects = stored ? "Кредиты и покупки останутся в аккаунте, объекты — и в нём, и на этом iPhone." : "Кредиты и покупки останутся в аккаунте, объекты — только на этом iPhone."
        return (work.isEmpty ? "" : String(format: "Сейчас работает ИИ: %@. Выйдете — результат останется в аккаунте.".tr, work) + "\n") + objects.tr
    }

    // MARK: Гость

    @ViewBuilder private var guest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Один аккаунт на всех телефонах".tr.held).maketFont(30, .semibold, relativeTo: .largeTitle).tracking(-0.9).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "Пароля нет. Всё, что вы уже сделали, останется.".tr.held).font(.body).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 2)
        if login.state.works {
            PrimaryButton(title: "Войти", icon: "person.crop.circle") { entering = Entering(purpose: .profile) }
        } else {
            MaketActionGroup {
                MaketActionRow(symbol: "wifi.exclamationmark", title: "Вход сейчас недоступен", detail: "проверьте интернет", value: asking ? "Проверяем…" : "Повторить", chevron: false) {
                    asking = true
                    Task { await login.refresh(); asking = false }
                }
            }
        }
        MaketActionGroup {
            MaketActionRowLabel(symbol: "building.2", title: "Объекты", detail: "комнаты, деньги и работы откроются на новом телефоне", chevron: false, separator: true)
            MaketActionRowLabel(symbol: "circle.circle", title: "Кредиты и покупки", detail: "один баланс на всех телефонах", chevron: false, separator: true)
            MaketActionRowLabel(symbol: "photo.on.rectangle", title: "Фото и файлы", detail: "остаются на этом iPhone", chevron: false)
        }
    }

    // MARK: Вошёл

    @ViewBuilder private func signedIn(_ me: LoginPerson) -> some View {
        PlaceLink(place: .requisites) {
            HStack(spacing: 14) {
                ProfileFaceTile(letter: UserName.letter(own: me.name, signer: "") ?? "", size: 64)
                Text(verbatim: me.name.isEmpty ? "Как к вам обращаться?".tr : me.name).maketFont(27, .semibold, relativeTo: .title).tracking(-0.8)
                    .foregroundStyle(Theme.ink).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "pencil").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).background(Theme.panel, in: Circle()).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Изменить имя и реквизиты"))

        Text("Способы входа").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).padding(.top, 6).accessibilityAddTraits(.isHeader)
        let kinds = LoginKind.allCases.filter { login.state.has($0) || me.shown($0) != nil }
        MaketActionGroup { ForEach(kinds) { row($0, me, last: $0 == kinds.last) } }
        objects
        MaketActionGroup {
            if me.phones > 1 {
                MaketActionRowLabel(symbol: "iphone.gen3", title: "Телефоны", detail: "где открыт этот аккаунт", value: String(me.phones), chevron: false, separator: true)
            }
            Button { Haptics.tap(); leaving = true } label: {
                MaketActionRowLabel(symbol: "rectangle.portrait.and.arrow.right", title: busy ? "Подождите…" : "Выйти", detail: "объекты на iPhone останутся", chevron: false, separator: true)
                    .overlay(alignment: .trailing) { if busy { ProgressView() } }
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(busy)
            PlaceRow(.privacy, "trash", "Удалить аккаунт", "и всё, что хранит сервер", last: true)
        }
    }

    /// Номер и почту можно сменить, Apple и Google — только добавить: у них человек один.
    /// На крупном шрифте вместо «Изменить» — стрелка: иначе номер рвётся на две строки.
    @ViewBuilder private func row(_ kind: LoginKind, _ me: LoginPerson, last: Bool) -> some View {
        let shown = me.shown(kind), open = login.state.has(kind) && (shown == nil || kind.byCode)
        let label = MaketActionRowLabel(symbol: Self.symbol(kind), title: kind.title, detail: shown.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") } ?? (kind == .email ? "не добавлена" : "не добавлен").tr,
                                        value: open && (shown == nil || !typeSize.isBig) ? (shown == nil ? "Добавить" : "Изменить").tr : nil, chevron: open, separator: !last)
        if open {
            Button { Haptics.tap(); add(kind) } label: { label }.buttonStyle(PressScaleStyle(scale: 0.98)).disabled(busy)
        } else {
            label
        }
    }

    private static func symbol(_ kind: LoginKind) -> String {
        switch kind {
        case .phone: return "iphone"
        case .email: return "envelope"
        case .apple: return "applelogo"
        case .google: return "g.circle"
        }
    }

    private func add(_ kind: LoginKind) {
        guard !kind.byCode else { return entering = Entering(purpose: .link(kind)) }
        busy = true
        trouble = nil
        Task {
            defer { busy = false }
            do {
                _ = try await login.enter(with: kind, link: true)
                Haptics.success()
            } catch is PartnerSignIn.Closed {
            } catch {
                Haptics.warning()
                trouble = (error as? LoginRefusal)?.text ?? "Сервер не ответил.".tr
            }
        }
    }

    private var objects: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding { !UserDefaults.standard.bool(forKey: ObjectKeeper.offKey) } set: { Haptics.selection(); if $0 { keeper.turn(on: true, store) } else { removing = true } }) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Хранить объекты в аккаунте").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Комнаты, деньги, работы и команда. Фото, файлы, сметы, участок и «Мои мастера» — только на iPhone.").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let line { Text(verbatim: line).font(.subheadline).foregroundStyle(keeper.trouble == nil ? Theme.muted : Theme.danger).fixedSize(horizontal: false, vertical: true) }
            if keeper.dropped > 0 {
                Text(verbatim: String(format: "Удалены на другом телефоне, хранятся только здесь: %lld".tr, keeper.dropped)).font(.subheadline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                MaketLink("Снова хранить в аккаунте", chevron: false) { keeper.keepDropped(store) }
            }
            if keeper.on, loose {
                Text("Сделанное без объекта в аккаунт не сохраняется").font(.subheadline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                MaketLink("Перенести в объект", chevron: false) { open(.library(AppStore.looseWorkID)) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 68)
        .softCard(radius: 22)
    }

    private var line: String? {
        if keeper.working { return "Сохраняем…".tr }
        if let trouble = keeper.trouble { return trouble }
        return keeper.syncedAt.map { String(format: "Сохранено %@".tr, ObjectPeople.when($0)) }
    }

    private func leave(everywhere: Bool, anyway: Bool = false) {
        busy = true
        trouble = nil
        self.everywhere = everywhere
        Task {
            defer { busy = false }
            if !anyway, await !login.sendLast(store) { unsaved = true; return }
            do {
                try await login.leave(everywhere: everywhere)
                HelperCenter.shared.worked("login-leave")
                Haptics.success()
            } catch {
                Haptics.warning()
                // Сообщением поверх приложения: окно могли уже закрыть.
                HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "login-leave", title: "Выйти не получилось".tr,
                                                   text: (error as? LoginRefusal)?.text ?? "Сервер не ответил.".tr, buttons: [.retry], at: Date())) { leave(everywhere: everywhere, anyway: anyway) }
            }
        }
    }
}

#if DEBUG
// MARK: - Снимки экрана

/// «sign-in-start» — способы, «-codes» (только номер и почта), «-trouble», «-phone», «-via» (куда прислать код), «-telegram», «-mail», «-code», «-wrong», «-tries», «-name», «-ready»,
/// «-welcome», «-guest», «-country» — шаги входа; «account», «account-guest», «account-off» — страница. Данные вымышленные, сервер не спрашиваем.
struct SignInRoute: View {
    struct Sample {
        var step = SignInView.Step.contact
        var kind = LoginKind.phone
        var agreed = false
        var phone = "", mail = "", code = "", name = ""
        var trouble: LoginRefusal?
        var via: LoginChannel?

        func fill(_ phone: inout State<PhoneInput>, _ mail: inout State<String>, _ code: inout State<String>, _ trouble: inout State<LoginRefusal?>, _ name: inout State<String>) {
            phone = State(initialValue: PhoneInput(country: PhoneCountry.all[0], digits: self.phone))
            mail = State(initialValue: self.mail)
            code = State(initialValue: self.code)
            trouble = State(initialValue: self.trouble)
            name = State(initialValue: self.name)
        }
    }
    nonisolated(unsafe) static var sample: Sample?

    static let ways = LoginState.Ways(phone: true, email: true, apple: true, google: "demo")
    static let manyWays = LoginState.Ways(phone: true, email: true, channels: ["telegram", "whatsapp", "sms"])
    static let anna = LoginPerson(name: "Анна", phones: 2, ways: [.init(kind: "phone", shown: "+7 900 ••• •• 67"), .init(kind: "apple", shown: "an•••@icloud.com")])

    let route: String
    @EnvironmentObject private var store: AppStore

    init(route: String) {
        self.route = route
        var sample = Sample(phone: "9001234567", mail: "anna@mail.ru")
        switch route {
        case "sign-in-start": sample.step = .ways
        case "sign-in-trouble": sample.step = .ways; sample.trouble = LoginRefusal(text: "Нет связи с сервером. Проверьте интернет и повторите.".tr)
        case "sign-in-mail": sample.kind = .email
        case "sign-in-phone": sample.phone = "900123"
        case "sign-in-code": sample.step = .code; sample.code = "27"
        case "sign-in-via": sample.via = .whatsapp
        case "sign-in-telegram": sample.step = .code; sample.via = .telegram
        case "sign-in-wrong": sample.step = .code; sample.trouble = LoginRefusal(code: "wrong", text: "Код не подошёл.".tr + " " + String(format: "Осталось попыток: %lld".tr, 4), left: 4)
        case "sign-in-tries": sample.step = .code; sample.trouble = LoginRefusal(code: "tries", text: "Пять ошибок подряд. Запросите новый код.".tr, left: 0)
        case "sign-in-name": sample.step = .name; sample.name = "Анна"; sample.agreed = true
        case "sign-in-ready": sample.step = .ready; sample.name = "Анна"
        case "sign-in-welcome": sample.step = .welcome
        default: break
        }
        Self.sample = sample
        let person = ["account", "account-profile", "sign-in-welcome"].contains(route) ? Self.anna : nil
        LoginCenter.shared.show(LoginState(ways: route == "account-off" ? nil : ["sign-in-via", "sign-in-telegram"].contains(route) ? Self.manyWays : Self.ways, me: person))
    }

    var body: some View {
        switch route {
        case "account", "account-guest", "account-off": NavigationStack { AccountView() }
        case "account-profile", "account-profile-guest": NavigationStack { MaketProfileView() }
        case "sign-in-country": Color.black.ignoresSafeArea().sheet(isPresented: .constant(true)) { CountrySheet(countries: PhoneCountry.all, picked: PhoneCountry.all[3]) { _ in } }
        case "sign-in-guest": Color.black.ignoresSafeArea().sheet(isPresented: .constant(true)) { GuestSheet {} }
        // Как в приложении — поверх остального: часы белые и в светлой теме.
        default:
            Theme.background.ignoresSafeArea().fullScreenCover(isPresented: .constant(true)) { SignInView(.first) { _ in }.environmentObject(store) }
        }
    }
}
#endif
