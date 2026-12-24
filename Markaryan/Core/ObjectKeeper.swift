import CryptoKit
import SwiftUI

/// Копии объектов в аккаунте: решения — `AccountObjects`, запросы и состав копии — те же, что у «Поделиться» (`ObjectSync`).
@MainActor final class ObjectKeeper: ObservableObject {
    static let shared = ObjectKeeper()
    private static let marksKey = "account.objects"
    /// «Хранить объекты в аккаунте»: включено, пока человек не выключил.
    static let offKey = "account.objectsOff"

    /// Когда всё последний раз сошлось с сервером.
    @Published private(set) var syncedAt: Date?
    @Published private(set) var working = false
    /// Почему не сохранилось; уже переведено.
    @Published private(set) var trouble: String?
    /// Объектов аккаунта, которых здесь ещё нет.
    @Published private(set) var missing = 0

    private var marks: [String: AccountObjects.Mark] {
        didSet { if marks != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(marks), forKey: Self.marksKey) } }
    }
    private var remote: [AccountObjects.Remote] = []
    private var pending: Task<Void, Never>?
    private var looked = Date.distantPast

    private init() {
        marks = UserDefaults.standard.data(forKey: Self.marksKey).flatMap { try? JSONDecoder().decode([String: AccountObjects.Mark].self, from: $0) } ?? [:]
    }

    var on: Bool { LoginCenter.shared.me != nil && !UserDefaults.standard.bool(forKey: Self.offKey) && !ScreenshotMode.active }

    // MARK: Когда

    /// Открыли приложение. Не чаще раза в минуту.
    func refresh(_ store: AppStore, force: Bool = false) async {
        guard on, !working, force || Date().timeIntervalSince(looked) > 60 else { return }
        looked = Date()
        working = true
        defer { working = false }
        guard await look(store) else { return }
        let steps = AccountObjects.steps(remote: remote, local: locals(store, prints: true), marks: marks)
        var failed = false, added: [UUID] = []
        for step in steps {
            guard on else { return }
            do {
                switch step {
                case .add(let item):
                    if let id = try await add(item, store) { added.append(id) }
                case .exchange(let id): try await exchange(id, store)
                case .gone(let id): marks[id.uuidString]?.gone = true
                }
            } catch let error as ObjectRefusal {
                failed = true
                trouble = error.message
                if error.refusal == .busy { break }
            } catch { failed = true }
        }
        if !failed { trouble = nil; syncedAt = Date() }
        missing = AccountObjects.missing(remote: remote, local: locals(store, prints: false))
        if let first = added.first { store.show(accountObject: first) }
    }

    /// Поправили объект: отправить, когда человек остановится.
    func changed(_ store: AppStore) {
        guard on else { return }
        pending?.cancel()
        pending = Task { [weak store] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let store else { return }
            pending = nil
            await refresh(store, force: true)
        }
    }

    /// Уходят из приложения, а последняя правка ещё не отправлена.
    var hasWork: Bool { pending != nil && on }
    func finish(_ store: AppStore) async {
        guard hasWork else { return }
        pending?.cancel()
        pending = nil
        for _ in 0..<40 where working { try? await Task.sleep(for: .milliseconds(500)) }
        await refresh(store, force: true)
    }

    /// Объект удалили с iPhone: копии в аккаунте тоже не нужно. Нет связи — удалится, когда появится.
    func removed(_ id: UUID) {
        guard let mark = marks.removeValue(forKey: id.uuidString), !mark.gone else { return }
        drop([mark.code])
    }

    /// Объектом поделились по коду.
    func shares(_ id: UUID) { marks[id.uuidString] = nil }

    /// Вышли из аккаунта: объекты остаются на iPhone, а отметки были о чужом теперь аккаунте.
    func forget() {
        pending?.cancel()
        pending = nil
        marks = [:]
        remote = []
        missing = 0
        syncedAt = nil
        trouble = nil
        looked = .distantPast
    }

    /// Выключатель: выключили — копии с сервера убираем.
    func turn(on value: Bool, _ store: AppStore) {
        UserDefaults.standard.set(!value, forKey: Self.offKey)
        objectWillChange.send()
        if value {
            Task { await refresh(store, force: true) }
        } else {
            let codes = marks.values.filter { !$0.gone }.map(\.code)
            forget()
            drop(codes)
        }
    }

    private func drop(_ codes: [String]) {
        guard !codes.isEmpty else { return }
        let center = ObjectAccessCenter.shared
        center.place(codes.map { AccessClosing(kind: .everyone, object: nil, code: $0, title: "") })
        Task { await center.finish() }
    }

    // MARK: Что

    private func locals(_ store: AppStore, prints: Bool) -> [AccountObjects.Local] {
        store.objects.map { object in
            let shared = ObjectSync.code(object.id) != nil, blank = store.isSpare(object)
            let print = prints && !shared && !blank ? store.workspaceSnapshot(object.id).flatMap { try? Self.packed($0).print } ?? "" : ""
            return AccountObjects.Local(id: object.id, shared: shared, blank: blank, removed: MaketObjectArchive.shared.isTrashed(object.id), print: print)
        }
    }

    /// Что лежит в аккаунте. false — сервер не ответил.
    @discardableResult
    func look(_ store: AppStore) async -> Bool {
        do {
            let json = try await ObjectSync.request("v1/login/objects", method: "GET")
            let list = try JSONSerialization.data(withJSONObject: json["objects"] ?? [])
            remote = try JSONDecoder().decode([AccountObjects.Remote].self, from: list)
            missing = AccountObjects.missing(remote: remote, local: locals(store, prints: false))
            return true
        } catch {
            trouble = (error as? ObjectRefusal)?.message
            return false
        }
    }

    private static func packed(_ object: ProjectWorkspace) throws -> (json: Any, print: String) {
        let json = try ObjectSync.payload(object)
        let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        return (json, SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined())
    }

    private func add(_ item: AccountObjects.Remote, _ store: AppStore) async throws -> UUID? {
        if item.isShared {
            try await ObjectSync.join(item.code, store: store, opens: false)
            return item.object
        }
        let json = try await ObjectSync.request("v1/objects/\(item.code)", method: "GET")
        guard let object = ObjectSync.decode(json["workspace"]) else { throw ClaudeError.badResponse }
        store.replaceWorkspace(object)
        let saved = store.workspaceSnapshot(object.id) ?? object
        marks[object.id.uuidString] = .init(code: item.code, version: json["version"] as? Int ?? item.version, print: (try? Self.packed(saved).print) ?? "")
        return object.id
    }

    private func exchange(_ id: UUID, _ store: AppStore) async throws {
        let key = id.uuidString
        if marks[key] == nil {
            guard let copy = remote.first(where: { $0.object == id }) else {
                guard let local = store.workspaceSnapshot(id) else { return }
                let packed = try Self.packed(local)
                let json = try await ObjectSync.request("v1/objects", method: "POST", body: ["workspace": packed.json])
                guard let code = json["code"] as? String else { throw ClaudeError.badResponse }
                marks[key] = .init(code: code, version: json["version"] as? Int ?? 1, print: packed.print)
                return
            }
            // Объект есть и там, и здесь, а как он туда попал, этот iPhone не помнит: сначала слить.
            marks[key] = .init(code: copy.code, version: 0, print: "")
        }
        for _ in 0..<3 {
            guard let mark = marks[key], let local = store.workspaceSnapshot(id) else { return }
            let packed = try Self.packed(local)
            let json: [String: Any]
            do {
                json = try await ObjectSync.request("v1/objects/\(mark.code)", method: "PUT", body: ["baseVersion": mark.version, "workspace": packed.json])
            } catch let error as ObjectRefusal where error.refusal.lost != nil {
                marks[key]?.gone = true
                return
            }
            // Пока шёл запрос, объект могли удалить, а из аккаунта — выйти.
            guard on, marks[key] != nil else { return }
            let version = json["version"] as? Int ?? mark.version
            if json["conflict"] as? Bool == true, let other = ObjectSync.decode(json["workspace"]) {
                store.replaceWorkspace(ObjectSync.merge(local: store.workspaceSnapshot(id) ?? local, remote: other))
                marks[key]?.version = version
                continue
            }
            marks[key]?.version = version
            marks[key]?.print = packed.print
            return
        }
    }
}

extension AppStore {
    /// Объекты аккаунта пришли на новый iPhone: открыть первый из них вместо пустого, а пустой, который приложение завело само, убрать.
    func show(accountObject id: UUID) {
        guard isActiveObjectBlank, projectWorkspaces.contains(where: { $0.id == id }) else { return }
        let spare = objects.filter { $0.id != id && isSpare($0) }.map(\.id)
        selectProject(id)
        spare.forEach(deleteObject)
    }
}
