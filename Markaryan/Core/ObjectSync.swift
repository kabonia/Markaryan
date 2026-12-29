import Combine
import Foundation
import UIKit

// MARK: - Совместный доступ: супруг видит и правит тот же объект
//
// Хозяин создаёт код, второй человек открывает объект по нему. Правки сливаются по одной записи (ProjectWorkspace.merged,
// WorksSync.swift) и уходят сами: при входе в приложение, при открытии объекта и через несколько секунд после своей правки.
// Что именно увидит человек — SharedObject.swift, кто видит объект и как закрыть доступ — ObjectPeople.swift (правила),
// `ObjectAccessCenter` ниже (сеть и память) и экран Views/WhoSeesView.swift.

/// Отказ сервера: причина — приложению, текст — человеку.
struct ObjectRefusal: LocalizedError {
    let refusal: AccessRefusal
    let message: String
    var errorDescription: String? { message }
}

/// Как человек подписан для других участников. Спрашиваем один раз — при входе по коду или при создании кода, — и только
/// по желанию; потом имя меняется в «Кто видит объект».
enum MemberName {
    private static let key = "object.memberName"

    /// Ответ человека: nil — ещё не спрашивали, пусто — решил не подписываться.
    static var answer: String? { UserDefaults.standard.string(forKey: key) }
    static var asked: Bool { answer != nil }
    /// Что поставить в поле заранее: своё имя, если он уже назвал его приложению.
    static var suggested: String {
        answer ?? ObjectPeople.cleanName(UserDefaults.standard.string(forKey: MaketUserName.key) ?? "")
    }
    static func save(_ text: String) {
        UserDefaults.standard.set(ObjectPeople.cleanName(text), forKey: key)
        ShoppingBuyer.name = answer ?? ""
    }
}

@MainActor enum ObjectSync {
    static func code(_ id: UUID) -> String? { UserDefaults.standard.string(forKey: "objectShareCode.\(id.uuidString)") }
    static func version(_ id: UUID) -> Int { UserDefaults.standard.integer(forKey: "objectShareVersion.\(id.uuidString)") }
    /// Когда объект последний раз сошёлся с сервером (nil — ещё не синхронизировали или доступ выключен).
    static func syncedAt(_ id: UUID) -> Date? { UserDefaults.standard.object(forKey: "objectShareSynced.\(id.uuidString)") as? Date }
    /// Когда сделан последний снимок объекта, который дошёл до сервера: что правили позже, другие ещё не видели.
    static func sentAt(_ id: UUID) -> Date? {
        UserDefaults.standard.object(forKey: "objectShareSent.\(id.uuidString)") as? Date ?? syncedAt(id)
    }
    /// Объект, в котором человек сейчас работает: номер уходит с новой ссылкой (заголовок X-Object-ID), и она видна в
    /// «Кто видит объект».
    nonisolated static var currentObject: String? { UserDefaults.standard.string(forKey: "activeProjectID") }

    /// `sent` — когда сделан снимок, который теперь есть и на сервере; nil — свои правки ещё не ушли.
    fileprivate static func remember(_ id: UUID, code: String?, version: Int, sent: Date? = nil) {
        UserDefaults.standard.set(code, forKey: "objectShareCode.\(id.uuidString)")
        // Дальше объект обменивается по коду сам: отметка о копии в аккаунте не нужна.
        if code != nil { ObjectKeeper.shared.shares(id) }
        UserDefaults.standard.set(version, forKey: "objectShareVersion.\(id.uuidString)")
        if code == nil {
            UserDefaults.standard.removeObject(forKey: "objectShareSynced.\(id.uuidString)")
            UserDefaults.standard.removeObject(forKey: "objectShareSent.\(id.uuidString)")
        } else {
            UserDefaults.standard.set(sent ?? sentAt(id) ?? .distantPast, forKey: "objectShareSent.\(id.uuidString)")
            UserDefaults.standard.set(Date(), forKey: "objectShareSynced.\(id.uuidString)")
        }
    }
    /// Объект снова нашёлся на сервере: код — на место, обмена ещё не было.
    fileprivate static func reconnect(_ id: UUID, code: String, sent: Date?) {
        remember(id, code: code, version: 0, sent: sent)
        UserDefaults.standard.removeObject(forKey: "objectShareSynced.\(id.uuidString)")
    }
    /// Код сменил хозяин: обмен идёт дальше, версия и время обмена — прежние.
    fileprivate static func adopt(code: String, for id: UUID) {
        guard self.code(id) != nil, self.code(id) != code else { return }
        UserDefaults.standard.set(code, forKey: "objectShareCode.\(id.uuidString)")
    }

    /// `base` — другой сервер (ссылки могут жить на сервере ИИ), `install` — прежний номер установки удалённого аккаунта.
    /// Не на главном потоке: объект с вариантами дизайна — мегабайты, экран на них замирал бы.
    nonisolated static func request(_ path: String, method: String, body: [String: Any]? = nil, query: [URLQueryItem] = [],
                                    base: URL? = nil, install: String? = nil) async throws -> [String: Any] {
        guard let base = base ?? AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером.") }
        var r = AIServerConfig.request(base, path, method: method, timeout: 60)
        if !query.isEmpty, let url = r.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
            r.url = parts.url
        }
        if let install { r.setValue(install, forHTTPHeaderField: "X-Install-ID") }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, status: Int
        do {
            let (received, response) = try await URLSession.shared.data(for: r)
            data = received
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch let error as URLError {
            if error.code == .cancelled { throw error }
            throw ObjectRefusal(refusal: .busy, message: AIErrorText.generic(0))
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard status == 200 else {
            throw ObjectRefusal(refusal: .read(status: status, json: json), message: AIErrorText.server(data, status: status, fallback: "Сервер не ответил."))
        }
        return json
    }

    /// Поля объекта, какие есть на самом деле («works.contracts» — внутри «Работ»): из них строится обещание «Увидит…».
    static let fields: Set<String> = {
        func names(_ value: Any) -> [String] { Mirror(reflecting: value).children.compactMap(\.label) }
        return Set(names(ProjectWorkspace()) + names(ObjectWorks()).map { "works." + $0 })
    }()

    /// Объект в JSON для сервера: без того, что по таблице SharedObject остаётся в телефоне. Из команды — только те, кого
    /// отметили «Видно участникам объекта», и без личных заметок; в задачах — без контактов исполнителей, которых не показали.
    static func payload(_ w: ProjectWorkspace) async throws -> Any {
        try await encode(w, estimate: ObjectAccessCenter.shared.estimateToSend(w.id))
    }

    nonisolated private static func encode(_ w: ProjectWorkspace, estimate: EstimateNote?) async throws -> Any {
        var copy = w
        copy.stampSpends()
        // Код домофона и у кого ключи — только на этом iPhone.
        copy.passport.entry = nil
        // Уверенность в типе объекта каждый iPhone считает сам.
        copy.passport.kindConfidence = nil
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
        guard let data = StoreFiles.encode(copy), var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.badResponse }
        for field in SharedObject.kept { json[field] = json[field] is [Any] ? [Any]() : nil }
        // Порядок отметок в множестве случайный: без него тот же объект выглядел бы изменённым.
        json["checklistDone"] = copy.checklistDone.sorted()
        if let estimate { json[EstimateNote.field] = estimate.json }
        return json
    }
    nonisolated static func decode(_ any: Any?) async -> ProjectWorkspace? {
        guard let any, let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(ProjectWorkspace.self, from: data)
    }

    /// Слить правки: у каждой позиции побеждает более поздняя правка, удаление новее правки убирает позицию
    /// (`ProjectWorkspace.merged`). Фото и личные участники команды остаются свои.
    static func merge(local: ProjectWorkspace, remote: ProjectWorkspace) -> ProjectWorkspace {
        ProjectWorkspace.merged(local: local, remote: remote)
    }

    static func share(_ id: UUID, store: AppStore) async throws -> String {
        store.signSpends(of: id)
        guard let w = store.workspaceSnapshot(id) else { throw ClaudeError.api("Объект не найден.") }
        let taken = Date()
        let json = try await request("v1/objects", method: "POST", body: named(["workspace": try await payload(w)]))
        guard let code = json["code"] as? String else { throw ClaudeError.badResponse }
        remember(id, code: code, version: json["version"] as? Int ?? 1, sent: taken)
        ObjectAccessCenter.shared.entered(id, code: code, owner: true, answer: json)
        return code
    }

    /// Имя едет вместе с кодом и правками, если человек его назвал: прежний сервер лишнее поле просто не заметит.
    private static func named(_ body: [String: Any]) -> [String: Any] {
        guard let name = MemberName.answer else { return body }
        return body.merging(["name": name]) { $1 }
    }

    /// Открыть чужой объект по коду: он появится в «Мои объекты» и станет текущим (`opens`).
    static func join(_ code: String, store: AppStore, opens: Bool = true) async throws {
        let entered = code.uppercased().filter { $0.isLetter || $0.isNumber }
        let json = try await request("v1/objects/\(entered)", method: "GET")
        guard let remote = await decode(json["workspace"]) else { throw ClaudeError.badResponse }
        // Ввели прежний код — сервер называет нынешний.
        let clean = json["code"] as? String ?? entered
        let owner = json["owner"] as? Bool ?? false
        var sent: Date? = Date()
        if store.workspaceSnapshot(remote.id) != nil {
            let link = try await connection(remote.id, entered: clean)
            // Пока спрашивали сервер, здесь могли что-то поправить — дальше без ожиданий, с тем, что есть сейчас.
            guard let local = store.workspaceSnapshot(remote.id) else { throw ClaudeError.api("Объект не найден.") }
            // Хозяин вернулся в свой аккаунт: что он поправил, пока был вне его, — такие же его правки.
            switch ObjectPeople.entrance(exists: true, connected: link.connected ?? (owner ? clean : nil), entered: clean, current: link.current, changed: unsent(local, remote)) {
            case .open, .merge:
                sent = nil
                store.replaceWorkspace(merge(local: local, remote: remote))
            case .adopt(let keepCopy):
                if keepCopy { try await keepOwnCopy(remote.id, store: store) }
                store.replaceWorkspace(adopted(remote, keeping: store.workspaceSnapshot(remote.id) ?? local))
            case .otherCode:
                if !owner { _ = try? await request("v1/objects/\(clean)/leave", method: "POST", body: [:]) }
                throw ObjectRefusal(refusal: .otherObject, message: "Этот объект у вас уже открыт с другим кодом. Сначала выйдите из него в «Кто видит объект».".tr)
            }
        } else {
            store.replaceWorkspace(remote)
        }
        ObjectAccessCenter.shared.heard(EstimateNote.read(json["workspace"]), object: remote.id)
        remember(remote.id, code: clean, version: json["version"] as? Int ?? 1, sent: sent)
        ObjectAccessCenter.shared.entered(remote.id, code: clean, owner: owner, answer: json)
        if opens { store.selectProject(remote.id) }
        if let name = MemberName.answer, !name.isEmpty { try? await ObjectAccessCenter.shared.rename(name, in: remote.id) }
    }

    /// Связан ли объект на этом iPhone с живым кодом и какой код у него сейчас. Прежний код больше не действует — значит,
    /// объект давно сам по себе.
    private static func connection(_ id: UUID, entered: String) async throws -> (connected: String?, current: String?) {
        guard let old = code(id) else { return (nil, nil) }
        if old == entered { return (old, old) }
        do {
            let json = try await request("v1/objects/\(old)/people", method: "GET")
            return (old, json["code"] as? String)
        } catch let error as ObjectRefusal {
            if error.refusal.lost != nil || error.refusal == .notMember { return (nil, nil) }
            guard error.refusal == .notSupported else { throw error }
        }
        // Прежний сервер людей не называет, но живой код от закрытого отличает.
        do {
            _ = try await request("v1/objects/\(old)", method: "GET")
            return (old, old)
        } catch let error as ObjectRefusal {
            guard error.refusal.lost != nil || error.refusal == .notMember else { throw error }
            return (nil, nil)
        }
    }

    /// Есть ли здесь правки, которых в общем объекте нет. Личные люди команды — не в счёт: они остаются на этом iPhone.
    private static func unsent(_ local: ProjectWorkspace, _ remote: ProjectWorkspace) -> Bool {
        var stamps = local.stamps ?? [:]
        for member in local.team ?? [] where !member.shared { stamps[ProjectWorkspace.SyncKey.team + member.id.uuidString] = nil }
        return ObjectPeople.unsent(stamps: stamps, deleted: local.deletedIDs ?? [:], sharedStamps: remote.stamps ?? [:], sharedDeleted: remote.deletedIDs ?? [:],
                                   since: ObjectAccessCenter.shared.book.parted[local.id.uuidString] ?? sentAt(local.id))
    }

    /// Общий объект как есть, плюс то, что всегда было только на этом iPhone: фото, личные люди команды, заметки о людях.
    private static func adopted(_ remote: ProjectWorkspace, keeping local: ProjectWorkspace) -> ProjectWorkspace {
        var own = ProjectWorkspace(id: remote.id, passport: remote.passport, milestones: [], budgetItems: [])
        own.projectPhotos = local.projectPhotos
        let known = Set((remote.team ?? []).map(\.id))
        own.team = local.team?.filter { !$0.shared || known.contains($0.id) }
        return merge(local: own, remote: remote)
    }

    /// Пока доступа не было, человек менял объект для себя: эти правки — отдельным объектом рядом, а не в общий.
    private static func keepOwnCopy(_ id: UUID, store: AppStore) async throws {
        let name = store.objectName(id) ?? "Мой объект".tr
        let file = try await store.exportBackup(id)
        defer { try? FileManager.default.removeItem(at: file.url) }
        try await store.importBackup(from: file.url)
        store.passport.name = String(format: "%@ — моя копия".tr, name)
    }

    /// Забрать правки другого человека и отправить свои.
    static func sync(_ id: UUID, store: AppStore) async throws {
        do {
            try await exchange(id, store: store)
        } catch let error as ObjectRefusal {
            // Из аккаунта вышли на другом телефоне: объект не закрывали, а гостем в него возвращаться незачем.
            if error.refusal.lost != nil || error.refusal == .notMember, await !LoginCenter.shared.trustsGone() { throw error }
            if error.refusal == .notMember, let code = code(id) {
                // Код верный, а нас среди участников нет: iPhone новый, номер установки сменился. Входим заново — один раз.
                do {
                    let json = try await request("v1/objects/\(code)", method: "GET")
                    ObjectAccessCenter.shared.entered(id, code: json["code"] as? String ?? code, owner: json["owner"] as? Bool ?? false, answer: json)
                    return try await exchange(id, store: store)
                } catch let again as ObjectRefusal {
                    if let reason = again.refusal.lost { ObjectAccessCenter.shared.lose(id, reason, store: store) }
                    throw again
                }
            }
            if let reason = error.refusal.lost { ObjectAccessCenter.shared.lose(id, reason, store: store) }
            throw error
        }
    }

    private static func exchange(_ id: UUID, store: AppStore) async throws {
        for _ in 0..<3 {
            guard let code = code(id), let local = store.workspaceSnapshot(id) else { return }
            let taken = Date()
            // Эти правки уже уходят — отдельной отправки для них не нужно.
            pending.removeValue(forKey: id)?.cancel()
            let json = try await request("v1/objects/\(code)", method: "PUT", body: named(["baseVersion": version(id), "workspace": try await payload(local)]))
            let conflict = json["conflict"] as? Bool == true, remote = conflict ? await decode(json["workspace"]) : nil
            // Пока шёл запрос, доступ могли закрыть с этого же iPhone.
            guard self.code(id) != nil else { return }
            let now = json["code"] as? String ?? code
            if conflict {
                guard let remote else { throw ObjectRefusal(refusal: .other, message: unreadable) }
                // Пока шёл запрос, здесь могли что-то поправить — сливаем с тем, что есть сейчас, а не с отправленным.
                accept(json, remote, into: store.workspaceSnapshot(id) ?? local, store: store)
                remember(id, code: now, version: json["version"] as? Int ?? 0)
                continue
            }
            remember(id, code: now, version: json["version"] as? Int ?? version(id), sent: taken)
            return
        }
    }

    /// Правки других — в объект, а что поменяли и как было — в ленту «Кто что делал».
    private static func accept(_ json: [String: Any], _ remote: ProjectWorkspace, into current: ProjectWorkspace, store: AppStore) {
        let merged = merge(local: current, remote: remote)
        store.replaceWorkspace(merged)
        SharedChangesLog.shared.add(SharedChange.find(before: current, after: merged, log: AccessEdit.read(json) ?? []), object: current.id)
        ObjectAccessCenter.shared.heard(EstimateNote.read(json["workspace"]), object: current.id)
    }

    /// Чужой объект не прочитался: своим поверх него не пишем.
    static var unreadable: String { "Объект правили в более новой версии. Обновите приложение в App Store.".tr }

    // MARK: Само, без кнопки

    private static var busy = Set<UUID>()
    /// Правки, которые ещё не ушли, — у каждого объекта свои: человек мог поправить один и сразу открыть другой.
    private static var pending: [UUID: Task<Void, Never>] = [:]

    /// Обменяться правками общего объекта (nil — открытого). Без `force` — не чаще раза в минуту. Нет связи — молча:
    /// всё сохранено на iPhone и уйдёт само (`sendWaiting`); другую причину скажет «Кто видит объект». Заодно — закрыть то, что не
    /// закрылось без связи.
    static func refresh(_ store: AppStore, object: UUID? = nil, force: Bool = false) async {
        guard !ScreenshotMode.active else { return }
        ObjectAccessCenter.shared.resume(store)
        guard let id = object ?? store.activeProjectID, exchanges(id), !busy.contains(id) else { return }
        if !force, let last = syncedAt(id), Date().timeIntervalSince(last) < 60 { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            try await sync(id, store: store)
            ObjectAccessCenter.shared.stuck[id] = nil
        } catch {
            if Task.isCancelled {
                // Экран закрыли посреди обмена: недосланное отправим сами.
                if waits(id, store) { sendLater(id, store) }
                return
            }
            let refusal = (error as? ObjectRefusal)?.refusal, told = exchanges(id) && AppNetwork.shared.online
            ObjectAccessCenter.shared.stuck[id] = told ? (refusal == .tooBig ? "Объект стал слишком большим. Удалите лишние варианты дизайна.".tr : error.localizedDescription) : nil
            // Связь есть, а сервер занят: событие «связь вернулась» не придёт — повторим сами.
            if told, refusal == .busy { sendLater(id, store, after: 60) }
        }
    }

    /// Правки, которые не дошли до сервера — не было связи или приложение закрыли, — отправить, какой бы объект ни был открыт.
    static func sendWaiting(_ store: AppStore) async {
        for id in store.projectWorkspaces.map(\.id) where waits(id, store) { await refresh(store, object: id, force: true) }
    }

    private static func waits(_ id: UUID, _ store: AppStore) -> Bool {
        guard exchanges(id), let sent = sentAt(id), let object = store.projectWorkspaces.first(where: { $0.id == id }) else { return false }
        // Часы второго телефона могут спешить: его отметки из будущего — не наши правки.
        let now = Date()
        return [object.stamps, object.deletedIDs].contains { ($0 ?? [:]).values.contains { $0 > sent && $0 <= now } }
    }

    /// Экран, где ждут правок второго («Закупка» в магазине), спрашивает часто: поменялось ли, сервер отвечает двумя словами, а сам
    /// объект едет, только когда есть что показать. Своё ещё не ушло — обычный обмен.
    static func look(_ store: AppStore, object id: UUID) async {
        guard !ScreenshotMode.active, exchanges(id), !busy.contains(id), let code = code(id) else { return }
        guard pending[id] == nil else { return await refresh(store, object: id, force: true) }
        busy.insert(id)
        do {
            let known = version(id)
            let json = try await request("v1/objects/\(code)", method: "GET", query: [URLQueryItem(name: "since", value: String(known))])
            busy.remove(id)
            guard self.code(id) != nil, let next = json["version"] as? Int, next != known, let remote = await decode(json["workspace"]), let local = store.workspaceSnapshot(id) else { return }
            accept(json, remote, into: local, store: store)
            remember(id, code: json["code"] as? String ?? code, version: next)
        } catch {
            busy.remove(id)
            // Доступ закрыли или сменили код — разберётся обычный обмен; связи нет — спросим в следующий раз.
            if let error = error as? ObjectRefusal, error.refusal != .busy { await refresh(store, object: id, force: true) }
        }
    }

    /// Выходят из аккаунта: досказать закрытия и отправить правки всех общих объектов — потом доступа к ним уже не будет.
    static func sendAll(_ store: AppStore) async {
        await ObjectAccessCenter.shared.finish()
        for id in store.projectWorkspaces.map(\.id) where exchanges(id) { await refresh(store, object: id, force: true) }
    }

    /// Объект больше не общий: недосланная правка никуда не уйдёт.
    fileprivate static func forgetCode(_ id: UUID) {
        pending.removeValue(forKey: id)?.cancel()
        remember(id, code: nil, version: 0)
    }

    /// Общий ли объект и не закрываем ли мы его прямо сейчас: после «Закрыть доступ» новые правки уже не уходят.
    private static func exchanges(_ id: UUID) -> Bool {
        code(id) != nil && ObjectAccessCenter.shared.book.waitingForAll(id) == nil
    }

    /// Объект (nil — открытый) поправили: отправить, когда человек остановится (15 секунд без новых правок).
    static func changed(_ store: AppStore, object: UUID? = nil) {
        guard !ScreenshotMode.active, let id = object ?? store.activeProjectID else { return }
        if exchanges(id) { sendLater(id, store) } else { ObjectKeeper.shared.changed(store) }
    }

    private static func sendLater(_ id: UUID, _ store: AppStore, after seconds: Double = 15) {
        pending[id]?.cancel()
        pending[id] = Task { @MainActor [weak store] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let store else { return }
            pending[id] = nil
            // Обмен ещё идёт и этой правки мог не захватить — отправим следом.
            if busy.contains(id) { sendLater(id, store) } else { await refresh(store, object: id, force: true) }
        }
    }

    /// Уходят из приложения: недосланное и недозакрытое — сейчас, пока iOS даёт на это время.
    static func leaving(_ store: AppStore) {
        let waiting = store.projectWorkspaces.map(\.id).filter { pending[$0] != nil || waits($0, store) }
        guard !waiting.isEmpty || ObjectAccessCenter.shared.hasWork || ObjectKeeper.shared.hasWork else { return }
        for id in waiting { pending.removeValue(forKey: id)?.cancel() }
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        Task { @MainActor in
            await ObjectAccessCenter.shared.finish()
            for id in waiting {
                // Обмен этого объекта ещё идёт и последней правки мог не захватить — дождаться его и отправить следом.
                for _ in 0..<40 where busy.contains(id) { try? await Task.sleep(for: .milliseconds(500)) }
                await refresh(store, object: id, force: true)
            }
            await ObjectKeeper.shared.finish(store)
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    // MARK: Закрыть доступ

    /// Выключить общий доступ к объекту: хозяин закрывает его всем (люди и ссылки), участник выходит. Ответ — что сказал
    /// сервер: «закрыто» человеку пишем только при `.done`, без связи закроется само.
    @discardableResult
    static func leave(_ id: UUID) async -> ClosingResult {
        await ObjectAccessCenter.shared.closeEveryone(id)
    }

    /// Объект удалён на iPhone: закрыть к нему доступ на сервере (хозяин — всем, участник — выйти). Код берётся заранее:
    /// настройки объекта к этому времени уже стёрты.
    static func leave(code: String) async {
        await ObjectAccessCenter.shared.closeDeleted(code: code)
    }

    /// Объект удаляют с iPhone: код и ссылки закрываются тем же путём — нет связи, закроются, когда появится.
    static func closeDeleted(_ id: UUID, name: String) {
        ObjectKeeper.shared.removed(id)
        let center = ObjectAccessCenter.shared
        guard !ScreenshotMode.active, center.mayBeOpen(id) else { return center.forget(id) }
        // В очередь — сразу: приложение могут закрыть в ту же секунду.
        center.place(center.everyone(id, name: name))
        center.forget(id)
        Task { await center.finish() }
    }

    /// Объект лёг в «Удалённое»: другим он закрыт сразу. Вернут — объект снова свой, без общего доступа.
    static func closeRemoved(_ id: UUID, name: String) {
        ObjectKeeper.shared.removed(id)
        guard code(id) != nil || ObjectAccessCenter.shared.mayBeOpen(id) else { return }
        closeDeleted(id, name: name)
        remember(id, code: nil, version: 0)
        UserDefaults.standard.set(true, forKey: "objectShareClosed.\(id.uuidString)")
    }

    /// Объект вернули из «Удалённого»: был ли он открыт другим. Спрашивают один раз — чтобы сказать об этом.
    static func takeClosed(_ id: UUID) -> Bool {
        let key = "objectShareClosed.\(id.uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        return UserDefaults.standard.bool(forKey: key)
    }

    /// Аккаунт удаляют: закрыть всё, что открывала эта установка. Номер установки сотрётся при следующем запуске вместе с
    /// остальными данными, поэтому просьба лежит отдельно и живёт, пока сервер её не подтвердит.
    static func farewell(_ store: AppStore?) {
        guard !ScreenshotMode.active else { return }
        AccessFarewell.keep(codes: store?.projectWorkspaces.compactMap { code($0.id) } ?? [])
        Task { await ObjectAccessCenter.shared.sayFarewell() }
    }
}

/// Просьба удалённого аккаунта: чья установка и какие объекты были открыты. Лежит в своих настройках — «Удалить всё» стирает
/// остальные.
private struct AccessFarewell: Codable {
    var install: String
    var codes: [String]

    private static let box = UserDefaults(suiteName: "object-farewell")
    static var current: AccessFarewell? {
        box?.data(forKey: "farewell").flatMap { try? JSONDecoder().decode(AccessFarewell.self, from: $0) }
    }
    static func keep(codes: [String]) {
        let farewell = AccessFarewell(install: AIServerConfig.installID, codes: codes)
        box?.set(try? JSONEncoder().encode(farewell), forKey: "farewell")
    }
    static func done() { box?.removeObject(forKey: "farewell") }
}

// MARK: - Кто видит объект: сеть и память

/// Списки людей и ссылок, очередь закрытий и сообщения «хозяин закрыл доступ». Правила — ObjectPeople.swift.
@MainActor final class ObjectAccessCenter: ObservableObject {
    static let shared = ObjectAccessCenter()

    @Published private(set) var book = AccessBook()
    /// Чьи списки сейчас загружаются.
    @Published private(set) var loading = Set<UUID>()
    /// Почему список не обновился: показанное — прежнее.
    @Published private(set) var trouble: [UUID: String] = [:]
    /// Почему правки объекта не уходят, хотя связь есть; уже переведено.
    @Published fileprivate(set) var stuck: [UUID: String] = [:]
    /// Закрывается прямо сейчас.
    @Published private(set) var sending = Set<UUID>()
    /// Закрыть не вышло: сервер отказал. Каждый объект — о своём; текст — человеку.
    @Published var refused: [UUID: String] = [:]

    private static let key = "objectAccess.book"
    private var readings: [UUID: Task<Void, Never>] = [:]
    private var running: Task<Void, Never>?
    private var declined = Set<UUID>()
    /// Растёт с каждым изменением отсюда: список, который читали в это время, уже устарел.
    private var revision = 0
    private var watch: AnyCancellable?
    private var again: Task<Void, Never>?
    private weak var store: AppStore?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(AccessBook.self, from: data) { book = saved }
    }

    private func update(_ change: (inout AccessBook) -> Void) {
        var next = book
        change(&next)
        guard next != book else { return }
        book = next
        if !ScreenshotMode.active { UserDefaults.standard.set(try? JSONEncoder().encode(next), forKey: Self.key) }
    }

    func list(_ object: UUID) -> AccessSnapshot? { book.lists[object.uuidString] }
    func lost(_ object: UUID) -> LostAccess? { book.lost[object.uuidString] }
    /// Код объекта (на снимках экрана — из примера).
    func code(_ object: UUID) -> String? { ScreenshotMode.active ? list(object)?.code : ObjectSync.code(object) }
    /// Объекты, доступ к которым закроется, как только ответит сервер.
    var closingCodes: Set<String> { Set(book.closings.filter { $0.kind == .everyone || $0.kind == .leave }.compactMap(\.code)) }
    /// Есть что досказать серверу.
    var hasWork: Bool { !book.closings.isEmpty || AccessFarewell.current != nil }

    /// Я ли хозяин общего объекта; nil — объект общий, но сервер ещё не сказал.
    func owns(_ object: UUID) -> Bool? {
        guard code(object) != nil else { return true }
        guard let list = list(object), list.code != nil else { return nil }
        return list.owner
    }

    // MARK: Списки

    /// Вошли в объект или создали код: с этого момента он общий.
    func entered(_ object: UUID, code: String, owner: Bool, answer: [String: Any]) {
        update { book in
            var list = book.lists[object.uuidString] ?? AccessSnapshot()
            list.code = code
            list.owner = owner
            let people = ObjectPeople.people(answer)
            list.people = people ?? []
            list.count = answer["members"] as? Int ?? (owner ? 1 : nil)
            // Создание кода людей не называет и на новом сервере: в своём новом объекте их и нет. Что сервер умеет, скажет
            // первый же список.
            list.detailed = people != nil || owner
            book.lists[object.uuidString] = list
            book.lost[object.uuidString] = nil
            book.parted[object.uuidString] = nil
        }
    }

    /// Обновить, кто видит объект: люди и ссылки. Нет связи — остаётся прежний список и причина в `trouble`.
    /// Уже обновляется — дождаться. Чтение не зависит от экрана: он перерисовался или закрылся — список всё равно дочитается.
    func load(_ object: UUID, store: AppStore) async {
        guard !ScreenshotMode.active else { return }
        attach(store)
        if let reading = readings[object] { return await reading.value }
        loading.insert(object)
        let reading = Task {
            // Сначала недозакрытое: человек открыл список или потянул его вниз как раз за этим.
            closeDue()
            await work()
            // Доступ закончился, номер установки сменился, список поменялся здесь же — читаем ещё раз, но не бесконечно.
            for _ in 0..<3 {
                if await read(object, store) { break }
            }
            readings[object] = nil
            loading.remove(object)
        }
        readings[object] = reading
        await reading.value
    }

    /// Для строки на других экранах: обновить, если прочитанному больше минуты.
    func freshen(_ object: UUID, store: AppStore) async {
        if let list = list(object), list.linksKnown != nil, Date().timeIntervalSince(list.at) < 60 { return }
        await load(object, store: store)
    }

    /// Одна строка о доступе: «Вы и ещё 2 · ссылок: 3».
    func summary(_ object: UUID) -> String { ObjectPeople.summary(code: code(object), list(object)) }

    /// false — пока читали, всё изменилось: прочитать заново.
    private func read(_ object: UUID, _ store: AppStore) async -> Bool {
        let before = revision
        var next = list(object) ?? AccessSnapshot()
        do {
            if let code = ObjectSync.code(object) {
                try await readPeople(object, code, into: &next)
            } else {
                next.code = nil
                next.owner = true
                next.people = []
                next.count = nil
            }
        } catch let error as ObjectRefusal {
            if let reason = error.refusal.lost {
                // Остались свои ссылки: их список читается уже без кода.
                lose(object, reason, store: store)
                return false
            }
            if error.refusal == .notMember, (try? await ObjectSync.sync(object, store: store)) != nil { return false }
            trouble[object] = error.message
            return true
        } catch {
            trouble[object] = error.localizedDescription
            return true
        }
        var problem: String?
        do { try await readLinks(object, into: &next) } catch { problem = error.localizedDescription }
        // Закрыли доступ, пока читали, — закрытое не воскрешаем.
        guard revision == before, next.code == ObjectSync.code(object) else { return false }
        if problem == nil { next.at = Date() }
        update { $0.lists[object.uuidString] = next }
        trouble[object] = problem
        return true
    }

    private func readPeople(_ object: UUID, _ code: String, into list: inout AccessSnapshot) async throws {
        do {
            take(try await ObjectSync.request("v1/objects/\(code)/people", method: "GET"), object, into: &list)
        } catch let error as ObjectRefusal where error.refusal == .notSupported {
            // Прежний сервер: знает только код и сколько человек вошло.
            let json = try await ObjectSync.request("v1/objects/\(code)", method: "GET")
            list.code = code
            list.owner = json["owner"] as? Bool ?? list.owner
            list.count = json["members"] as? Int
            list.people = []
            list.detailed = false
        }
    }

    /// Список людей из ответа сервера; код мог смениться.
    private func take(_ json: [String: Any], _ object: UUID, into list: inout AccessSnapshot) {
        let people = ObjectPeople.people(json) ?? []
        list.people = people
        list.count = people.count
        list.owner = json["owner"] as? Bool ?? list.owner
        list.detailed = true
        if let code = json["code"] as? String {
            ObjectSync.adopt(code: code, for: object)
            list.code = code
        }
    }

    /// Серверы, на которых живут ссылки: сводки и запросы цен — на сервере рынка, прогулки и модели — на сервере ИИ.
    /// Обычно это один и тот же.
    private static var hosts: [URL] {
        var seen = Set<String>()
        return [AIServerConfig.marketURL, AIServerConfig.baseURL].compactMap { $0 }.filter { seen.insert($0.absoluteString).inserted }
    }

    private func readLinks(_ object: UUID, into list: inout AccessSnapshot) async throws {
        var query = [URLQueryItem(name: "object", value: object.uuidString)]
        if let code = list.code { query.append(URLQueryItem(name: "code", value: code)) }
        var links: [OpenLink] = [], known = false, unsigned: Date?
        for host in Self.hosts {
            do {
                let json = try await ObjectSync.request("v1/share/links", method: "GET", query: query, base: host)
                guard let found = ObjectPeople.links(json, host: host.absoluteString) else { continue }
                known = true
                links += found
                if let until = ObjectPeople.date(json["unsignedUntil"]) { unsigned = max(unsigned ?? until, until) }
            } catch let error as ObjectRefusal where error.refusal == .notSupported {
                continue
            }
        }
        list.linksKnown = known
        list.links = ObjectPeople.links(links, of: object) { id in
            UserDefaults.standard.string(forKey: "tenderObject.\(id)").flatMap(UUID.init(uuidString:))
        }
        list.unsignedUntil = unsigned
    }

    // MARK: Смета у другого участника

    /// Метка этого iPhone в записи о смете: случайная, с номером установки не связана.
    private static var mark: String {
        let key = "object.estimateMark"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    /// Последняя смета объекта, файл которой лежит здесь.
    private func ownEstimate(_ object: UUID) -> EstimateNote? {
        let saved = DocEstimateCenter.shared.saved
        let links = ObjectLinks.shared.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
        guard let last = links.lazy.compactMap({ link in saved.first { $0.id == link.itemID && $0.total > 0 } }).first else { return nil }
        return EstimateNote(total: last.total, at: last.date, title: last.title, by: MemberName.answer ?? "", owner: owns(object) == true, mark: Self.mark)
    }

    /// Запись о смете, которая уйдёт с объектом.
    fileprivate func estimateToSend(_ object: UUID) -> EstimateNote? {
        let note = SharedObject.estimate(mine: ownEstimate(object), known: book.estimates[object.uuidString], mark: Self.mark)
        update { $0.estimates[object.uuidString] = note }
        return note
    }

    /// Запись пришла с объектом. Её нет — объект последним правило приложение прежней версии: помним прежнюю.
    func heard(_ note: EstimateNote?, object: UUID) {
        guard let note else { return }
        update { $0.estimates[object.uuidString] = note }
    }

    /// Смета есть, но не здесь: сумма и дата вместо пустого места или другой цифры. Своя смета есть — nil.
    func hostEstimate(_ object: UUID) -> EstimateNote? {
        guard let note = book.estimates[object.uuidString], note.total > 0, note.mark != Self.mark, ownEstimate(object) == nil else { return nil }
        return note
    }

    /// Объект общий или был общим: снимка здесь может не быть, потому что он на другом iPhone.
    func wasShared(_ object: UUID) -> Bool {
        code(object) != nil || book.lost[object.uuidString] != nil || book.parted[object.uuidString] != nil
    }

    // MARK: Имя и код

    /// Подписаться для других участников этого объекта; в остальных общих объектах имя сменится со следующей правкой.
    func rename(_ name: String, in object: UUID) async throws {
        guard let code = ObjectSync.code(object) else { return }
        let json = try await ObjectSync.request("v1/objects/\(code)/name", method: "POST", body: ["name": name])
        apply(json, to: object)
    }

    /// Новый код: участники остаются, по старому больше никто не войдёт.
    func renewCode(_ object: UUID) async throws {
        guard let code = ObjectSync.code(object) else { return }
        apply(try await ObjectSync.request("v1/objects/\(code)/code", method: "POST", body: [:]), to: object)
    }

    private func apply(_ json: [String: Any], to object: UUID) {
        var next = list(object) ?? AccessSnapshot()
        take(json, object, into: &next)
        next.at = Date()
        revision += 1
        update { $0.lists[object.uuidString] = next }
    }

    // MARK: Доступ на время

    /// «До пятницы»: в названный день сервер закроет доступ сам (`server` — какой день у него записан); прежний сервер так не
    /// умеет — тогда закроет этот iPhone, когда приложение откроют, и об этом говорит экран.
    enum TermResult: Equatable { case server(Date?), phone }

    func limit(_ person: ObjectPerson, until: Date?, in object: UUID) async throws -> TermResult {
        guard let code = ObjectSync.code(object) else { throw ClaudeError.api("Объект не найден.") }
        let body: [String: Any] = ["person": person.id, "until": AccessTerm.text(until) ?? NSNull()]
        do {
            apply(try await ObjectSync.request("v1/objects/\(code)/until", method: "POST", body: body), to: object)
            update { $0.keep(nil, target: person.id) }
            return .server(until)
        } catch let error as ObjectRefusal where error.refusal == .notSupported {
            keep(until, kind: .person, target: person.id, title: person.shownName, host: nil, object: object)
            return .phone
        }
    }

    func limit(_ link: OpenLink, until: Date?, in object: UUID) async throws -> TermResult {
        var body: [String: Any] = ["key": link.key, "object": object.uuidString, "until": AccessTerm.text(until) ?? NSNull()]
        if let code = ObjectSync.code(object) { body["code"] = code }
        do {
            let json = try await ObjectSync.request("v1/share/links/until", method: "POST", body: body, base: link.host.flatMap(URL.init(string:)))
            let real = ObjectPeople.date(json["until"])
            update { book in
                book.keep(nil, target: link.key)
                guard let at = book.lists[object.uuidString]?.links.firstIndex(where: { $0.key == link.key }) else { return }
                book.lists[object.uuidString]?.links[at].until = real
            }
            return .server(real)
        } catch let error as ObjectRefusal where error.refusal == .notSupported {
            keep(until, kind: .link, target: link.key, title: link.name, host: link.host, object: object)
            return .phone
        }
    }

    private func keep(_ until: Date?, kind: AccessClosing.Kind, target: String, title: String, host: String?, object: UUID) {
        update { $0.keep(until.map { LocalTerm(kind: kind, target: target, object: object, title: title, host: host, until: $0) }, target: target) }
    }

    /// Срок, который соблюдает этот iPhone.
    func localTerm(_ target: String) -> Date? { book.terms.first { $0.target == target }?.until }

    /// Дни вышли — закрыть: в ту же очередь, что и рукой.
    private func closeDue() {
        guard book.terms.contains(where: { $0.until <= Date() }) else { return }
        var over: [AccessClosing] = []
        update { over = $0.due() }
        place(over)
    }

    // MARK: Закрыть

    /// Закрыть доступ всем (хозяин) или выйти (участник) — что поставить в очередь. Запрос цен, у которого объект помнит
    /// только этот iPhone, сервер вместе со всеми не закроет — он идёт отдельно.
    func everyone(_ object: UUID, name: String = "") -> [AccessClosing] {
        let title = name.isEmpty ? store?.objectName(object) ?? "" : name
        let code = ObjectSync.code(object)
        guard owns(object) != false else { return [AccessClosing(kind: .leave, object: object, code: code, title: title)] }
        let links = (list(object)?.links ?? []).filter { $0.boundHere && $0.mine }
        return [AccessClosing(kind: .everyone, object: object, code: code, title: title)]
            + links.map { AccessClosing(kind: .link, object: object, code: code, target: $0.key, title: $0.name, host: $0.host) }
    }

    func closeEveryone(_ object: UUID) async -> ClosingResult { await close(everyone(object)) }

    func close(_ person: ObjectPerson, in object: UUID) async -> ClosingResult {
        await close([AccessClosing(kind: .person, object: object, code: ObjectSync.code(object), target: person.id, title: person.shownName)])
    }

    func close(_ link: OpenLink, in object: UUID) async -> ClosingResult {
        await close([AccessClosing(kind: .link, object: object, code: ObjectSync.code(object), target: link.key, title: link.name, host: link.host)])
    }

    /// Поставить в очередь и сразу попробовать. Ответ — о первом: `.wait` — нет связи, на экране останется «Закроем, когда
    /// появится связь».
    @discardableResult
    func close(_ closings: [AccessClosing]) async -> ClosingResult {
        guard let asked = place(closings) else { return .done }
        closings.compactMap(\.object).forEach { refused[$0] = nil }
        await work()
        if book.closings.contains(where: { $0.id == asked.id }) { return .wait }
        return declined.remove(asked.id) == nil ? .done : .refused
    }

    /// В очередь — и на диск; ответ — первое из поставленного (или такое же, что уже ждало).
    @discardableResult
    func place(_ closings: [AccessClosing]) -> AccessClosing? {
        var first: AccessClosing?
        update { book in
            for closing in closings {
                let placed = book.ask(closing)
                if first == nil { first = placed }
            }
        }
        return first
    }

    /// Передумали, пока связи не было.
    func keepOpen(_ closing: AccessClosing) {
        guard !sending.contains(closing.id) else { return }
        update { $0.cancel(closing.id) }
    }

    /// Отправить очередь. Уже отправляется — дождаться: новое подхватит тот же проход, а не успело — следующий. `anew` —
    /// связь только что вернулась: проход, начатый без неё, не в счёт.
    private func work(anew: Bool = false) async {
        if let running {
            await running.value
            guard anew || book.closings.contains(where: { !$0.waited }) else { return }
        }
        guard !ScreenshotMode.active, !book.closings.isEmpty else { return }
        let pass = running ?? Task {
            await drain()
            running = nil
        }
        running = pass
        await pass.value
    }

    /// По порядку, по одному. Сервер не отвечает — дальше не идём, повторим сами.
    private func drain() async {
        while let closing = book.closings.first {
            sending.insert(closing.id)
            let result = await attempt(closing)
            sending.remove(closing.id)
            if result == .done { revision += 1 }
            update { $0.settle(closing, result) }
            if result == .wait { break }
            if result == .done { confirmed(closing) } else { declined.insert(closing.id) }
        }
        if !book.closings.isEmpty { repeatLater() }
    }

    private func attempt(_ closing: AccessClosing) async -> ClosingResult {
        do {
            switch closing.kind {
            case .person:
                guard let object = closing.object, let code = ObjectSync.code(object) ?? closing.code else { return .done }
                let json = try await ObjectSync.request("v1/objects/\(code)/remove", method: "POST", body: ["person": closing.target ?? ""])
                apply(json, to: object)
            case .link:
                try await closeLinks(["key": closing.target ?? ""], closing, host: closing.host.flatMap(URL.init(string:)))
            case .everyone:
                // Сначала ссылки: пока код жив, хозяин закрывает и те, что сделали другие участники.
                if closing.object != nil { try await closeAllLinks(closing) }
                if let code = closing.code { _ = try await ObjectSync.request("v1/objects/\(code)/leave", method: "POST", body: [:]) }
            case .leave:
                if let code = closing.code { _ = try await ObjectSync.request("v1/objects/\(code)/leave", method: "POST", body: [:]) }
            }
            return .done
        } catch let error as ObjectRefusal {
            let result = ObjectPeople.result(closing.kind, error.refusal)
            if result == .refused, let object = closing.object { refused[object] = error.message }
            return result
        } catch {
            return .wait
        }
    }

    private func closeLinks(_ what: [String: Any], _ closing: AccessClosing, host: URL?) async throws {
        var body = what
        if let object = closing.object { body["object"] = object.uuidString }
        if let code = closing.object.flatMap(ObjectSync.code) ?? closing.code { body["code"] = code }
        _ = try await ObjectSync.request("v1/share/links/close", method: "POST", body: body, base: host)
    }

    private func closeAllLinks(_ closing: AccessClosing) async throws {
        for host in Self.hosts {
            do { try await closeLinks(["all": true], closing, host: host) } catch let error as ObjectRefusal where ObjectPeople.result(.everyone, error.refusal) == .done { continue }
        }
    }

    /// Сервер подтвердил: объект больше не общий.
    private func confirmed(_ closing: AccessClosing) {
        guard let object = closing.object, closing.kind == .everyone || closing.kind == .leave else { return }
        let sent = ObjectSync.sentAt(object)
        ObjectSync.remember(object, code: nil, version: 0)
        update { book in
            book.lost[object.uuidString] = nil
            if let sent { book.parted[object.uuidString] = sent }
        }
    }

    /// Вышли из аккаунта: в общих объектах был он, а не этот iPhone, и по коду сюда больше ничего не приходит. Объекты остаются своими,
    /// а с входом аккаунт вернёт их сам (`ObjectKeeper`).
    func leftAccount(_ store: AppStore) {
        for id in store.projectWorkspaces.map(\.id) where ObjectSync.code(id) != nil {
            let sent = ObjectSync.sentAt(id)
            ObjectSync.forgetCode(id)
            update { book in
                book.lists[id.uuidString] = nil
                if let sent { book.parted[id.uuidString] = sent }
            }
        }
    }

    /// Копии объектов в аккаунте снова нужны (объект вернули, хранение включили): их закрытия, которые ещё не ушли, снять, а то, что уже
    /// уходит, — дождаться. true — какая‑то копия тем временем закрылась.
    func spare(_ codes: Set<String>) async -> Bool {
        let copies = book.closings.filter { $0.object == nil && $0.code.map(codes.contains) == true }
        guard !copies.isEmpty else { return false }
        let late = copies.contains { sending.contains($0.id) }
        copies.forEach(keepOpen)
        if late { await running?.value }
        return late
    }

    /// Не вышло сейчас — ещё раз через полминуты, пока приложение открыто; дальше — при входе и когда вернётся связь.
    private func repeatLater() {
        again?.cancel()
        again = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await self?.work()
        }
    }

    /// Вход в приложение: доделать начатое — не задерживая обмен правками. Дальше оно продолжится и само, когда вернётся связь.
    func resume(_ store: AppStore) {
        attach(store)
        announceUntold(store)
        Task {
            await finish()
            await findAgain(store)
        }
    }

    /// Запомнить, чьи объекты, и ждать связи: вернётся — доделаем сами.
    private func attach(_ store: AppStore) {
        self.store = store
        guard watch == nil else { return }
        watch = MaketNetwork.shared.$online.removeDuplicates().dropFirst().filter { $0 }.sink { [weak self] _ in
            Task { @MainActor in await self?.finish(anew: true) }
        }
    }

    /// Досказать серверу: очередь закрытий и просьба удалённого аккаунта.
    func finish(anew: Bool = false) async {
        closeDue()
        await work(anew: anew)
        await sayFarewell()
    }

    // MARK: Удалённое

    /// Есть ли к объекту доступ, который надо закрыть: код или ссылки. Списка ещё не видели — считаем, что есть.
    func mayBeOpen(_ object: UUID) -> Bool {
        guard ObjectSync.code(object) == nil else { return true }
        guard let list = list(object) else { return true }
        return !list.links.isEmpty || list.linksKnown != true
    }

    /// Объекта на iPhone больше нет: список не нужен, очередь закрытий остаётся.
    func forget(_ object: UUID) {
        update {
            $0.lists[object.uuidString] = nil
            $0.lost[object.uuidString] = nil
            $0.parted[object.uuidString] = nil
            $0.estimates[object.uuidString] = nil
            $0.terms.removeAll { $0.object == object }
        }
        SharedChangesLog.shared.forget(object)
    }

    func closeDeleted(code: String) async {
        guard !ScreenshotMode.active else { return }
        let known = book.lists.first { $0.value.code == code }
        let object = known.flatMap { UUID(uuidString: $0.key) }
        await close([AccessClosing(kind: known?.value.owner == false ? .leave : .everyone, object: object, code: code, title: "")])
        if let object { forget(object) }
    }

    func sayFarewell() async {
        guard !ScreenshotMode.active, let farewell = AccessFarewell.current else { return }
        do {
            _ = try await ObjectSync.request("v1/objects/leave-all", method: "POST", body: ["codes": farewell.codes], install: farewell.install)
        } catch let error as ObjectRefusal {
            guard error.refusal == .notSupported else { return }
            // Прежний сервер: закрыть каждый объект по его коду; ссылки доживут свой срок.
            for code in farewell.codes {
                do { _ = try await ObjectSync.request("v1/objects/\(code)/leave", method: "POST", body: [:], install: farewell.install) } catch let error as ObjectRefusal {
                    if ObjectPeople.result(.everyone, error.refusal) == .wait { return }
                } catch { return }
            }
        } catch { return }
        AccessFarewell.done()
    }

    // MARK: Доступ закончился

    /// Хозяин закрыл доступ, или объекта на сервере больше нет: обмен прекращается, копия остаётся, человеку — сказать.
    func lose(_ object: UUID, _ reason: LostAccess.Reason, store: AppStore) {
        guard let code = ObjectSync.code(object) else { return }
        // Закрывал я сам, а ответ потерялся — это не новость.
        let mine = book.waitingForAll(object) != nil
        let lost = LostAccess(reason: reason, at: Date(), code: code, owner: owns(object) ?? false)
        let sent = ObjectSync.sentAt(object)
        ObjectSync.remember(object, code: nil, version: 0)
        update { book in
            if !mine { book.lost[object.uuidString] = lost }
            if let sent { book.parted[object.uuidString] = sent }
            guard var list = book.lists[object.uuidString] else { return }
            list.code = nil
            list.people = []
            list.count = nil
            list.owner = true
            list.links.removeAll { !$0.mine }
            book.lists[object.uuidString] = list
        }
        announceUntold(store)
    }

    /// Человек прочитал: копия теперь просто его объект.
    func keepCopy(_ object: UUID) { update { $0.lost[object.uuidString] = nil } }

    /// Сервер не нашёл объект — вдруг это был его сбой: прежний код проверяем ещё раз, не чаще раза в час.
    private var lookedAgain: [UUID: Date] = [:]
    private func findAgain(_ store: AppStore) async {
        guard let object = store.activeProjectID, let lost = lost(object), lost.reason == .gone, ObjectSync.code(object) == nil,
              Date().timeIntervalSince(lookedAgain[object] ?? .distantPast) > 3600 else { return }
        lookedAgain[object] = Date()
        guard let json = try? await ObjectSync.request("v1/objects/\(lost.code)/people", method: "GET"), ObjectSync.code(object) == nil else { return }
        // Нашёлся: обмен продолжается с того места, где прервался, — сервер отдаст свою версию, правки сольются.
        ObjectSync.reconnect(object, code: json["code"] as? String ?? lost.code, sent: book.parted[object.uuidString])
        update { book in
            book.lost[object.uuidString] = nil
            book.parted[object.uuidString] = nil
        }
        apply(json, to: object)
        await ObjectSync.refresh(store, object: object, force: true)
    }

    /// Окно «Хозяин закрыл доступ» — поверх любого экрана: объект не должен перестать обновляться молча. Показать негде
    /// (окно как раз закрывается) — скажем при следующем входе.
    private func announceUntold(_ store: AppStore) {
        guard !ScreenshotMode.active, let (key, lost) = book.lost.first(where: { !$0.value.told }), let object = UUID(uuidString: key),
              let top = ContactActions.topController(), !top.isBeingDismissed, !(top is UIAlertController) else { return }
        let name = store.objectName(object) ?? "Мой объект".tr
        let alert = UIAlertController(title: lost.title, message: lost.text(object: name), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Понятно".tr, style: .default))
        Haptics.warning()
        top.present(alert, animated: true)
        update { $0.lost[key]?.told = true }
    }

    #if DEBUG
    /// Снимок экрана: показать готовое состояние, ничего не спрашивая у сервера и не сохраняя.
    func show(_ sample: AccessBook, trouble: [UUID: String] = [:]) {
        book = sample
        self.trouble = trouble
    }
    #endif
}
