import Foundation
import UIKit

// MARK: - Совместный доступ: супруг видит и правит тот же объект
//
// Владелец создаёт код, второй человек открывает объект по нему. Правки сливаются по одной записи
// (ProjectWorkspace.merged, WorksSync.swift). Раньше они уходили и приходили, только пока открыта карточка доступа, хотя
// обещано «Правки одного видят все участники», — теперь сами: при входе в приложение, при открытии объекта и через
// несколько секунд после своей правки. Что именно увидит человек — ObjectAccess.swift.

@MainActor enum ObjectSync {
    static func code(_ id: UUID) -> String? { UserDefaults.standard.string(forKey: "objectShareCode.\(id.uuidString)") }
    static func version(_ id: UUID) -> Int { UserDefaults.standard.integer(forKey: "objectShareVersion.\(id.uuidString)") }
    /// Когда объект последний раз сошёлся с сервером (nil — ещё не синхронизировали или доступ выключен).
    static func syncedAt(_ id: UUID) -> Date? { UserDefaults.standard.object(forKey: "objectShareSynced.\(id.uuidString)") as? Date }
    private static func remember(_ id: UUID, code: String?, version: Int) {
        UserDefaults.standard.set(code, forKey: "objectShareCode.\(id.uuidString)")
        UserDefaults.standard.set(version, forKey: "objectShareVersion.\(id.uuidString)")
        if code == nil {
            UserDefaults.standard.removeObject(forKey: "objectShareSynced.\(id.uuidString)")
        } else {
            UserDefaults.standard.set(Date(), forKey: "objectShareSynced.\(id.uuidString)")
        }
    }

    private static func request(_ path: String, method: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером.") }
        var r = AIServerConfig.request(base, path, method: method, timeout: 60)
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ClaudeError.from(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, fallback: "Сервер не ответил.") }
        return json
    }

    /// Объект без фото (они остаются в телефоне) — в JSON для сервера. Из команды — только те, кого отметили
    /// «Видно участникам объекта», и без личных заметок; в задачах — без контактов исполнителей, которых не показали.
    private static func payload(_ w: ProjectWorkspace) throws -> Any {
        var copy = w
        copy.projectPhotos = []
        if let team = copy.team {
            // Отметка правки личного участника не уходит, вместо неё — «надгробие»: у соавтора участник, которого
            // сделали личным, пропадает, а не возвращается общим при следующем слиянии (у себя он остаётся — merged).
            var stamps = copy.stamps ?? [:]
            var buried = copy.deletedIDs ?? [:]
            for member in team where !member.shared {
                let key = ProjectWorkspace.SyncKey.team + member.id.uuidString
                if let stamp = stamps.removeValue(forKey: key) { buried[key] = max(buried[key] ?? .distantPast, stamp) }
            }
            copy.stamps = stamps.isEmpty ? nil : stamps
            copy.deletedIDs = buried.isEmpty ? nil : buried
            copy.team = team.filter(\.shared).map { member in
                var shared = member
                shared.note = nil
                return shared
            }
        }
        // Задачи: имя и контакты исполнителя уходят, только если это общий участник команды (или его нет в команде —
        // тогда имя, но без телефона и Telegram).
        let team = w.team ?? []
        func digits(_ s: String?) -> String { String((s ?? "").filter(\.isNumber).suffix(10)) }
        func handle(_ s: String?) -> String { (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" } }
        let sharedPhones = Set(team.filter(\.shared).map { digits($0.phone) }.filter { !$0.isEmpty })
        let sharedHandles = Set(team.filter(\.shared).map { handle($0.telegram) }.filter { !$0.isEmpty })
        let sharedNames = Set(team.filter(\.shared).map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        let privateNames = Set(team.filter { !$0.shared }.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        copy.tasks = copy.tasks.map { task in
            var t = task
            if !sharedPhones.contains(digits(t.assigneePhone)) { t.assigneePhone = nil }
            if !sharedHandles.contains(handle(t.assigneeTelegram)) { t.assigneeTelegram = nil }
            let name = t.assignee.trimmingCharacters(in: .whitespaces).lowercased()
            if privateNames.contains(name) && !sharedNames.contains(name) { t.assignee = "" }
            return t
        }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(copy))
    }
    private static func decode(_ any: Any?) -> ProjectWorkspace? {
        guard let any, let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(ProjectWorkspace.self, from: data)
    }

    /// Слить правки: у каждой позиции побеждает более поздняя правка, удаление новее правки убирает позицию
    /// (`ProjectWorkspace.merged`). Фото и личные участники команды остаются свои.
    static func merge(local: ProjectWorkspace, remote: ProjectWorkspace) -> ProjectWorkspace {
        ProjectWorkspace.merged(local: local, remote: remote)
    }

    static func share(_ id: UUID, store: AppStore) async throws -> String {
        guard let w = store.workspaceSnapshot(id) else { throw ClaudeError.api("Объект не найден.") }
        let json = try await request("v1/objects", method: "POST", body: ["workspace": try payload(w)])
        guard let code = json["code"] as? String else { throw ClaudeError.badResponse }
        remember(id, code: code, version: json["version"] as? Int ?? 1)
        return code
    }

    /// Открыть чужой объект по коду: он появится в «Мои объекты» и станет текущим.
    static func join(_ code: String, store: AppStore) async throws {
        let clean = code.uppercased().filter { $0.isLetter || $0.isNumber }
        let json = try await request("v1/objects/\(clean)", method: "GET")
        guard let remote = decode(json["workspace"]) else { throw ClaudeError.badResponse }
        let merged = store.workspaceSnapshot(remote.id).map { merge(local: $0, remote: remote) } ?? remote
        store.replaceWorkspace(merged)
        remember(remote.id, code: clean, version: json["version"] as? Int ?? 1)
        store.selectProject(remote.id)
    }

    /// Забрать правки другого человека и отправить свои.
    static func sync(_ id: UUID, store: AppStore) async throws {
        guard let code = code(id) else { return }
        for _ in 0..<3 {
            guard let local = store.workspaceSnapshot(id) else { return }
            // Эти правки уже уходят — отдельной отправки для них не нужно.
            pending.removeValue(forKey: id)?.cancel()
            let json = try await request("v1/objects/\(code)", method: "PUT", body: ["baseVersion": version(id), "workspace": try payload(local)])
            if json["conflict"] as? Bool == true, let remote = decode(json["workspace"]) {
                // Пока шёл запрос, здесь могли что-то поправить — сливаем с тем, что есть сейчас, а не с отправленным.
                let current = store.workspaceSnapshot(id) ?? local
                store.replaceWorkspace(merge(local: current, remote: remote))
                remember(id, code: code, version: json["version"] as? Int ?? 0)
                continue
            }
            remember(id, code: code, version: json["version"] as? Int ?? version(id))
            return
        }
    }

    // MARK: Само, без кнопки

    private static var busy = Set<UUID>()
    /// Правки, которые ещё не ушли, — у каждого объекта свои: человек мог поправить один и сразу открыть другой.
    private static var pending: [UUID: Task<Void, Never>] = [:]

    /// Обменяться правками общего объекта (nil — открытого). Без `force` — не чаще раза в минуту. Нет связи — молча:
    /// всё сохранено на iPhone и уйдёт в следующий раз.
    static func refresh(_ store: AppStore, object: UUID? = nil, force: Bool = false) async {
        guard !ScreenshotMode.active, let id = object ?? store.activeProjectID, code(id) != nil, !busy.contains(id) else { return }
        if !force, let last = syncedAt(id), Date().timeIntervalSince(last) < 60 { return }
        busy.insert(id)
        defer { busy.remove(id) }
        try? await sync(id, store: store)
    }

    /// Здесь что‑то поправили: отправить, когда человек остановится (15 секунд без новых правок).
    static func changed(_ store: AppStore) {
        guard !ScreenshotMode.active, let id = store.activeProjectID, code(id) != nil else { return }
        sendLater(id, store)
    }

    private static func sendLater(_ id: UUID, _ store: AppStore) {
        pending[id]?.cancel()
        pending[id] = Task { @MainActor [weak store] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let store else { return }
            pending[id] = nil
            // Обмен ещё идёт и этой правки мог не захватить — отправим следом.
            if busy.contains(id) { sendLater(id, store) } else { await refresh(store, object: id, force: true) }
        }
    }

    /// Уходят из приложения: недосланное — сейчас, пока iOS даёт на это время.
    static func leaving(_ store: AppStore) {
        let waiting = Array(pending.keys)
        guard !waiting.isEmpty else { return }
        for id in waiting { pending.removeValue(forKey: id)?.cancel() }
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        Task { @MainActor in
            for id in waiting { await refresh(store, object: id, force: true) }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    static func leave(_ id: UUID) async {
        guard let code = code(id) else { return }
        _ = try? await request("v1/objects/\(code)/leave", method: "POST", body: [:])
        remember(id, code: nil, version: 0)
    }

    /// Объект удалён на iPhone: закрыть доступ на сервере (владелец — объект удаляется, участник — выходит из него).
    /// Код берётся заранее: настройки объекта к этому времени уже стёрты.
    static func leave(code: String) async {
        _ = try? await request("v1/objects/\(code)/leave", method: "POST", body: [:])
    }
}
