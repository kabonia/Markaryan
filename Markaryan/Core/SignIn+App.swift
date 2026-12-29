import Foundation

/// Вход и аккаунт: одни на приложение. Последний ответ лежит в телефоне — без интернета профиль помнит, кто вошёл.
@MainActor
final class LoginCenter: ObservableObject {
    static let shared = LoginCenter()
    private static let key = "login.state"
    /// Имя, на котором этот iPhone и аккаунт сошлись последний раз.
    private static let nameKey = "login.name"
    /// Когда на этом iPhone вышли из аккаунта: начатое раньше осталось там.
    private static let leftKey = "login.leftAt"

    @Published private(set) var state: LoginState
    var me: LoginPerson? { state.me }

    private init() {
        state = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(LoginState.self, from: $0) } ?? LoginState()
    }

    private func keep(_ next: LoginState) {
        guard next != state else { return }
        state = next
        guard !ScreenshotMode.active else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(next), forKey: Self.key)
    }

    /// Способы входа и кто вошёл. Нет связи — остаётся прежний ответ, и это false.
    @discardableResult
    func refresh() async -> Bool {
        let before = state
        // Пока спрашивали, вошли или вышли — ответ уже не о том.
        guard !ScreenshotMode.active, let data = try? await ask("v1/login"), state == before,
              let fresh = try? JSONDecoder().decode(LoginState.self, from: data) else { return false }
        let had = state.me != nil
        keep(fresh)
        // Вышли на другом телефоне: «Выйти на всех».
        if had, fresh.me == nil { await left() }
        await matchNames()
        return true
    }

    /// Сервер ответил «такого нет» или «закрыто». То же он ответил бы гостю, поэтому вошедший сначала узнаёт, не вышли ли из аккаунта на
    /// другом телефоне. false — вышли или не узнать: ничего не закрываем и не забываем.
    func trustsGone() async -> Bool {
        guard me != nil else { return true }
        return await refresh() && me != nil
    }

    /// Имя меняют в «Имя и реквизиты» на любом телефоне: здесь его с прошлого раза не трогали — берём из аккаунта, поменяли — отправляем.
    private func matchNames() async {
        guard let me else { return }
        let own = UserName.clean(UserDefaults.standard.string(forKey: MaketUserName.key) ?? ""), last = UserDefaults.standard.string(forKey: Self.nameKey)
        if own == me.name || own == last || last == nil && !me.name.isEmpty { remember(me.name) } else { try? await rename(own) }
    }

    /// `via` — куда прислать код на номер.
    func send(_ kind: LoginKind, to value: String, via: LoginChannel) async throws -> LoginSent {
        let body = kind == .phone ? [kind.rawValue: value, "via": via.rawValue] : [kind.rawValue: value]
        return try JSONDecoder().decode(LoginSent.self, from: await ask("v1/login/code", body: body))
    }

    /// `link` — добавить способ к своему аккаунту, а не войти.
    func enter(_ id: String, code: String, link: Bool) async throws -> LoginDone {
        try await enter("v1/login/enter", ["id": id, "code": code, "link": link])
    }

    /// Вход через Apple или Google: их окно, потом наш сервер проверяет ответ. Окно закрыли — `PartnerSignIn.Closed`.
    func enter(with kind: LoginKind, link: Bool) async throws -> (done: LoginDone, name: String) {
        guard state.has(kind) || (state.ways == nil && kind == .apple) else { throw LoginRefusal(code: "off", text: Self.soon(kind)) }
        let answer = kind == .google ? try await PartnerSignIn.shared.google(state.ways?.google ?? "") : try await PartnerSignIn.shared.apple()
        var body: [String: Any] = ["kind": kind.rawValue, "token": answer.token, "nonce": answer.nonce, "name": answer.name, "link": link]
        if let code = answer.code { body["code"] = code }
        do {
            let done = try await enter("v1/login/partner", body)
            return (done, answer.name.isEmpty ? done.me?.name ?? "" : answer.name)
        } catch let refusal as LoginRefusal where refusal.code == "off" {
            throw LoginRefusal(code: "off", text: Self.soon(kind))
        }
    }

    private static func soon(_ kind: LoginKind) -> String {
        String(format: "Вход через %@ ещё подключаем. Войдите по номеру или почте.".tr, kind.title)
    }

    private func enter(_ path: String, _ body: [String: Any]) async throws -> LoginDone {
        let done = try JSONDecoder().decode(LoginDone.self, from: await ask(path, body: body))
        keep(LoginState(ways: state.ways, me: done.me))
        if body["link"] as? Bool != true { await changed() }
        return done
    }

    func rename(_ name: String) async throws {
        let clean = UserName.clean(name)
        let data = try await ask("v1/login/name", body: ["name": clean])
        keep(LoginState(ways: state.ways, me: (try? JSONDecoder().decode(LoginState.self, from: data))?.me ?? state.me))
        remember(clean)
    }

    func leave(everywhere: Bool) async throws {
        _ = try await ask("v1/login/leave", body: ["everywhere": everywhere])
        await left()
    }

    /// Последнее — в аккаунт, пока он ещё открыт: правки объектов и просьбы закрыть доступ, фото от мастеров. false — объекты сохранились не все.
    func sendLast(_ store: AppStore) async -> Bool {
        await ObjectSync.sendAll(store)
        await CrewInbox.shared.fetch()
        guard ObjectKeeper.shared.on else { return true }
        await ObjectKeeper.shared.refresh(store, force: true)
        return ObjectKeeper.shared.trouble == nil
    }

    /// Этот iPhone больше не в аккаунте: вышли из него или удалили его (`erased`). Объекты остаются, а доступ к общим был у аккаунта.
    func left(erased: Bool = false) async {
        keep(LoginState(ways: state.ways, me: nil))
        UserDefaults.standard.set(erased ? nil : Date(), forKey: Self.leftKey)
        ObjectKeeper.shared.forget()
        ObjectAccessCenter.shared.leftAccount(AppStore.main())
        await changed(erased: erased)
    }

    /// Начатое тогда осталось в аккаунте, из которого вышли: сервер отдаст его, когда войдут снова.
    func stayed(_ startedAt: Date) -> Bool {
        guard me == nil, let left = UserDefaults.standard.object(forKey: Self.leftKey) as? Date else { return false }
        return startedAt < left
    }

    /// Имя аккаунта — имя в приложении.
    private func remember(_ name: String) {
        for key in [MaketUserName.key, Self.nameKey] where UserDefaults.standard.string(forKey: key) != name { UserDefaults.standard.set(name, forKey: key) }
        if !name.isEmpty, !MemberName.asked { MemberName.save(name) }
    }

    /// Номер, под которым сервер ведёт этот iPhone, сменился: баланс, покупки, ссылки мастерам, запросы цен и обращения — заново.
    private func changed(erased: Bool = false) async {
        // Ссылки удалённого аккаунта закрыты на самом деле — это скажет обычный обмен.
        if !erased { CrewInbox.shared.changedPerson() }
        TenderCenter.shared.changedPerson()
        SupportCenter.shared.changedPerson()
        DocEstimateCenter.shared.resumeAll()
        Task { await CADJobCollector.refresh() }
        UserDefaults.standard.removeObject(forKey: Self.nameKey)
        await matchNames()
        await BillingCenter.shared.changedPerson()
        await BillingCenter.shared.resendUnfinished()
    }

    private func ask(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        guard let base = AIServerConfig.marketURL else { throw LoginRefusal(text: "Нет связи с сервером приложения.".tr) }
        var request = AIServerConfig.request(base, path, method: body == nil ? "GET" : "POST", timeout: 25)
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw LoginRefusal(text: "Нет связи с сервером. Проверьте интернет и повторите.".tr)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            var refusal = LoginRefusal.read(data, fallback: AIErrorText.server(data, status: status))
            // Этого адреса на сервере ещё нет — способ не подключён.
            if status == 404, refusal.code == nil { refusal.code = "off" }
            throw refusal
        }
        return data
    }

    #if DEBUG
    /// Для снимков экранов.
    func show(_ sample: LoginState) { state = sample }
    #endif
}
