import SwiftUI

// MARK: - «Аккаунт»: вход, способы входа, объекты в аккаунте, выход
// Гостю — кнопки входа (только работающие), вошедшему — его номер и почта. Удаление — в «Данные и аккаунт». Путь входа — SignInView.swift.

struct AccountView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var login = LoginCenter.shared
    @ObservedObject private var keeper = ObjectKeeper.shared
    @State private var way: Way?
    @State private var leaving = false
    @State private var busy = false
    @State private var trouble: String?

    /// Что открыто поверх: вход или новый способ.
    private struct Way: Identifiable {
        let kind: LoginKind
        let link: Bool
        var id: String { kind.rawValue }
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
        .task {
            await login.refresh()
            await keeper.refresh(store)
        }
        .fullScreenCover(item: $way) { way in
            SignInFlow(way.kind, link: way.link) { self.way = nil } done: { _ in
                self.way = nil
                Task { await keeper.refresh(store, force: true) }
            }
            .environmentObject(store)
        }
        .confirmationDialog(Text("Выйти из аккаунта?"), isPresented: $leaving, titleVisibility: .visible) {
            Button("Выйти на этом iPhone") { leave(everywhere: false) }
            if (login.me?.phones ?? 1) > 1 { Button("Выйти на всех телефонах", role: .destructive) { leave(everywhere: true) } }
            Button("Остаться", role: .cancel) {}
        } message: {
            Text("Кредиты и покупки останутся в аккаунте, объекты — и в нём, и на этом iPhone.")
        }
    }

    // MARK: Гость

    @ViewBuilder private var guest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Один аккаунт на всех телефонах".tr.held).maketFont(30, .semibold, relativeTo: .largeTitle).tracking(-0.9).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "Пароля нет: пришлём код. Всё, что вы уже сделали, останется.".tr.held).font(.body).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 2)
        if login.state.works {
            VStack(spacing: 10) {
                if login.state.hasPhone { MaketButton(title: "Войти по номеру", icon: "iphone", fill: true) { way = Way(kind: .phone, link: false) } }
                if login.state.hasMail { MaketButton(title: "Войти по почте", icon: "envelope", primary: !login.state.hasPhone, fill: true) { way = Way(kind: .email, link: false) } }
            }
        } else {
            MaketActionGroup { MaketActionRowLabel(symbol: "wifi.exclamationmark", title: "Вход сейчас недоступен", detail: "проверьте интернет и загляните позже", chevron: false) }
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
                MaketAvatarTile(letter: UserName.letter(own: me.name, signer: "") ?? "", size: 64)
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
        MaketActionGroup {
            row(.phone, me, last: false)
            row(.email, me, last: true)
        }
        objects
        MaketActionGroup {
            if me.phones > 1 {
                MaketActionRowLabel(symbol: "iphone.gen3", title: "Телефоны", detail: "где открыт этот аккаунт", value: String(me.phones), chevron: false, separator: true)
            }
            Button { Haptics.tap(); leaving = true } label: {
                MaketActionRowLabel(symbol: "rectangle.portrait.and.arrow.right", title: "Выйти", detail: "объекты на iPhone останутся", chevron: false, separator: true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(busy)
            PlaceRow(.privacy, "trash", "Удалить аккаунт", "и всё, что хранит сервер", last: true)
        }
    }

    @ViewBuilder private func row(_ kind: LoginKind, _ me: LoginPerson, last: Bool) -> some View {
        let shown = me.shown(kind), open = login.state.has(kind)
        let label = MaketActionRowLabel(symbol: kind == .phone ? "iphone" : "envelope", title: kind == .phone ? "Телефон" : "Почта",
                                        detail: shown ?? (kind == .phone ? "не добавлен" : "не добавлена").tr,
                                        value: open ? (shown == nil ? "Добавить" : "Изменить").tr : nil, chevron: open, separator: !last)
        if open {
            Button { Haptics.tap(); way = Way(kind: kind, link: true) } label: { label }.buttonStyle(PressScaleStyle(scale: 0.98))
        } else if shown != nil {
            label
        }
    }

    private var objects: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding { !UserDefaults.standard.bool(forKey: ObjectKeeper.offKey) } set: { Haptics.selection(); keeper.turn(on: $0, store) }) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Хранить объекты в аккаунте").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Комнаты, деньги и работы. Фото и файлы — только на iPhone.").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let line { Text(verbatim: line).font(.subheadline).foregroundStyle(keeper.trouble == nil ? Theme.muted : Theme.danger).fixedSize(horizontal: false, vertical: true) }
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

    private func leave(everywhere: Bool) {
        busy = true
        trouble = nil
        Task {
            defer { busy = false }
            // Последние правки — в аккаунт, пока он ещё открыт.
            await keeper.finish(store)
            do {
                try await login.leave(everywhere: everywhere)
                Haptics.success()
            } catch {
                Haptics.warning()
                trouble = (error as? LoginRefusal)?.text ?? "Сервер не ответил.".tr
            }
        }
    }
}

#if DEBUG
// MARK: - Снимки экрана

/// «sign-in-phone», «-via» (куда прислать код), «-telegram», «-mail», «-code», «-wrong», «-tries», «-name», «-welcome», «-guest» — шаги входа; «account», «account-guest»,
/// «account-off» — страница. Данные вымышленные, сервер не спрашиваем.
struct SignInRoute: View {
    struct Sample {
        var step = SignInFlow.Step.contact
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

    static let ways = LoginState.Ways(phone: true, email: true)
    static let manyWays = LoginState.Ways(phone: true, email: true, channels: ["telegram", "whatsapp", "sms"])
    static let anna = LoginPerson(name: "Анна", phones: 2, ways: [.init(kind: "phone", shown: "+7 900 ••• •• 67")])

    let route: String
    @EnvironmentObject private var store: AppStore

    init(route: String) {
        self.route = route
        var sample = Sample(phone: "9001234567", mail: "anna@mail.ru")
        switch route {
        case "sign-in-phone": sample.phone = "900123"
        case "sign-in-code": sample.step = .code; sample.code = "27"
        case "sign-in-via": sample.via = .whatsapp
        case "sign-in-telegram": sample.step = .code; sample.via = .telegram
        case "sign-in-wrong": sample.step = .code; sample.trouble = LoginRefusal(code: "wrong", text: "Код не подошёл.".tr + " " + String(format: "Осталось попыток: %lld".tr, 4), left: 4)
        case "sign-in-tries": sample.step = .code; sample.trouble = LoginRefusal(code: "tries", text: "Пять ошибок подряд. Запросите новый код.".tr, left: 0)
        case "sign-in-name": sample.step = .name; sample.name = "Анна"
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
        case "sign-in-start": Theme.background.ignoresSafeArea().fullScreenCover(isPresented: .constant(true)) { MaketOnboardingView {}.environmentObject(store) }
        case "sign-in-country": Color.black.ignoresSafeArea().sheet(isPresented: .constant(true)) { CountrySheet(countries: PhoneCountry.all, picked: PhoneCountry.all[3]) { _ in } }
        case "sign-in-guest": Color.black.ignoresSafeArea().sheet(isPresented: .constant(true)) { GuestSheet {} }
        // Как в приложении — поверх остального: часы белые и в светлой теме.
        default:
            Theme.background.ignoresSafeArea().fullScreenCover(isPresented: .constant(true)) {
                SignInFlow(route == "sign-in-mail" ? .email : .phone) {} done: { _ in }.environmentObject(store)
            }
        }
    }
}
#endif
