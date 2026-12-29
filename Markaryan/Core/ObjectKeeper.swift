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
    /// Объектов, чьи копии удалили на другом телефоне: в аккаунте их больше нет.
    @Published private(set) var dropped = 0

    private var marks: [String: AccountObjects.Mark] {
        didSet { if marks != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(marks), forKey: Self.marksKey) } }
    }
    private var remote: [AccountObjects.Remote] = []
    /// Копии удалённых объектов, которые ждали закрытия, пока шёл список.
    private var closing = Set<String>()
    private var pending: Task<Void, Never>?
    private var looked = Date.distantPast
    /// Пока шёл обмен, просили ещё раз: последней правки он мог не застать.
    private var again = false

    private init() {
        marks = UserDefaults.standard.data(forKey: Self.marksKey).flatMap { try? JSONDecoder().decode([String: AccountObjects.Mark].self, from: $0) } ?? [:]
    }

    var on: Bool { LoginCenter.shared.me != nil && !UserDefaults.standard.bool(forKey: Self.offKey) && !ScreenshotMode.active }

    // MARK: Когда

    /// Открыли приложение. Не чаще раза в минуту. `force` — отправить и последнюю правку: обмен уже идёт — следом ещё один.
    func refresh(_ store: AppStore, force: Bool = false) async {
        guard on, force || Date().timeIntervalSince(looked) > 60 else { return }
        if working {
            again = again || force
            while working, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            return
        }
        working = true
        defer { working = false }
        repeat {
            again = false
            await pass(store)
        } while again && on
    }

    private func pass(_ store: AppStore) async {
        looked = Date()
        guard await look(store) else { return }
        // Копий нет ни одной: так сервер отвечает и гостю — вдруг из аккаунта вышли на другом телефоне.
        if remote.isEmpty, !marks.isEmpty, await !LoginCenter.shared.trustsGone() { return }
        let here = Set(store.objects.map(\.id).filter { !MaketObjectArchive.shared.isTrashed($0) })
        if await ObjectAccessCenter.shared.spare(Set(remote.filter { $0.object.map(here.contains) == true }.map(\.code))) {
            guard await look(store) else { return }
        }
        let steps = AccountObjects.steps(remote: remote, local: await printed(store), marks: marks, closing: closing)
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
            } catch {
                failed = true
                trouble = error.localizedDescription
            }
        }
        if !failed { trouble = nil; syncedAt = Date() }
        missing = AccountObjects.missing(remote: remote, local: locals(store), closing: closing)
        dropped = here.filter { marks[$0.uuidString]?.gone == true }.count
        // Законченное и убранное открывать первым незачем.
        if let first = added.first(where: { !MaketObjectArchive.shared.contains($0) }) ?? added.first { store.show(accountObject: first) }
    }

    /// Удалённое на другом телефоне снова хранить в аккаунте.
    func keepDropped(_ store: AppStore) {
        marks = marks.filter { !$0.value.gone }
        Task { await refresh(store, force: true) }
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
        dropped = 0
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

    private func locals(_ store: AppStore) -> [AccountObjects.Local] {
        store.objects.map { object in
            AccountObjects.Local(id: object.id, shared: ObjectSync.code(object.id) != nil, blank: store.isSpare(object), removed: MaketObjectArchive.shared.isTrashed(object.id))
        }
    }

    /// То же с отпечатками: каждый объект кодируется целиком, поэтому по одному и не на главном потоке (`packed`).
    private func printed(_ store: AppStore) async -> [AccountObjects.Local] {
        var list = locals(store)
        for index in list.indices where !list[index].shared && !list[index].blank {
            guard let object = store.workspaceSnapshot(list[index].id) else { continue }
            list[index].print = (try? await Self.packed(object).print) ?? ""
        }
        return list
    }

    /// Что лежит в аккаунте. false — сервер не ответил.
    @discardableResult
    func look(_ store: AppStore) async -> Bool {
        do {
            let center = ObjectAccessCenter.shared, waiting = center.closingCodes
            let json = try await ObjectSync.request("v1/login/objects", method: "GET")
            let list = try JSONSerialization.data(withJSONObject: json["objects"] ?? [])
            remote = try JSONDecoder().decode([AccountObjects.Remote].self, from: list)
            closing = waiting.union(center.closingCodes)
            missing = AccountObjects.missing(remote: remote, local: locals(store), closing: closing)
            return true
        } catch {
            trouble = (error as? ObjectRefusal)?.refusal == .busy ? "Сохраним, как только появится связь.".tr : (error as? ObjectRefusal)?.message ?? "Сервер не ответил.".tr
            return false
        }
    }

    /// Своя копия: то же, что уходит по коду, и отметка «в архиве» — другим людям она ни к чему.
    private static func packed(_ object: ProjectWorkspace) async throws -> (json: Any, print: String) {
        var json = try await ObjectSync.payload(object, .account)
        if var body = json as? [String: Any], let mark = MaketObjectArchive.shared.mark(object.id) {
            body[AccountObjects.Shelf.key] = mark.json
            json = body
        }
        return (json, try await print(json))
    }

    nonisolated private static func print(_ json: Any) async throws -> String {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        return SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func learnArchive(_ id: UUID, _ workspace: Any?) {
        MaketObjectArchive.shared.learn(id, AccountObjects.Shelf(json: (workspace as? [String: Any])?[AccountObjects.Shelf.key]))
    }

    private func add(_ item: AccountObjects.Remote, _ store: AppStore) async throws -> UUID? {
        if item.isShared {
            try await ObjectSync.join(item.code, store: store, opens: false)
            return item.object
        }
        let json = try await ObjectSync.request("v1/objects/\(item.code)", method: "GET")
        if ObjectCopyKind.read(json["workspace"]) == .code {
            try await ObjectSync.join(item.code, store: store, opens: false)
            return item.object
        }
        guard let object = await ObjectSync.decode(json["workspace"]) else { throw ObjectRefusal(refusal: .other, message: ObjectSync.unreadable) }
        store.replaceWorkspace(object)
        Self.learnArchive(object.id, json["workspace"])
        ObjectAccessCenter.shared.heard(EstimateNote.read(json["workspace"]), object: object.id)
        let saved = store.workspaceSnapshot(object.id) ?? object
        marks[object.id.uuidString] = .init(code: item.code, version: json["version"] as? Int ?? item.version, print: (try? await Self.packed(saved).print) ?? "")
        return object.id
    }

    private func exchange(_ id: UUID, _ store: AppStore) async throws {
        // Пока шли другие объекты, этим могли поделиться по коду: дальше он обменивается сам.
        guard ObjectSync.code(id) == nil else { return }
        let key = id.uuidString, copy = remote.first { $0.object == id }
        if marks[key] == nil || copy != nil && copy?.code != marks[key]?.code {
            guard let copy else {
                guard let local = store.workspaceSnapshot(id) else { return }
                let packed = try await Self.packed(local)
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
            let packed = try await Self.packed(local)
            let json: [String: Any]
            do {
                json = try await ObjectSync.request("v1/objects/\(mark.code)", method: "PUT", body: ["baseVersion": mark.version, "workspace": packed.json])
            } catch let error as ObjectRefusal where error.refusal.lost != nil {
                marks[key]?.gone = true
                return
            }
            let conflict = json["conflict"] as? Bool == true, other = conflict ? await ObjectSync.decode(json["workspace"]) : nil
            // Пока шёл запрос, объект могли удалить, а из аккаунта — выйти.
            guard on, marks[key] != nil else { return }
            // Им поделились по коду с другого своего телефона.
            if conflict, ObjectCopyKind.read(json["workspace"]) == .code { return try await ObjectSync.join(mark.code, store: store, opens: false) }
            let version = json["version"] as? Int ?? mark.version
            if conflict {
                guard let other else { throw ObjectRefusal(refusal: .other, message: ObjectSync.unreadable) }
                store.replaceWorkspace(ObjectSync.merge(local: store.workspaceSnapshot(id) ?? local, remote: other, json: json["workspace"]))
                Self.learnArchive(id, json["workspace"])
                ObjectAccessCenter.shared.heard(EstimateNote.read(json["workspace"]), object: id)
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
