import SwiftUI

// MARK: - «Сравнить магазины»: список закупки и поиск цен в приложении
//
// Какой магазин выгоднее — Core/ShopCompare.swift, слова — Core/ShopWords.swift, экран — Views/ShopCompareView.swift.

/// Поиск ничего не нашёл ни для одной позиции: это ответ, а не сбой — второй раз те же позиции искать не предлагаем.
struct ShopPricesNotFound: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Список закупки объекта: прочитать, поправить и сказать открытой «Закупке».
@MainActor enum ShopDesk {
    private static let io = ShoppingListStore()

    static func project(_ store: AppStore) -> String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    /// Как «Закупка» при открытии: посчитанное в объекте подтягивается само, позиции удалённых комнат уходят.
    static func load(_ store: AppStore) -> ShoppingList {
        speak()
        let key = project(store)
        let saved = io.load(key)
        var list = saved ?? ShoppingList(projectKey: key, title: store.projectDisplayName, reservePercent: 0)
        list.title = store.projectDisplayName
        list.dropMissingRooms(existing: Set(store.floorPlans.map(\.id)))
        for payload in ShoppingImportPayload.project(store: store) { list.merge(payload.lines, from: payload.source, automatic: true) }
        // Номера новых позиций должны остаться теми же: по ним раскладываем по магазинам.
        if list != saved, !list.isEmpty { try? io.save(list) }
        return io.current(key) ?? list
    }

    /// Поправить свежий список из файла: пока открыт этот экран, его мог изменить соавтор. Копию берём свою (`load`), а не ту, что
    /// открыта в «Закупке»: хранилище узнаёт по ней, что именно изменили. nil — записать не вышло.
    @discardableResult
    static func edit(_ project: String, _ change: (inout ShoppingList) -> Void) -> ShoppingList? {
        guard var list = io.load(project) else { return nil }
        change(&list)
        guard (try? io.save(list)) != nil else { return nil }
        NotificationCenter.default.post(name: ShoppingListStore.received, object: project)
        return io.current(project)
    }

    static func current(_ project: String) -> ShoppingList? { io.current(project) }

    /// Названия, единицы и числа списка — на языке приложения (Core их только собирает).
    static func speak() {
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
    }
}

/// Поиск цен по городу. Живёт здесь, а не в экране: ушли с экрана — поиск идёт, а найденное само ложится в закупку.
@MainActor final class ShopSearch: ObservableObject {
    static let shared = ShopSearch()

    struct Found: Equatable {
        /// У скольких позиций появилась цена, сколько искали и до скольких поиск не дошёл.
        var priced: Int
        var asked: Int
        var skipped = 0
        /// Слова сервера, когда не нашлось ничего (там же — о кредитах).
        var note: String?
    }

    struct Failure: Equatable {
        var text: String
        var needsTopUp = false
    }

    enum State: Equatable {
        case running(items: Int, since: Date)
        case failed(Failure)
        case found(Found)
    }

    /// По объектам: в двух объектах поиски идут сами по себе.
    @Published private(set) var states: [String: State] = [:]
    /// Сколько экранов сравнения открыто у объекта: видит сам — плашка не нужна.
    private var watching: [String: Int] = [:]
    private var titles: [String: String] = [:]
    private var plates: [String: Task<Void, Never>] = [:]

    func isRunning(_ project: String) -> Bool { if case .running = states[project] { return true } else { return false } }

    // MARK: Запуск

    /// Найти цены этих позиций. Больше сорока за раз сервер не берёт — остальные следующим поиском.
    func start(_ table: ShopTable, rows: [ShopTable.Row], city: String, project: String, title: String) {
        let asks = Array(ShopAsk.all(rows.map(\.need)).prefix(ShopRules.searchLimit))
        guard !asks.isEmpty, !isRunning(project) else { return }
        run(ShopTicket(city: city, asks: asks, prefer: table.sitesToAsk, at: Date()), project: project, title: title)
    }

    /// Приложение закрыли, пока шёл поиск: спрашиваем с тем же ключом — оплаченное отдадут без второго списания.
    func resume(_ project: String, title: String) {
        guard !isRunning(project), let ticket = Self.ticket(project), ticket.resumes() else { return }
        run(ticket, project: project, title: title)
    }

    /// «Повторить» после неудачи: тот же запрос. Времени прошло много — он считается новым, как и у любого поиска.
    func retry(_ project: String, title: String) {
        guard !isRunning(project), var ticket = Self.ticket(project) else { return }
        ticket.failed = false
        if !ticket.resumes() { ticket.at = Date() }
        run(ticket, project: project, title: title)
    }

    func canRetry(_ project: String) -> Bool { Self.ticket(project) != nil }

    /// Прочитали — карточка об итоге больше не нужна.
    func dismiss(_ project: String) {
        guard !isRunning(project) else { return }
        states[project] = nil
        Self.setTicket(nil, project)
    }

    private func run(_ ticket: ShopTicket, project: String, title: String) {
        Self.setTicket(ticket, project)
        titles[project] = title
        withAnimation(.snappy) { states[project] = .running(items: ticket.items, since: Date()) }
        refreshPlate(project)
        Task {
            do { finish(try await ask(ticket, project), ticket, project) } catch { fail(error, ticket, project) }
            await BillingCenter.shared.refresh()
        }
    }

    private func ask(_ ticket: ShopTicket, _ project: String) async throws -> ShopSearchAnswer {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.noKey }
        let items = ticket.asks.map(\.body), client = ServerAIClient(base: base)
        var left = 2
        while true {
            do {
                let data = try await client.shopPrices(city: ticket.city, items: items, prefer: ticket.prefer, requestKey: ticket.key(project))
                return try JSONDecoder().decode(ShopSearchAnswer.self, from: data)
            } catch let error as URLError where left > 0 && [.timedOut, .networkConnectionLost].contains(error.code) {
                // Длинный список ищется дольше, чем держится связь: сервер продолжает, а тот же ключ второй раз не списывает.
                left -= 1
                try await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: Итог

    private func finish(_ answer: ShopSearchAnswer, _ ticket: ShopTicket, _ project: String) {
        let known = ShopDesk.current(project)?.shops.prices.map(\.shop) ?? []
        store(answer.found(for: ticket.asks, known: known, city: ticket.city), ticket, project, note: nil)
    }

    private func store(_ found: ShopSearchAnswer.Found, _ ticket: ShopTicket, _ project: String, note: String?) {
        let saved = ShopDesk.edit(project) { list in
            for price in found.prices { list.shops.put(price) }
            list.shops.mark(found.searched, city: ticket.city)
        }
        guard saved != nil else {
            // Объект удалили, пока искали, — класть некуда; иначе на iPhone нет места: билет остаётся, повтор бесплатный.
            guard ShopDesk.current(project) != nil else { return clear(project) }
            return fail(ClaudeError.api("Цены нашлись, но на iPhone нет места их записать. Освободите место и нажмите «Повторить» — полчаса это бесплатно."), ticket, project)
        }
        Self.setTicket(nil, project)
        let result = Found(priced: Set(found.prices.map(\.item)).count, asked: ticket.items, skipped: found.skipped, note: note)
        withAnimation(.snappy) { states[project] = .found(result) }
        if watching[project, default: 0] > 0 { Haptics.success() }
        UIAccessibility.post(notification: .announcement, argument: Self.text(result))
        finishPlate(project, stage: Self.text(result), failed: false)
    }

    private func clear(_ project: String) {
        Self.setTicket(nil, project)
        states[project] = nil
        TaskCenter.shared.dismiss(Self.plate(project))
    }

    private func fail(_ error: Error, _ ticket: ShopTicket, _ project: String) {
        if let nothing = error as? ShopPricesNotFound {
            return store(.init(prices: [], searched: ticket.asks.flatMap(\.keys), skipped: 0), ticket, project, note: nothing.message)
        }
        // Объект удалили, пока искали, — говорить не о чем.
        guard ShopDesk.current(project) != nil else { return clear(project) }
        var known = ticket
        known.failed = true
        Self.setTicket(known, project)
        let offline = (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed].contains($0.code) } ?? false
        let failure = Failure(text: offline ? "Нет связи с интернетом. Проверьте связь и нажмите «Повторить».".tr : error.localizedDescription,
                              needsTopUp: (error as? ClaudeError)?.needsTopUp ?? false)
        withAnimation(.snappy) { states[project] = .failed(failure) }
        // Экран сравнения открыт — причина на нём; ушли — скажет помощник.
        if watching[project, default: 0] == 0 { HelperCenter.shared.failed(error, action: "Цены в магазинах") } else { Haptics.warning() }
        finishPlate(project, stage: "Не получилось".tr, failed: true)
    }

    /// «Цены нашлись: 14 из 18 позиций».
    static func text(_ found: Found) -> String {
        guard found.priced > 0 else { return "Цен не нашлось".tr }
        return String(format: "Цены нашлись: %@".tr, ShopWords.items(found.priced, of: found.asked))
    }

    /// Ответ пришёл, а приложение было закрыто: найти, чей это поиск, и записать цены. Возвращает объект; nil — билета нет.
    func receive(_ data: Data, key: String) -> UUID? {
        let projects = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.ticketPrefix) }.map { String($0.dropFirst(Self.ticketPrefix.count)) }
        guard let project = projects.first(where: { Self.ticket($0)?.key($0) == key }), let ticket = Self.ticket(project),
              let answer = try? JSONDecoder().decode(ShopSearchAnswer.self, from: data) else { return nil }
        finish(answer, ticket, project)
        return UUID(uuidString: project)
    }

    // MARK: Билет на диске

    private static let ticketPrefix = ShopPriceBook.ticketPrefix
    private static func ticketKey(_ project: String) -> String { ticketPrefix + project }
    private static func ticket(_ project: String) -> ShopTicket? {
        guard let ticket = UserDefaults.standard.data(forKey: ticketKey(project)).flatMap({ try? JSONDecoder().decode(ShopTicket.self, from: $0) }) else { return nil }
        // Неделю назад не вышло — это уже другой список и другие цены.
        guard Date().timeIntervalSince(ticket.at) < 3 * 86_400 else { setTicket(nil, project); return nil }
        return ticket
    }
    private static func setTicket(_ ticket: ShopTicket?, _ project: String) {
        UserDefaults.standard.set(ticket.flatMap { try? JSONEncoder().encode($0) }, forKey: ticketKey(project))
    }

    // MARK: Плашка, пока экран сравнения закрыт

    private static func plate(_ project: String) -> String { "shops-" + project }

    /// Экран сравнения открыли или закрыли.
    func watch(_ project: String, _ on: Bool) {
        watching[project] = max(0, watching[project, default: 0] + (on ? 1 : -1))
        // Итог поиска прочитали и ушли — в следующий раз сверху сразу ответ.
        if !on, watching[project] == 0, case .found = states[project] { states[project] = nil }
        refreshPlate(project)
        if on, !isRunning(project) { TaskCenter.shared.dismiss(Self.plate(project)) }
    }

    /// Ушли с экрана, а поиск идёт — на плашке «Цены в магазинах · ищем»; вернулись — она не нужна.
    private func refreshPlate(_ project: String) {
        plates[project]?.cancel()
        plates[project] = nil
        guard case .running(let items, let since) = states[project], watching[project, default: 0] == 0 else {
            if isRunning(project) { TaskCenter.shared.dismiss(Self.plate(project)) }
            return
        }
        let id = Self.plate(project), stage = "Ищем цены".tr, expected = Self.expected(items)
        // Куда ведёт «Открыть», видно по номеру: «shops-<объект>» (ResultAddress).
        TaskCenter.shared.start(id, kind: "smeta", title: "Цены в магазинах".tr, symbol: "bag", stage: stage, place: titles[project], startedAt: since,
                                open: nil)
        plates[project] = Task {
            while !Task.isCancelled {
                // Сервер отвечает одним разом: ход — по времени, которое такой поиск обычно занимает.
                TaskCenter.shared.update(id, stage: stage, progress: min(0.95, Date().timeIntervalSince(since) / expected))
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func finishPlate(_ project: String, stage: String, failed: Bool) {
        plates[project]?.cancel()
        plates[project] = nil
        guard watching[project, default: 0] == 0 else { return }
        TaskCenter.shared.finish(Self.plate(project), stage: stage, failed: failed, action: "Открыть")
    }

    /// Сколько секунд обычно занимает поиск: пачки идут по восемь сразу, потом — ещё раз то, чего не нашли.
    static func expected(_ items: Int) -> TimeInterval { 60 + 40 * Double((items + 31) / 32) }
}
