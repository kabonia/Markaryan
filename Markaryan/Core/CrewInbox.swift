import Combine
import Foundation
import UIKit

// MARK: - «Ссылка мастеру»: сеть
//
// Создаёт и закрывает ссылки, держит страницу мастера свежей (поменялись его работы, сроки или замечания — страница
// обновится сама через несколько секунд) и забирает его ответы: при входе в приложение, при открытии «Работ», по просьбе
// и в фоне. Во что превращается ответ — правила CrewLink.swift, запись в объект — AppStore+Crew.swift; здесь — порядок:
// записали слова → сохранили на диск → сказали серверу «записано» → скачали фото → сказали «забрано». Оборвалось в любом
// месте — следующий раз продолжит, и ничего не запишется дважды и не потеряется.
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
            case .old: return "Пока мастер может только смотреть: ответы по ссылке появятся позже.".tr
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
    /// Страницы, которые сейчас обновляются.
    @Published private(set) var sending = Set<String>()
    /// Почему в последний раз не вышло; nil — всё в порядке.
    @Published private(set) var problem: Problem?

    /// Сколько фото мастеров ещё скачать.
    var photosLeft: Int { memory.values.reduce(0) { $0 + $1.photos.count } }

    /// Это фото мастера ещё скачивается; номер — как в записях объекта.
    func isComing(_ photo: UUID) -> Bool { memory.values.contains { $0.photos.contains { $0.id == photo } } }

    /// Пришло новое — кто бы за ним ни сходил: вход в приложение, экран или фоновая проверка. Каждая новость — один раз.
    var onNews: (([CrewNews]) -> Void)?

    private weak var store: AppStore?
    private var bag = Set<AnyCancellable>()
    private var checking: Task<[CrewNews], Never>?
    private var updating: Task<Void, Never>?
    private var updateAgain = false
    private var pause: Task<Void, Never>?
    private var checkedAt = Date.distantPast
    /// До какого времени отвечать: в фоне его немного.
    private var deadline = Date.distantFuture
    /// Ссылки, чьи мастер и объект были на месте в этот запуск: пропали — значит, их удалили.
    private var present = Set<String>()
    /// Ссылки объекта, сделанные на другом iPhone.
    private var foreign = Set<String>()
    /// Память ссылок аккаунта, из которого вышли: вернётся тот же человек — фото, которых не дождались, докачаются.
    private var parked: [String: CrewMemory] = [:] { didSet { if parked != oldValue { _ = Self.write(parked, Self.parkedFile) } } }

    // MARK: Запуск

    /// Один раз при запуске приложения; повторные вызовы ничего не делают.
    func start(_ store: AppStore) {
        guard self.store !== store else { return }
        self.store = store
        guard !ScreenshotMode.active else { return }
        memory = Self.load(Self.file)
        saved = memory
        parked = Self.load(Self.parkedFile)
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
        guard !inBackground else { return }
        await refresh(force: photosLeft > 0)
        // Застали фоновую проверку, а она фото не качает.
        if photosLeft > 0, problem == nil { await fetch() }
        if !memory.isEmpty { await publish() }
    }

    /// Вошли в аккаунт или вышли из него. Чужую для нового номера ссылку сервер назвал бы закрытой, поэтому прежние не спрашиваем: они
    /// остаются в объекте открытыми, а свои сервер перечислит сам (`recognize`).
    func changedPerson() {
        parked.merge(memory) { $1 }
        memory = [:]
        foreign = []
        present = []
        save()
        Task {
            // Обмен, начатый под прежним номером, — дождаться: его ответ — о других ссылках.
            _ = await checking?.value
            foreign = []
            await fetch()
        }
    }

    private var inBackground: Bool { UIApplication.shared.applicationState == .background }

    // MARK: Забрать ответы

    /// Забрать новое. Без `force` — не чаще раза в минуту: зовут при каждом входе и открытии «Работ».
    func refresh(force: Bool = false) async {
        guard force || Date().timeIntervalSince(checkedAt) > 60 else { return }
        await fetch()
    }

    /// Забрать новое от мастеров по всем объектам и записать. Возвращает новости по видам: фото, сообщение, «Готово»,
    /// «Исправил» — из них делают уведомления; каждая новость возвращается один раз.
    ///
    /// Можно звать без экрана и в фоне: уложится в 20 секунд, хранилище откроет само, а фото оставит на потом — они
    /// скачаются, когда человек откроет приложение. Ссылок на этом iPhone нет — ни хранилище, ни сеть не трогает.
    @discardableResult
    func fetch() async -> [CrewNews] {
        if let checking {
            // Уже спрашиваем: новости получит тот, кто спросил первым.
            _ = await checking.value
            return []
        }
        if store == nil {
            guard !Self.load(Self.file).isEmpty else { return [] }
            start(AppStore.main())
        }
        guard let store, !ScreenshotMode.active else { return [] }
        let task = Task { await self.exchange(store) }
        checking = task
        return await task.value
    }

    /// Ссылка и объект, где она лежит.
    private struct Place { let object: UUID; let link: CrewLink }

    private func places(_ store: AppStore) -> [Place] {
        store.projectWorkspaces.flatMap { workspace in (workspace.works?.links ?? []).map { Place(object: workspace.id, link: $0) } }
    }

    private func exchange(_ store: AppStore) async -> [CrewNews] {
        let quiet = inBackground
        deadline = quiet ? Date().addingTimeInterval(20) : .distantFuture
        isChecking = true
        defer { isChecking = false; deadline = .distantFuture; checking = nil }
        var news: [CrewNews] = []
        do {
            // Каждый круг подтверждает записанное в прошлом и спрашивает следующее.
            for _ in 0..<40 {
                let all = places(store)
                let mine = all.filter { memory[$0.link.key] != nil }
                let unknown = all.filter { $0.link.isOpen && memory[$0.link.key] == nil && !foreign.contains($0.link.key) }
                guard !mine.isEmpty || !unknown.isEmpty else { break }
                let asks = mine.map { ask($0.link) }
                let answer = try await call("v1/crew/sync", method: "POST", json: ["links": asks])
                guard let reply = try? JSONDecoder().decode(CrewReplies.self, from: answer.data) else { throw Problem.message("Сервер не ответил.".tr) }
                support = .ready
                // Закрывали не здесь: вдруг это ответ гостю, а из аккаунта вышли на другом телефоне.
                if reply.links.contains(where: { $0.closed && memory[$0.key]?.closing == false }), await !LoginCenter.shared.trustsGone() { break }
                var again = recognize(reply.others, unknown, store)
                for item in reply.links {
                    guard let place = mine.first(where: { $0.link.key == item.key }) else { continue }
                    if !item.closed { note(item, place, store) }
                    // Слова записал другой телефон хозяина — сюда нужны только фото.
                    let late = store.lateCrewPhotos(item.events, link: place.link.id, object: place.object)
                    let waiting = Set(memory[item.key]?.photos.map(\.source) ?? [])
                    memory[item.key]?.photos += late.filter { !waiting.contains($0.source) }
                    let last = item.events.map(\.n).max() ?? 0
                    memory[item.key]?.here = item.more ? max(last, memory[item.key]?.here ?? 0) : max(last, place.link.seen)
                    if !late.isEmpty || item.more { again = true }
                    if item.events.contains(where: { $0.n > place.link.seen }) {
                        let taken = store.takeCrew(item.events, link: place.link.id, object: place.object)
                        let known = Set(memory[item.key]?.photos.map(\.source) ?? [])
                        memory[item.key]?.photos += taken.photos.filter { !known.contains($0.source) }
                        news += taken.news
                        again = true
                    } else if item.closed, memory[item.key]?.photos.isEmpty == true {
                        markClosed(place, store)
                    }
                }
                // Сначала — что осталось скачать, потом сами записи: оборвётся между ними — ответ просто запишется ещё раз.
                save()
                store.flush()
                if !quiet, try await loadPhotos(store) { again = true }
                guard again else { break }
            }
            try await closeWaiting(store)
            checkedAt = Date()
            problem = nil
        } catch {
            let reason = (error as? Problem) ?? .offline
            if reason == .old { support = .old }
            // Фоновая проверка не удалась — человеку об этом знать незачем: спросим ещё раз, когда он войдёт.
            if !quiet { problem = reason }
        }
        if !news.isEmpty { onNews?(news) }
        save()
        return news
    }

    /// «Что нового по этой ссылке»: до какого ответа записаны слова и до какого забраны и фото.
    private func ask(_ link: CrewLink) -> [String: Any] {
        let after = memory[link.key]?.after(link.seen) ?? link.seen, got = memory[link.key]?.got(after) ?? 0
        return ["id": link.key, "after": after, "got": got]
    }

    /// Скачать фото, которые ждут; каждое сразу появляется в объекте. true — что‑то забрали, пора сказать серверу.
    private func loadPhotos(_ store: AppStore) async throws -> Bool {
        var moved = false
        defer { if moved { save() } }
        for (key, known) in memory where !known.photos.isEmpty {
            guard let place = places(store).first(where: { $0.link.key == key }) else { continue }
            for photo in known.photos {
                if try await keepPhoto(photo, key) {
                    store.addCrewPhoto(photo, filename: Self.filename(photo.id), object: place.object)
                } else if photo.isLate != true {
                    store.updateWorks(in: place.object) { $0.lose([photo.id]) }
                }
                memory[key]?.photos.removeAll { $0.source == photo.source }
                photosMoved = true
                moved = true
            }
        }
        return moved
    }

    /// Скачать фото мастера в папку фото объекта. true — файл на месте; false — на сервере его уже нет.
    private func keepPhoto(_ photo: CrewTaken.Photo, _ key: String) async throws -> Bool {
        let file = Self.photoFolder.appendingPathComponent(Self.filename(photo.id))
        // Прошлый раз скачали, а запомнить не успели.
        if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 { return true }
        let data: Data
        do { data = try await call("v1/crew/\(key)/photos/\(photo.source.uuidString.lowercased())", timeout: 90).data } catch Problem.gone { return false } catch Problem.closed { return false }
        guard UIImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: Self.photoFolder, withIntermediateDirectories: true)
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

    private func guest(_ memory: CrewMemory, here: Int = 0) -> CrewMemory {
        var next = memory
        next.isGuest = true
        next.here = here
        return next
    }

    /// Ссылки этой установки, о которых мы не спросили: свои, но забытые, или созданные без ответа. true — нашлись.
    private func recognize(_ others: [CrewReply], _ unknown: [Place], _ store: AppStore) -> Bool {
        var found = false
        for item in others where memory[item.key] == nil {
            if let place = places(store).first(where: { $0.link.key == item.key }) {
                memory[item.key] = parked.removeValue(forKey: item.key) ?? guest(CrewMemory(object: place.object, worker: place.link.workerID))
                // В объекте уже закрыта (на другом телефоне), а на сервере ещё открывается — закрыть и там.
                if !place.link.isOpen { memory[item.key]?.closing = true }
                found = true
            } else if let object = UUID(uuidString: item.object), let worker = UUID(uuidString: item.master),
                      let workspace = store.projectWorkspaces.first(where: { $0.id == object }), workspace.works?.link(of: worker) == nil,
                      let member = workspace.team?.first(where: { $0.id == worker }) {
                // Ссылку создали, а ответ до телефона не дошёл: она есть — вернуть её в объект.
                let link = CrewLink(key: item.key, url: Self.absolute(item.url), workerID: worker, worker: member.name, lang: AppLanguage.code, seen: item.saved)
                memory[item.key] = guest(CrewMemory(object: object, worker: worker), here: item.saved)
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
        // Пока ждали ответа, эту ссылку уже вернул в объект обмен.
        if let open = own(member.id, in: store.workspaceSnapshot(object)), open.key == made.link.key { return open }
        link.key = made.link.key
        link.url = Self.absolute(made.link.url)
        // Такая ссылка уже была: прежние ответы записаны, начинаем с того места, где остановились.
        link.seen = made.again ? made.link.saved : 0
        memory[link.key] = CrewMemory(object: object, worker: member.id, page: page, pageAt: answer.date, need: made.need)
        memory[link.key]?.here = link.seen
        present.insert(link.key)
        save()
        store.updateWorks(in: object) { book in
            // Закрытая ссылка этого мастера больше ни к чему: новая — вместо неё.
            book.links.removeAll { $0.workerID == member.id && !$0.isOpen }
            book.links.append(link)
        }
        store.flush()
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
        // Просьба могла застать обмен на полпути, а мастер — прислать ещё одно сообщение.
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
            // Закрыть — значит удалить и фото: сначала забираем все. Объекта уже нет — забирать некуда.
            guard known.photos.isEmpty || place == nil else { continue }
            var path = "v1/crew/\(key)"
            if let place { path += "?through=\(place.link.seen)" }
            do { _ = try await call(path, method: "DELETE") } catch Problem.more { continue } catch Problem.closed { /* уже закрыта */ }
            if let place { markClosed(place, store) } else { forget(key) }
        }
    }

    private func markClosed(_ place: Place, _ store: AppStore) {
        forget(place.link.key)
        guard place.link.isOpen else { return }
        store.updateWorks(in: place.object) { book in
            if let index = book.links.firstIndex(where: { $0.id == place.link.id }) { book.links[index].closedAt = Date() }
        }
    }

    private func forget(_ key: String) {
        memory[key] = nil
        present.remove(key)
        save()
    }

    // MARK: Страница мастера — свежая

    /// «Обновить»: забрать новое и отправить нынешние работы и замечания.
    func update(_ link: CrewLink) async {
        await fetch()
        await publish(force: link.key)
    }

    /// В объекте что‑то поменялось: обновить страницы, когда человек остановится.
    private func changed(after seconds: Double = 4) {
        guard !memory.isEmpty, !inBackground else { return }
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
        // Одна отправка за раз: поменялось ещё что‑то — отправим следом.
        while let running = updating {
            if force == nil { updateAgain = true }
            await running.value
            guard force != nil else { return }
        }
        let task = Task { await self.publishAll(force) }
        updating = task
        await task.value
        if updateAgain { updateAgain = false; changed() }
    }

    private func publishAll(_ force: String?) async {
        defer { updating = nil }
        guard let store, !ScreenshotMode.active else { return }
        watchMissing(store)
        for place in places(store) where place.link.isOpen {
            let key = place.link.key
            guard let known = memory[key], !known.closing, let workspace = store.projectWorkspaces.first(where: { $0.id == place.object }) else { continue }
            // Мастера здесь не знают — и дел его не видно: страницу обновит телефон, который знает.
            guard workspace.team?.contains(where: { $0.id == place.link.workerID }) == true else { continue }
            // Страницу собирали не здесь: что на ней из материалов, узнаем, когда объект откроют.
            if known.page == nil, place.object != store.activeProjectID { continue }
            // Материалы считаются по открытому объекту; у остальных — прошлые, пока их не откроют.
            let materials = place.object == store.activeProjectID ? store.crewMaterials() : known.page?.materials ?? []
            var page = store.crewPage(place.link, in: workspace, materials: materials)
            if known.isGuest { page.keepPhotos = true }
            // На сервере такая же, с того телефона, где ссылку сделали: переписывать её незачем, пока здесь ничего не поменяли.
            if known.isGuest, known.page == nil, force != key {
                memory[key]?.page = page
                continue
            }
            guard page != known.page || !known.need.isEmpty || force == key else { continue }
            sending.insert(key)
            defer { sending.remove(key) }
            do {
                if page != known.page || force == key {
                    let answer = try await call("v1/crew/\(key)", method: "PUT", body: page.body)
                    guard let made = try? JSONDecoder().decode(CrewMade.self, from: answer.data) else { throw Problem.message("Сервер не ответил.".tr) }
                    memory[key]?.page = page
                    memory[key]?.pageAt = answer.date
                    memory[key]?.need = made.need
                    save()
                }
                try await sendPictures(key, workspace)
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
            let gone = workspace?.team?.contains { $0.id == known.worker } != true
            if !gone { present.insert(key) }
            var next = known
            if next.missing(gone, sure: present.contains(key), noObject: workspace == nil) { next.closing = true; due = true }
            else if gone, present.contains(key) { changed(after: CrewMemory.undoTime + 1) }
            if next != known { memory[key] = next }
        }
        if due { Task { await fetch() } }
    }

    // MARK: Прежняя ссылка: только смотреть

    /// Сервер ещё не умеет принимать ответы — мастер получит прежнюю страницу: размеры, материалы, свои работы и замечания.
    func readOnlyLink(for name: String, store: AppStore) async throws -> URL {
        let text = ObjectKit.text(store: store, audience: .assignee(name))
        let plans = HouseBuildBox(value: Array(store.floorPlans.prefix(4)))
        let images = await Task.detached(priority: .userInitiated) {
            plans.value.compactMap { ServerAIClient.jpeg(DrawingsPDF.planPicture(plan: $0, proposal: $0.proposals.last, furniture: true), maxSide: 1600, quality: 0.8)?.base64EncodedString() }
        }.value
        let answer: Answer
        do { answer = try await call("v1/share", method: "POST", json: ["title": store.projectDisplayName, "text": text, "images": images, "to": name], timeout: 60) } catch {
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
        let left = deadline.timeIntervalSinceNow
        guard let base = AIServerConfig.marketURL, left > 2 else { throw Problem.offline }
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        var request = AIServerConfig.request(base, parts[0], method: method, timeout: min(timeout, left), contentType: type)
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
    nonisolated private static func filename(_ photo: UUID) -> String { "project-\(photo.uuidString).jpg" }

    /// Память о ссылках читается и при запертом экране (после первой разблокировки): ответы забирает и фоновая проверка.
    private static var file: URL { UserDataPaths.base.appendingPathComponent("CrewLinks", isDirectory: true).appendingPathComponent("links.json") }
    private static var parkedFile: URL { file.deletingLastPathComponent().appendingPathComponent("away.json") }

    private static func load(_ file: URL) -> [String: CrewMemory] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: CrewMemory].self, from: data)) ?? [:]
    }

    /// false — не записалось.
    private static func write(_ memory: [String: CrewMemory], _ file: URL) -> Bool {
        guard !ScreenshotMode.active, let data = try? JSONEncoder().encode(memory) else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    private var saved: [String: CrewMemory] = [:]
    /// Фото уже в объекте, а в памяти на диске ещё ждут.
    private var photosMoved = false

    private func save() {
        guard memory != saved, !ScreenshotMode.active else { return }
        // «Фото забрано» — только после того, как сам объект с этим фото на диске.
        if photosMoved { store?.flush(); photosMoved = false }
        if Self.write(memory, Self.file) { saved = memory }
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
    func stage(_ store: AppStore, support: Support, memory: [String: CrewMemory] = [:], checking: Bool = false, problem: Problem? = nil) {
        self.store = store
        self.support = support
        self.memory = memory
        isChecking = checking
        self.problem = problem
    }
    #endif
}
