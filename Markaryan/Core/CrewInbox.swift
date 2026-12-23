import Combine
import Foundation
import UIKit

// MARK: - «Ссылка мастеру»: сеть
//
// Создаёт и закрывает ссылки, держит страницу мастера свежей (поменялись его работы, сроки или замечания — страница
// обновится сама через несколько секунд) и забирает его ответы: при входе в приложение, при открытии «Работ» и по просьбе.
// Во что превращается ответ — правила CrewLink.swift; здесь только порядок: скачали фото → записали в объект → сохранили
// на диск → и лишь потом сказали серверу «получено». Оборвалось в любом месте — следующий раз продолжит, и ничего не
// запишется дважды.
//
// Забирать ответы и обновлять страницу может только тот iPhone, на котором ссылку сделали. Остальные участники объекта
// видят записи как обычно, через совместный доступ.

@MainActor final class CrewInbox: ObservableObject {
    static let shared = CrewInbox()

    /// Умеет ли сервер принимать ответы мастера. Прежний не умеет — тогда мастеру уходит прежняя ссылка, только для чтения.
    enum Support: String { case unknown, ready, old }

    /// Что не получилось — словами для человека.
    enum Problem: Error, Equatable {
        case offline
        case busy
        /// Сервер ссылку больше не знает.
        case closed
        /// Прежний сервер без этой функции.
        case old
        /// Файла на сервере уже нет или странице он не нужен.
        case gone
        /// Мастер успел прислать новое: сначала забрать его.
        case more
        case message(String)

        var text: String {
            switch self {
            case .offline: return "Нет интернета. Проверьте связь и попробуйте ещё раз.".tr
            case .busy: return "Сервер занят. Подождите минуту и попробуйте ещё раз.".tr
            case .closed: return "Эта ссылка уже закрыта.".tr
            case .old: return "Сервер ещё не обновлён: пока мастер может только смотреть.".tr
            case .gone, .more: return "Не получилось. Попробуйте ещё раз.".tr
            case .message(let text): return text
            }
        }
    }

    @Published private(set) var support = Support(rawValue: UserDefaults.standard.string(forKey: "crewLinks.support") ?? "") ?? .unknown {
        didSet { if support != oldValue { UserDefaults.standard.set(support.rawValue, forKey: "crewLinks.support") } }
    }
    /// Ссылки, сделанные на этом iPhone: ключ → что о ней известно.
    @Published private(set) var memory: [String: CrewMemory] = [:]
    /// Сейчас спрашиваем сервер.
    @Published private(set) var isChecking = false
    /// Сколько фото мастера ещё скачать.
    @Published private(set) var photosLeft = 0
    /// Страницы, которые сейчас обновляются.
    @Published private(set) var sending = Set<String>()
    /// Почему в последний раз не вышло; nil — всё в порядке.
    @Published private(set) var problem: Problem?

    /// Пришло новое — кто бы за ним ни сходил: вход в приложение, экран или фоновая проверка.
    var onNews: (([CrewNews]) -> Void)?

    private weak var store: AppStore?
    private var bag = Set<AnyCancellable>()
    private var checking: Task<[CrewNews], Never>?
    private var updating: Task<Void, Never>?
    private var updateAgain = false
    private var pause: Task<Void, Never>?
    private var checkedAt = Date.distantPast
    /// Ссылки, чьи мастер и объект были на месте в этот запуск: пропали — значит, их удалили.
    private var present = Set<String>()
    /// Ссылки объекта, сделанные на другом iPhone.
    private var foreign = Set<String>()

    // MARK: Запуск

    /// Один раз при запуске приложения; повторные вызовы ничего не делают.
    func start(_ store: AppStore) {
        guard self.store !== store else { return }
        self.store = store
        guard !ScreenshotMode.active else { return }
        memory = Self.load()
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.entered() }
        }
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.leaving() }
        }
        store.$projectWorkspaces.sink { [weak self] _ in
            Task { @MainActor in self?.changed() }
        }.store(in: &bag)
        Task { await entered() }
    }

    /// Вошли в приложение: забрать ответы и дослать то, что не ушло без связи.
    private func entered() async {
        await refresh()
        if !memory.isEmpty { await publish() }
    }

    // MARK: Забрать ответы

    /// Забрать новое. Без `force` — не чаще раза в минуту: зовут при каждом входе и открытии «Работ».
    func refresh(force: Bool = false) async {
        guard force || Date().timeIntervalSince(checkedAt) > 60 else { return }
        await fetch()
    }

    /// Забрать новое от мастеров по всем объектам и записать. Возвращает новости по видам: фото, сообщение, «Готово»,
    /// «Исправил» — из них делают уведомления. Ссылок нет — сеть не трогаем. Можно звать и в фоне.
    @discardableResult
    func fetch() async -> [CrewNews] {
        if let checking { return await checking.value }
        if store == nil { start(AppStore.main()) }
        guard let store, !ScreenshotMode.active else { return [] }
        let task = Task { await self.exchange(store) }
        checking = task
        let news = await task.value
        checking = nil
        return news
    }

    /// Ссылка и объект, где она лежит.
    private struct Place { let object: UUID; let link: CrewLink }

    private func places(_ store: AppStore) -> [Place] {
        store.projectWorkspaces.flatMap { workspace in (workspace.works?.links ?? []).map { Place(object: workspace.id, link: $0) } }
    }

    private func exchange(_ store: AppStore) async -> [CrewNews] {
        var news: [CrewNews] = []
        isChecking = true
        defer { isChecking = false; photosLeft = 0 }
        do {
            // Каждый круг подтверждает записанное в прошлом и спрашивает следующее.
            for _ in 0..<40 {
                let open = places(store).filter(\.link.isOpen)
                let mine = open.filter { memory[$0.link.key] != nil }
                let unknown = open.filter { memory[$0.link.key] == nil && !foreign.contains($0.link.key) }
                guard !mine.isEmpty || !unknown.isEmpty else { break }
                let asks = mine.map { ["id": $0.link.key, "after": $0.link.seen] as [String: Any] }
                let answer = try await call("v1/crew/sync", method: "POST", json: ["links": asks])
                guard let reply = try? JSONDecoder().decode(CrewReplies.self, from: answer.data) else { throw Problem.message("Сервер не ответил.".tr) }
                support = .ready
                var again = recognize(reply.others, unknown, store)
                for item in reply.links {
                    guard let place = mine.first(where: { $0.link.key == item.key }) else { continue }
                    if item.closed, item.events.isEmpty { markClosed(place, store); continue }
                    if !item.closed { note(item, place, store) }
                    if item.events.contains(where: { $0.n > place.link.seen }) {
                        news += try await record(item, place, store)
                        again = true
                    }
                }
                guard again else { break }
                // «Получено» — только когда всё уже на диске.
                store.flush()
                try? await Task.sleep(for: .milliseconds(50))
                guard store.storageError == nil else { throw Problem.message(store.storageError ?? "") }
            }
            try await closeWaiting(store)
            checkedAt = Date()
            problem = nil
        } catch {
            problem = (error as? Problem) ?? .offline
            if problem == .old { support = .old }
        }
        if !news.isEmpty { onNews?(news) }
        save()
        return news
    }

    /// Новые ответы по одной ссылке: сначала все фото ответа, потом сам ответ. Возвращает новости.
    private func record(_ item: CrewReply, _ place: Place, _ store: AppStore) async throws -> [CrewNews] {
        var news: [CrewNews] = []
        let fresh = item.events.filter { $0.n > place.link.seen }.sorted { $0.n < $1.n }
        photosLeft = fresh.reduce(0) { $0 + $1.photos.count }
        for event in fresh {
            var got = Set<UUID>()
            for photo in event.photos {
                if !photo.gone, try await keepPhoto(photo.id, of: place.link) { got.insert(photo.id) }
                photosLeft = max(0, photosLeft - 1)
            }
            news += store.takeCrew([event], link: place.link.id, object: place.object, got: got)
        }
        return news
    }

    /// Скачать фото мастера в папку фото объекта. true — файл на месте; false — на сервере его уже нет.
    private func keepPhoto(_ id: UUID, of link: CrewLink) async throws -> Bool {
        let file = Self.photoFolder.appendingPathComponent(Self.filename(link.photoID(id)))
        // Прошлый раз скачали, а записать ответ не успели.
        if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 { return true }
        let data: Data
        do { data = try await call("v1/crew/\(link.key)/photos/\(id.uuidString.lowercased())", timeout: 90).data } catch Problem.gone { return false }
        guard UIImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: Self.photoFolder, withIntermediateDirectories: true)
            // Ответы забирает и фоновая проверка при запертом экране: файл должен записаться и тогда.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw Problem.message("Фото мастера не поместились: на iPhone мало места. Освободите место и попробуйте ещё раз.".tr)
        }
        return true
    }

    /// Что сервер рассказал о ссылке: открывал ли её мастер.
    private func note(_ item: CrewReply, _ place: Place, _ store: AppStore) {
        guard var known = memory[place.link.key] else { return }
        known.checkedAt = Date()
        known.openedAt = item.openedAt
        memory[place.link.key] = known
        // Открыл страницу, на которой уже было замечание, — значит, оно у него: просить «Отправить» незачем.
        if let opened = known.opened, let page = known.page { store.crewSaw(page, link: place.link, object: place.object, opened: opened) }
    }

    /// Ссылки этой установки, о которых мы не спросили: свои, но забытые, или созданные без ответа. true — нашлись.
    private func recognize(_ others: [CrewReply], _ unknown: [Place], _ store: AppStore) -> Bool {
        var found = false
        for item in others where memory[item.key] == nil {
            if let place = unknown.first(where: { $0.link.key == item.key }) {
                memory[item.key] = CrewMemory(object: place.object, worker: place.link.workerID)
                found = true
            } else if let place = places(store).first(where: { $0.link.key == item.key }) {
                // В объекте уже закрыта (на другом телефоне), а на сервере ещё открывается — закрыть и там.
                var known = CrewMemory(object: place.object, worker: place.link.workerID)
                known.closing = true
                memory[item.key] = known
            } else if let object = UUID(uuidString: item.object), let worker = UUID(uuidString: item.master),
                      let workspace = store.projectWorkspaces.first(where: { $0.id == object }), workspace.works?.link(of: worker) == nil,
                      let member = workspace.team?.first(where: { $0.id == worker }) {
                // Ссылку создали, а ответ до телефона не дошёл: она есть — вернуть её в объект.
                let link = CrewLink(key: item.key, url: Self.absolute(item.url), workerID: worker, worker: member.name, lang: AppLanguage.code, seen: item.saved)
                memory[item.key] = CrewMemory(object: object, worker: worker)
                store.updateWorks(in: object) { $0.links.append(link) }
                found = true
            }
        }
        foreign.formUnion(unknown.map(\.link.key).filter { memory[$0] == nil })
        return found
    }

    // MARK: Создать и закрыть

    /// Сделать ссылку мастеру открытого объекта. Уже есть своя открытая — вернётся она.
    func create(for member: ObjectTeamMember) async throws -> CrewLink {
        if store == nil { start(AppStore.main()) }
        guard let store, store.inObject, let object = store.activeProjectID, let workspace = store.workspaceSnapshot(object) else {
            throw Problem.message("Сначала выберите объект.".tr)
        }
        if let open = own(member.id, in: workspace) { return open }
        let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var link = CrewLink(key: "", url: "", workerID: member.id, worker: name.isEmpty ? "Мастер".tr : name, lang: AppLanguage.code)
        let page = store.crewPage(link, in: workspace, materials: store.crewMaterials())
        let answer: Answer
        do { answer = try await call("v1/crew", method: "POST", body: page.body) } catch {
            if error as? Problem == .old { support = .old }
            throw (error as? Problem) ?? .offline
        }
        guard let made = try? JSONDecoder().decode(CrewMade.self, from: answer.data), !made.link.key.isEmpty else { throw Problem.message("Сервер не ответил.".tr) }
        support = .ready
        link.key = made.link.key
        link.url = Self.absolute(made.link.url)
        // Такая ссылка уже была: прежние ответы записаны, начинаем с того места, где остановились.
        link.seen = made.again ? made.link.saved : 0
        memory[link.key] = CrewMemory(object: object, worker: member.id, page: page, pageAt: answer.date, need: made.need)
        present.insert(link.key)
        save()
        store.updateWorks(in: object) { book in
            // Закрытая ссылка этого мастера больше ни к чему: новая — вместо неё.
            book.links.removeAll { $0.workerID == member.id && !$0.isOpen }
            book.links.append(link)
        }
        changed(after: 0.1)
        return link
    }

    /// Своя открытая ссылка мастера в этом объекте.
    func own(_ worker: UUID, in workspace: ProjectWorkspace?) -> CrewLink? {
        workspace?.works?.links.last { $0.workerID == worker && $0.isOpen && memory[$0.key] != nil }
    }

    /// Закрыть ссылку. Сначала забираем последнее, что прислал мастер. true — закрыта; false — нет связи, закроется сама,
    /// как только связь появится.
    func close(_ link: CrewLink) async -> Bool {
        guard memory[link.key] != nil else { return false }
        memory[link.key]?.closing = true
        save()
        await fetch()
        // Просьба могла застать обмен на полпути.
        if memory[link.key] != nil, problem == nil { await fetch() }
        return memory[link.key] == nil
    }

    /// Передумали закрывать, пока ждали связь.
    func keepOpen(_ link: CrewLink) {
        memory[link.key]?.closing = false
        save()
        changed()
    }

    /// Закрыть на сервере всё, что пора: по просьбе, с другого телефона, после удаления мастера или объекта.
    private func closeWaiting(_ store: AppStore) async throws {
        let all = places(store)
        for (key, known) in memory {
            let place = all.first { $0.link.key == key }
            guard known.closing || place?.link.isOpen == false else { continue }
            var path = "v1/crew/\(key)"
            // Мастер успел прислать ещё — сначала забрать; объекта нет — забирать некуда.
            if let place { path += "?through=\(place.link.seen)" }
            do { _ = try await call(path, method: "DELETE") } catch Problem.more { continue } catch Problem.closed { /* уже закрыта */ }
            if let place { markClosed(place, store) } else { forget(key) }
        }
    }

    private func markClosed(_ place: Place, _ store: AppStore) {
        forget(place.link.key)
        store.updateWorks(in: place.object) { book in
            guard let index = book.links.firstIndex(where: { $0.id == place.link.id }), book.links[index].isOpen else { return }
            book.links[index].closedAt = Date()
        }
    }

    private func forget(_ key: String) {
        memory[key] = nil
        present.remove(key)
        save()
    }

    // MARK: Страница мастера — свежая

    /// «Обновить»: отправить нынешние работы и замечания и забрать новое.
    func update(_ link: CrewLink) async {
        await fetch()
        await publish(force: link.key)
    }

    /// В объекте что‑то поменялось: обновить страницы, когда человек остановится.
    private func changed(after seconds: Double = 4) {
        guard !memory.isEmpty else { return }
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.pause = nil
            await self?.publish()
        }
    }

    /// Уходят из приложения: недосланное — сейчас, пока iOS даёт на это время.
    private func leaving() {
        guard pause != nil else { return }
        pause?.cancel()
        pause = nil
        var time = UIBackgroundTaskIdentifier.invalid
        time = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(time)
            time = .invalid
        }
        Task { @MainActor in
            await publish()
            if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
        }
    }

    /// Отправить страницы, у которых содержимое поменялось или не хватает картинок. `force` — эту в любом случае.
    private func publish(force: String? = nil) async {
        // Одна отправка за раз: поменялось ещё что‑то — следующий круг увидит сам.
        if let updating {
            updateAgain = true
            await updating.value
            guard force != nil else { return }
        }
        let task = Task { await self.publishAll(force) }
        updating = task
        await task.value
        updating = nil
        if updateAgain { updateAgain = false; changed() }
    }

    private func publishAll(_ force: String?) async {
        guard let store, !ScreenshotMode.active else { return }
        watchMissing(store)
        for place in places(store) where place.link.isOpen {
            guard let known = memory[place.link.key], !known.closing, let workspace = store.projectWorkspaces.first(where: { $0.id == place.object }) else { continue }
            // Материалы считаются по открытому объекту; у остальных — прошлые, пока их не откроют.
            let materials = place.object == store.activeProjectID ? store.crewMaterials() : known.page?.materials ?? []
            let page = store.crewPage(place.link, in: workspace, materials: materials)
            guard page != known.page || !known.need.isEmpty || force == place.link.key else { continue }
            sending.insert(place.link.key)
            defer { sending.remove(place.link.key) }
            do {
                if page != known.page || force == place.link.key {
                    let answer = try await call("v1/crew/\(place.link.key)", method: "PUT", body: page.body)
                    guard let made = try? JSONDecoder().decode(CrewMade.self, from: answer.data) else { throw Problem.message("Сервер не ответил.".tr) }
                    memory[place.link.key]?.page = page
                    memory[place.link.key]?.pageAt = answer.date
                    memory[place.link.key]?.need = made.need
                    save()
                }
                try await sendPictures(place.link.key, workspace)
                problem = nil
            } catch Problem.closed {
                // Закрыли на сервере: последние ответы ещё можно забрать — это сделает обмен.
                await fetch()
            } catch {
                problem = (error as? Problem) ?? .offline
                if problem == .offline { break }
            }
        }
        save()
    }

    /// Картинки для мастера: фото замечаний и планы комнат.
    private func sendPictures(_ key: String, _ workspace: ProjectWorkspace) async throws {
        for name in memory[key]?.need ?? [] {
            // Фото этого замечания на этом iPhone может и не быть — тогда мастер увидит только слова.
            if let data = await Self.picture(name, workspace) {
                do { _ = try await call("v1/crew/\(key)/pictures/\(name)", method: "PUT", body: data, type: "image/jpeg", timeout: 90) } catch Problem.gone { /* уже не нужна */ }
            }
            memory[key]?.need.removeAll { $0 == name }
        }
    }

    /// Мастера убрали из команды или объект удалили — его ссылка закрывается сама: удаление ещё могут отменить, поэтому не сразу.
    private func watchMissing(_ store: AppStore) {
        var due = false
        for (key, known) in memory where !known.closing {
            let workspace = store.projectWorkspaces.first { $0.id == known.object }
            // У открытого объекта команда — в самом хранилище: в его записи она появляется вместе с другими полями.
            let team = known.object == store.activeProjectID ? store.projectTeam : workspace?.team ?? []
            let gone = workspace == nil || !team.contains { $0.id == known.worker }
            if !gone { present.insert(key) }
            var next = known
            if next.missing(gone, sure: present.contains(key)) { next.closing = true; due = true }
            else if gone, present.contains(key) { changed(after: CrewMemory.undoTime + 1) }
            if next != known { memory[key] = next }
        }
        if due { Task { await fetch() } }
    }

    // MARK: Прежняя ссылка: только смотреть

    /// Сервер ещё не умеет принимать ответы — мастер получит прежнюю страницу: размеры, материалы, свои работы и замечания.
    func readOnlyLink(for name: String, store: AppStore) async throws -> URL {
        var input = ObjectKit.input(store: store)
        input.works = store.kitWorks
        input.remarks = store.kitRemarks
        let text = ContractorKit.text(input, audience: .assignee(name), money: { CalculationEngine.money($0) })
        let plans = HouseBuildBox(value: Array(store.floorPlans.prefix(4)))
        let images = await Task.detached(priority: .userInitiated) {
            plans.value.compactMap { ServerAIClient.jpeg(DrawingsPDF.planPicture(plan: $0, proposal: $0.proposals.last, furniture: true), maxSide: 1600, quality: 0.8)?.base64EncodedString() }
        }.value
        let answer: Answer
        do { answer = try await call("v1/share", method: "POST", json: ["title": store.projectDisplayName, "text": text, "images": images]) } catch {
            throw (error as? Problem) ?? .offline
        }
        let json = (try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any]) ?? [:]
        guard let value = json["url"] as? String, let url = URL(string: value) else { throw Problem.message("Не получилось сделать ссылку.".tr) }
        return url
    }

    /// Умеет ли сервер принимать ответы: спрашиваем, пока человек читает, что увидит мастер.
    func checkSupport() async {
        guard support != .ready, !ScreenshotMode.active else { return }
        do {
            _ = try await call("v1/crew", timeout: 15)
            support = .ready
        } catch {
            if error as? Problem == .old { support = .old }
        }
    }

    // MARK: Запросы

    private struct Answer {
        var data: Data
        /// Часы сервера: по ним сравниваем, когда страница обновилась и когда мастер её открыл.
        var date: Date
    }

    private func call(_ path: String, method: String = "GET", json: [String: Any], timeout: TimeInterval = 30) async throws -> Answer {
        try await call(path, method: method, body: try? JSONSerialization.data(withJSONObject: json), timeout: timeout)
    }

    private func call(_ path: String, method: String = "GET", body: Data? = nil, type: String = "application/json", timeout: TimeInterval = 30) async throws -> Answer {
        guard let base = AIServerConfig.marketURL else { throw Problem.offline }
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        var request = AIServerConfig.request(base, parts[0], method: method, timeout: timeout, contentType: type)
        if parts.count == 2, let address = request.url?.absoluteString { request.url = URL(string: address + "?" + parts[1]) }
        request.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { throw Problem.offline }
        if http.statusCode == 200 { return Answer(data: data, date: http.value(forHTTPHeaderField: "Date").flatMap(Self.serverDate) ?? Date()) }
        let code = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["code"] as? String
        switch (http.statusCode, code) {
        case (404, "closed"): throw Problem.closed
        case (404, "gone"), (409, "unneeded"), (400, "photo"): throw Problem.gone
        case (409, "more"): throw Problem.more
        case (404, nil): throw Problem.old
        case (429, "busy"), (502, _), (503, _), (504, _): throw Problem.busy
        default: throw Problem.message(AIErrorText.server(data, status: http.statusCode))
        }
    }

    /// «Tue, 22 Dec 2026 14:20:31 GMT».
    private static func serverDate(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: text)
    }

    /// Сервер без своего адреса в настройках отдаёт ссылку без начала.
    private static func absolute(_ url: String) -> String {
        guard !url.hasPrefix("http"), let base = AIServerConfig.marketURL?.absoluteString else { return url }
        return base + url
    }

    // MARK: Файлы

    private static var photoFolder: URL { UserDataPaths.base.appendingPathComponent("MarkaryanProjectPhotos", isDirectory: true) }
    nonisolated static func filename(_ photo: UUID) -> String { "project-\(photo.uuidString).jpg" }

    private static var file: URL { UserDataPaths.base.appendingPathComponent("CrewLinks", isDirectory: true).appendingPathComponent("links.json") }

    private static func load() -> [String: CrewMemory] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: CrewMemory].self, from: data)) ?? [:]
    }

    private var saved: [String: CrewMemory] = [:]
    private func save() {
        guard memory != saved, !ScreenshotMode.active, let data = try? JSONEncoder().encode(memory) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil { saved = memory }
    }

    /// Картинка по её имени на странице: план комнаты рисуем, фото уменьшаем. nil — её здесь нет.
    private static func picture(_ name: String, _ workspace: ProjectWorkspace) async -> Data? {
        if let plan = workspace.floorPlans.first(where: { AppStore.crewPlanName($0, workspace) == name }) {
            let box = HouseBuildBox(value: plan)
            return await Task.detached(priority: .utility) {
                small(DrawingsPDF.planPicture(plan: box.value, proposal: box.value.proposals.last, furniture: true))
            }.value
        }
        guard let photo = workspace.projectPhotos.first(where: { $0.id.uuidString.lowercased() == name }) else { return nil }
        let url = photoFolder.appendingPathComponent(photo.filename)
        return await Task.detached(priority: .utility) { UIImage(contentsOfFile: url.path).flatMap { small($0) } }.value
    }

    /// До 1600 точек и полутора мегабайт — больше сервер не примет, да и мастеру со слабой связью ни к чему.
    nonisolated private static func small(_ image: UIImage) -> Data? {
        for (side, quality) in [(1600.0, 0.78), (1600.0, 0.6), (1200.0, 0.55)] {
            if let data = ServerAIClient.jpeg(image, maxSide: side, quality: quality), data.count <= 1_500_000 { return data }
        }
        return nil
    }

    #if DEBUG
    /// Для снимков экрана: состояние без сети.
    func stage(_ store: AppStore, support: Support, memory: [String: CrewMemory] = [:], checking: Bool = false, photosLeft: Int = 0, problem: Problem? = nil) {
        self.store = store
        self.support = support
        self.memory = memory
        isChecking = checking
        self.photosLeft = photosLeft
        self.problem = problem
    }
    #endif
}

// MARK: - Объект и ответы мастера

extension AppStore {
    /// Объект простыми значениями — для разбора ответов и для страницы мастера.
    func crewSite(_ workspace: ProjectWorkspace) -> CrewSite {
        CrewSite(object: workspace.id, name: workspace.displayName,
                 rooms: Dictionary(workspace.floorPlans.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first }),
                 tasks: workspace.tasks.map { CrewTask(id: $0.id, title: $0.title, worker: $0.assignee, due: $0.dueDate, done: $0.status == .done) })
    }

    /// Страница мастера, какой она должна быть сейчас.
    func crewPage(_ link: CrewLink, in workspace: ProjectWorkspace, materials: [String]) -> CrewContent {
        var link = link
        // Мастера переименовали в команде — на странице его имя тоже новое.
        let team = workspace.id == activeProjectID ? projectTeam : workspace.team ?? []
        if let name = team.first(where: { $0.id == link.workerID })?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { link.worker = name }
        let rooms = workspace.floorPlans.sorted { $0.createdAt < $1.createdAt }.map { plan in
            CrewContent.Room(name: plan.name.tr,
                             line: String(format: "%@ · периметр %@ · потолок %@".tr, Units.area(plan.area), Units.length(plan.perimeter), Units.length(plan.ceilingHeight)),
                             photo: Self.crewPlanName(plan, workspace))
        }
        return (workspace.works ?? ObjectWorks()).crewContent(link, site: crewSite(workspace), rooms: rooms, materials: materials)
    }

    /// Имя картинки плана: комнату поправили — имя другое, и на страницу уходит новый рисунок.
    nonisolated static func crewPlanName(_ plan: FloorPlan, _ workspace: ProjectWorkspace) -> String {
        let id = plan.id.uuidString
        let edited = workspace.stamps?[ProjectWorkspace.SyncKey.plan + id] ?? plan.createdAt
        return "plan-\(id.lowercased().prefix(8))-\(Int(edited.timeIntervalSince1970))"
    }

    /// Материалы открытого объекта для мастера: название, сколько и чего. Цен нет.
    func crewMaterials() -> [String] {
        ObjectPurchase.lines(store: self).map { line in
            "\(line.name): \(CalculationEngine.format((line.quantity * 10).rounded() / 10)) \(line.unit)" + (line.packs.map { " (\($0) × \(line.pack ?? ""))" } ?? "")
        }
    }

    /// Записать ответы мастера: отчёт за день, сданная работа или исправленное замечание — и фото, которые уже лежат на диске.
    func takeCrew(_ events: [CrewEvent], link: UUID, object: UUID, got: Set<UUID>) -> [CrewNews] {
        guard let workspace = workspaceSnapshot(object) else { return [] }
        let site = crewSite(workspace)
        var taken = CrewTaken()
        updateWorks(in: object) { taken = $0.take(events, link: link, site: site, got: got) } photos: { taken.photos }
        return taken.news
    }

    /// Мастер открыл страницу: замечания, которые на ней были, у него.
    func crewSaw(_ page: CrewContent, link: CrewLink, object: UUID, opened: Date) {
        guard let workspace = projectWorkspaces.first(where: { $0.id == object }), workspace.works?.remarks.contains(where: \.needsSending) == true else { return }
        let site = crewSite(workspace)
        updateWorks(in: object) { $0.markSeen(page, link: link, site: site, opened: opened) }
    }

    /// То же, что `updateWorks`, но для любого объекта: ответ мастера приходит и в тот, который сейчас не открыт.
    /// `photos` — фото, которые появились вместе с правкой.
    func updateWorks(in object: UUID, _ change: (inout ObjectWorks) -> Void, photos: () -> [CrewTaken.Photo] = { [] }) {
        if object == activeProjectID {
            updateWorks(change)
            let fresh = photos()
            if !fresh.isEmpty { projectPhotos = Self.adding(fresh, to: projectPhotos) }
            return
        }
        guard let old = workspaceSnapshot(object) else { return }
        var next = old, book = old.works ?? ObjectWorks()
        change(&book)
        book.nameRooms(Dictionary(old.floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
        book.tidy()
        next.works = book.isEmpty ? nil : book
        next.projectPhotos = Self.adding(photos(), to: old.projectPhotos)
        guard next.works != old.works else { return }
        next.recordChanges(from: old, plansChanged: false)
        replaceWorkspace(next)
        if ObjectSync.code(object) != nil { Task { await ObjectSync.refresh(self, object: object, force: true) } }
    }

    /// Новые фото — на своё место по времени: свежие первыми.
    private static func adding(_ fresh: [CrewTaken.Photo], to photos: [ProjectPhoto]) -> [ProjectPhoto] {
        var out = photos
        for item in fresh where !out.contains(where: { $0.id == item.id }) {
            let photo = ProjectPhoto(id: item.id, createdAt: item.date, caption: item.caption, filename: CrewInbox.filename(item.id), roomID: item.roomID)
            out.insert(photo, at: out.firstIndex { $0.createdAt <= item.date } ?? out.endIndex)
        }
        return out
    }

    // MARK: Принять или вернуть

    /// Как называется сданная работа или задача; nil — её уже удалили.
    func handedTitle(_ handover: Handover) -> String? {
        handover.isTask ? projectTasks.first { $0.id == handover.id }?.title : objectWorks.schedule.first { $0.id == handover.id }?.titleWithPlace
    }

    /// Сданное этим мастером, что ждёт хозяина.
    func handedOver(by worker: UUID) -> [Handover] {
        objectWorks.handovers.filter { item in
            guard item.workerID == worker, handedTitle(item) != nil else { return false }
            guard item.isTask else { return item.waits }
            return item.status != .returned && projectTasks.first { $0.id == item.id }?.status != .done
        }.sorted { $0.at < $1.at }
    }

    /// Принять работу или задачу, которую мастер сдал по ссылке. Возвращает, что вернёт «Отменить» (`undoHandover`).
    @discardableResult
    func acceptHandover(_ id: UUID) -> ObjectWorks.HandoverUndo? {
        var undo: ObjectWorks.HandoverUndo?
        updateWorks { undo = $0.acceptHandover(id) }
        if undo?.handover.isTask == true, let index = projectTasks.firstIndex(where: { $0.id == id }) {
            undo?.task = projectTasks[index].status.rawValue
            projectTasks[index].status = .done
        }
        return undo
    }

    /// Ещё не готово: мастер увидит на своей странице, что поправить.
    @discardableResult
    func returnHandover(_ id: UUID, note: String) -> ObjectWorks.HandoverUndo? {
        var undo: ObjectWorks.HandoverUndo?
        updateWorks { undo = $0.returnHandover(id, note: note) }
        return undo
    }

    func undoHandover(_ undo: ObjectWorks.HandoverUndo) {
        updateWorks { $0.undo(undo) }
        if let status = undo.task.flatMap(ProjectTaskStatus.init(rawValue:)), let index = projectTasks.firstIndex(where: { $0.id == undo.handover.id }) {
            projectTasks[index].status = status
        }
    }
}
