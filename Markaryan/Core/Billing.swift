import SwiftUI
import StoreKit

// MARK: - Credits and plans: balance from the server, purchases through the App Store (USA and the rest of the world)
// or on the website with СБП / card (Russia, where the App Store does not take payments).
// Чистая логика — рядом, без экрана и с тестами: ответ сервера и прайс — BillingModel.swift, названия и цены функций —
// AIWork.swift и AIPrices.swift, что продаётся и итог покупки — CreditOffers.swift, вопросы Нике — NikaPay.swift.

@MainActor
final class BillingCenter: ObservableObject {
    static let shared = BillingCenter()
    @Published private(set) var me: BillingMe?
    /// Когда пришёл этот баланс: счёт бесплатных вопросов — на сегодня, вчерашний уже не годится.
    private(set) var loadedAt = Date.distantPast
    @Published private(set) var storeProducts: [Product] = []
    /// Страна App Store этого человека («RUS», «USA», «KAZ»); nil — ещё не известна.
    @Published private(set) var country: String?
    /// Российский App Store: карты он не принимает, платят с баланса Apple ID (`PaymentNote.russia`).
    var russia: Bool { country == "RUS" }
    @Published var busy = false
    /// Чем кончилась последняя покупка или восстановление — для крупной карточки итога.
    @Published var outcome: PurchaseOutcome?
    /// Пробный период ещё не брали (Apple даёт его один раз на Apple ID в группе подписок).
    @Published private(set) var trialEligible = false
    /// Блок «Подписки и кредиты»: загрузка, загружено или «не удалось» (с кнопкой «Повторить»), а не вечный спиннер.
    @Published private(set) var offersState: StoreOffersState = .loading
    /// Сервер не ответил при последней загрузке (баланс и цены — из прошлого ответа или пока неизвестны).
    @Published private(set) var serverFailed = false
    /// По каким ID App Store вернул `storeProducts` (сервер прислал другой список — спрашиваем заново).
    private var fetchedProductIDs: [String]?
    private var offersFetchInFlight = false
    private var offersAttempt = 0
    private var updates: Task<Void, Never>?

    /// Остаток из ответа платного запроса (рендер присылает balance): баланс на экране — без отдельного запроса.
    func setBalance(_ credits: Int) {
        guard var current = me, current.credits != credits else { return }
        current.credits = credits
        me = current
        LastBalance.save(credits)
    }

    /// Счёт вопросов из ответа Ники: остаток бесплатных и баланс — сразу, без отдельного запроса.
    func apply(_ question: NikaQuestions) {
        guard var current = me else { return }
        current.question = question
        current.freeUsed = (current.freeUsed ?? [:]).merging(["helper": question.used]) { _, new in new }
        if let balance = question.balance { current.credits = balance }
        loadedAt = Date()
        me = current
    }

    /// At launch: listen for renewals and purchases made elsewhere, send what the App Store has, load the balance.
    func start() async {
        if updates == nil {
            updates = Task { [weak self] in
                for await result in StoreKit.Transaction.updates {
                    guard case .verified(let transaction) = result, let delivery = await self?.sendOne(result.jwsRepresentation) else { continue }
                    // Покупка закрывается, только когда сервер её засчитал: иначе App Store пришлёт её снова.
                    if delivery.closes { await transaction.finish() }
                    self?.arrived(delivery, transaction)
                }
            }
        }
        country = await Storefront.current?.countryCode
        await refresh()
        await resendUnfinished()
        var current: [String] = []
        for await result in StoreKit.Transaction.currentEntitlements { current.append(result.jwsRepresentation) }
        if !current.isEmpty { await send(current) }
    }

    /// Досылаем оплаченное прямо сейчас — кнопка «Проверить» занята.
    @Published private(set) var resending = false
    /// Ждёт разрешения или оплачено, но сервер ещё не учёл: что купили и чем это станет на экране, когда дойдёт.
    private var awaited: (product: String, title: String, credits: Int?)?
    private var resendLoop: Task<Void, Never>?

    /// Покупки, которые не дошли до сервера раньше (не было связи, сервер не ответил), — дослать: при запуске, при каждом
    /// возвращении в приложение, когда вернулась связь и по кнопке «Проверить». Не вышло — повторяем сами, пока человек ждёт.
    /// Идёт покупка — её закрывает `buy`.
    func resendUnfinished() async {
        guard !resending, !busy else { return }
        if await resendOnce() { resendLoop?.cancel(); resendLoop = nil } else { keepResending() }
    }

    /// Дослать один раз; true — сервер ответил про каждую, ждать больше нечего.
    private func resendOnce() async -> Bool {
        resending = true
        defer { resending = false }
        var answered = true
        for await result in StoreKit.Transaction.unfinished {
            guard case .verified(let transaction) = result else { continue }
            let delivery = await sendOne(result.jwsRepresentation)
            if delivery.closes { await transaction.finish() }
            if delivery == .notDelivered { answered = false }
            arrived(delivery, transaction)
        }
        return answered
    }

    /// Эту покупку ждали на экране: вместо «ждёт подтверждения» и «дойдёт, как только появится связь» — «Готово».
    private func arrived(_ delivery: Delivery, _ transaction: StoreKit.Transaction) {
        guard let waited = awaited, waited.product == transaction.productID else { return }
        if outcome == .waiting || outcome == .onItsWay { show(delivery, title: waited.title, credits: waited.credits) }
        if delivery == .notDelivered { keepResending() } else { awaited = nil }
    }

    private func keepResending() {
        guard resendLoop == nil else { return }
        resendLoop = Task { [weak self] in
            var attempts = 0
            while let pause = StoreOffers.resendPause(after: attempts) {
                try? await Task.sleep(for: .seconds(pause))
                guard let self, !Task.isCancelled else { return }
                attempts += 1
                if self.busy || self.resending { continue }
                if await self.resendOnce() { break }
            }
            if !Task.isCancelled { self?.resendLoop = nil }
        }
    }

    func refresh() async {
        // Предложения ещё не загружены — показываем загрузку, а через StoreOffers.timeout — «Не удалось» и «Повторить».
        if storeProducts.isEmpty { startOffersWatchdog() }
        await refreshBalance()
        // Покупки — через App Store во всех странах, в том числе в России: экран предлагает только их.
        // Сервер не ответил или не прислал список — спрашиваем App Store по встроенному списку (StoreOffers.fallbackIDs).
        await loadOffers(ids: StoreOffers.productIDs(fromServer: me?.products.compactMap(\.apple)))
        if let subscription = storeProducts.first(where: { BillingView.hasFreeTrial($0) })?.subscription {
            trialEligible = await subscription.isEligibleForIntroOffer
        }
    }

    private var balanceLoad: Task<Void, Never>?

    /// Только баланс и прайс, без App Store. Уже грузится — ждём тот же ответ; не дольше `seconds`, дальше он придёт сам.
    func refreshBalance(waiting seconds: TimeInterval = StoreOffers.serverTimeout) async {
        if balanceLoad == nil { balanceLoad = Task { await loadBalance(timeout: StoreOffers.serverTimeout) } }
        let deadline = Date().addingTimeInterval(seconds)
        while balanceLoad != nil, Date() < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Который по счёту человек на этом iPhone: ответ, который шёл прежнему, не показываем.
    private var person = 0

    /// Человек вошёл или вышел: остаток и операции на экране — чужие.
    func changedPerson() async {
        person += 1
        balanceLoad = nil
        me = nil
        LastBalance.forget()
        (history, historyMonth, historyNext, historyLoad, historyMoreFailed) = ([], nil, nil, .idle, false)
        await refreshBalance()
    }

    private func loadBalance(timeout: TimeInterval) async {
        let person = person
        defer { if person == self.person { balanceLoad = nil } }
        guard let base = AIServerConfig.marketURL else { serverFailed = true; return }
        var meRequest = AIServerConfig.request(base, "v1/billing/me", timeout: timeout)
        // Сборка TestFlight: подписанная Apple AppTransaction — по ней сервер дарит кредиты тестировщикам.
        if let transaction = AppChannel.testflightTransaction { meRequest.setValue(transaction, forHTTPHeaderField: "X-App-Transaction") }
        let answer = try? await URLSession.shared.data(for: meRequest)
        guard person == self.person else { return }
        if let answer, (answer.1 as? HTTPURLResponse)?.statusCode == 200, let decoded = try? JSONDecoder().decode(BillingMe.self, from: answer.0) {
            show(decoded)
            serverFailed = false
        } else {
            serverFailed = true
        }
    }

    /// Новый ответ сервера о балансе.
    private func show(_ value: BillingMe) {
        loadedAt = Date()
        me = value
        if value.enabled { LastBalance.save(value.credits) } else { LastBalance.forget() }
    }

    /// Остаток для шапки и «Кредитов»: свежий, а пока его нет — последний известный.
    var shownCredits: Int? { me?.credits ?? LastBalance.read() }

    /// «Повторить» в блоке предложений: заново сервер и App Store.
    func retryOffers() async {
        offersState = .loading
        await refresh()
    }

    /// Спросить App Store. Пустой ответ не запоминается: следующее открытие экрана спросит снова.
    private func loadOffers(ids: [String]) async {
        guard StoreOffers.needsFetch(wanted: ids, fetched: fetchedProductIDs, loadedCount: storeProducts.count) else {
            offersState = .loaded
            return
        }
        guard !offersFetchInFlight else { return } // второй вызов refresh() во время загрузки — не второй запрос
        offersFetchInFlight = true
        defer { offersFetchInFlight = false }
        let products = try? await Product.products(for: ids)
        if let products, !products.isEmpty {
            storeProducts = products.sorted { $0.price < $1.price }
            fetchedProductIDs = ids
        }
        // Уже есть предложения (например, по встроенному списку), а новый запрос не удался — оставляем их.
        offersState = storeProducts.isEmpty ? StoreOffers.state(afterFetch: products?.count) : .loaded
    }

    /// Тайм-аут загрузки предложений: ответа нет дольше StoreOffers.timeout — «Не удалось загрузить» и «Повторить».
    private func startOffersWatchdog() {
        offersAttempt += 1
        let attempt = offersAttempt
        if offersState != .loading { offersState = .loading }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(StoreOffers.timeout * 1_000_000_000))
            guard let self, self.offersAttempt == attempt, self.storeProducts.isEmpty else { return }
            self.offersState = StoreOffers.state(afterTimeout: self.offersState)
        }
    }

    /// Купить предложение с полки (`shelf`).
    func buy(_ offer: CreditOffer) async {
        guard let product = storeProducts.first(where: { $0.id == offer.id }) else { return }
        await buy(product)
    }

    func buy(_ product: Product) async {
        guard !busy else { return } // второе касание во время покупки — не вторая покупка
        busy = true; outcome = nil
        defer { busy = false }
        let offer = shelf.all.first { $0.id == product.id }, title = offer?.title ?? product.displayName
        do {
            var options: Set<Product.PurchaseOption> = []
            if let token = UUID(uuidString: AIServerConfig.installID) { options.insert(.appAccountToken(token)) }
            switch try await product.purchase(options: options) {
            case .success(let result):
                guard case .verified(let transaction) = result else {
                    outcome = .notVerified
                    return
                }
                // Деньги списаны Apple — покупку закрываем только после того, как сервер начислил кредиты. Не дошла
                // (нет связи) — покупка остаётся открытой и досылается сама (`resendUnfinished`); кредиты не теряются.
                let delivery = await sendOne(result.jwsRepresentation)
                if delivery.closes { await transaction.finish() }
                show(delivery, title: title, credits: offer?.credits)
                if delivery == .notDelivered {
                    awaited = (product.id, title, offer?.credits)
                    keepResending()
                }
            case .pending:
                outcome = .waiting
                awaited = (product.id, title, offer?.credits)
            case .userCancelled: break
            @unknown default: break
            }
        } catch StoreKitError.userCancelled {
            // Закрыли окно оплаты — не ошибка.
        } catch {
            outcome = .failed
            // Что случилось и как платить, говорит карточка итога (в России — про баланс Apple ID); второе сообщение не нужно.
            HelperCenter.shared.noted(error, action: "Покупка в App Store")
        }
    }

    /// Итог покупки на экране — сразу после оплаты или позже, когда она дошла до сервера.
    private func show(_ delivery: Delivery, title: String, credits: Int?) {
        switch delivery {
        case .credited:
            outcome = credits.map(PurchaseOutcome.credits) ?? .ready(title)
            Haptics.success()
        case .sandbox:
            outcome = .testLimit
        case .otherAccount:
            outcome = .otherAccount
        case .refused:
            outcome = .refused
        case .notDelivered:
            outcome = .onItsWay
        }
    }

    func restore() async {
        guard !busy else { return } // второе нажатие во время восстановления — не второе окно входа в Apple ID
        busy = true; defer { busy = false }
        outcome = nil
        // Ошибку синхронизации не глотаем: «нечего восстанавливать» и «App Store не ответил» — разные итоги.
        var sync = StoreSyncOutcome.ok
        do { try await StoreKit.AppStore.sync() }
        catch StoreKitError.userCancelled { sync = .cancelled }
        catch { sync = .failed }
        var all: [String] = [], outcomes: [Delivery] = []
        for await result in StoreKit.Transaction.currentEntitlements { all.append(result.jwsRepresentation) }
        for await result in StoreKit.Transaction.unfinished {
            guard case .verified(let transaction) = result else { continue }
            let delivery = await sendOne(result.jwsRepresentation)
            if delivery.closes { await transaction.finish() }
            outcomes.append(delivery)
        }
        // «Восстановить» нажали здесь — подписка дальше на этом iPhone.
        outcomes += await sendAll(all, here: true)
        let result = StoreOffers.restoreResult(sync: sync, found: outcomes.count, notDelivered: outcomes.contains(.notDelivered),
                                               otherAccount: outcomes.contains(.otherAccount), refused: outcomes.contains(.refused))
        outcome = PurchaseOutcome(result)
        if result == .restored { Haptics.success() }
    }

    func setAutopay(_ on: Bool) async {
        guard let base = AIServerConfig.marketURL else { return }
        var req = request(base, "v1/billing/autopay")
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["on": on])
        do {
            show(try JSONDecoder().decode(BillingMe.self, from: try await URLSession.shared.data(for: req).0))
        } catch {
            // Молчать нельзя: человек решит, что автопродление уже выключено.
            HelperCenter.shared.failed(error, action: "Автопродление подписки") { Task { await self.setAutopay(on) } }
        }
    }

    /// Что сервер сделал с покупкой.
    enum Delivery: Equatable {
        /// `refused` — сервер ответил, но покупку не принял; `notDelivered` — не ответил: дослать позже.
        case credited, sandbox, otherAccount, refused, notDelivered
        /// Покупку можно закрывать: сервер её учёл или она тестовая.
        var closes: Bool { self == .credited || self == .sandbox }
    }

    private func sendOne(_ transaction: String) async -> Delivery {
        await sendAll([transaction]).first ?? .notDelivered
    }

    /// Отправляет подписанные покупки; для каждой — что с ней стало. Сеть или сервер не ответили — `.notDelivered`. `here` — человек сам
    /// перенёс подписку на этот iPhone.
    @discardableResult
    private func sendAll(_ transactions: [String], here: Bool = false) async -> [Delivery] {
        guard !transactions.isEmpty else { return [] }
        guard let base = AIServerConfig.marketURL else { return transactions.map { _ in .notDelivered } }
        let person = person
        var req = request(base, "v1/billing/apple")
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["transactions": transactions, "here": here])
        guard let answer = try? await URLSession.shared.data(for: req),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any] else {
            return transactions.map { _ in .notDelivered }
        }
        if person == self.person, let me = json["me"], let meData = try? JSONSerialization.data(withJSONObject: me),
           let value = try? JSONDecoder().decode(BillingMe.self, from: meData) { show(value) }
        let results = json["results"] as? [[String: Any]] ?? []
        return transactions.indices.map { index in
            guard index < results.count else { return .notDelivered }
            let status = results[index]["status"] as? String ?? ""
            switch status {
            case "sandbox": return .sandbox
            case "error":
                let text = results[index]["error"] as? String ?? ""
                return text.contains("другого аккаунта") ? .otherAccount : .refused
            default: return .credited // ok, duplicate, expired, revoked и т. п. — сервер покупку учёл
            }
        }
    }

    private func send(_ transactions: [String]) async {
        await sendAll(transactions)
    }

    private func request(_ base: URL, _ path: String) -> URLRequest {
        AIServerConfig.request(base, path, timeout: 30)
    }

    // MARK: «История кредитов»

    enum HistoryLoad: Equatable { case idle, loading, loaded, failed(String) }
    /// Операции новыми первыми (все загруженные страницы).
    @Published private(set) var history: [CreditOperation] = []
    @Published private(set) var historyMonth: CreditHistoryPage.Month?
    @Published private(set) var historyLoad: HistoryLoad = .idle
    private var historyLoadingMore = false
    /// Следующая страница не пришла: на её месте «Повторить».
    @Published private(set) var historyMoreFailed = false
    /// Время последней строки для следующей страницы; nil — всё загружено.
    @Published private(set) var historyNext: String?
    static let historyPageSize = 30

    /// Первая страница заново (открытие экрана, «потянуть вниз», «Повторить»). Пока грузится — старые строки остаются.
    func loadHistory() async {
        let person = person
        historyLoad = .loading
        do {
            let page = try await fetchHistory(before: nil)
            guard person == self.person else { return }
            history = CreditHistory.marked(page.operations, launches: AILaunchLog.entries())
            historyMonth = page.month
            historyNext = page.next
            historyMoreFailed = false
            if let balance = page.balance, me?.credits != balance { await refresh() }
            historyLoad = .loaded
        } catch {
            guard person == self.person else { return }
            // Экран закрыли на полпути — это не сбой, прежние строки остаются.
            historyLoad = Task.isCancelled && !history.isEmpty ? .loaded : .failed(error.localizedDescription)
        }
    }

    /// Следующая страница (дошли до конца списка).
    func loadMoreHistory() async {
        guard let next = historyNext, !historyLoadingMore else { return }
        let person = person
        historyLoadingMore = true
        historyMoreFailed = false
        defer { historyLoadingMore = false }
        let page = try? await fetchHistory(before: next)
        guard person == self.person, historyNext == next else { return }
        guard let page else { historyMoreFailed = !Task.isCancelled; return }
        history = CreditHistory.merge(history, CreditHistory.marked(page.operations, launches: AILaunchLog.entries()))
        historyNext = page.next
    }

    /// Для снимков экрана: готовые строки без сервера.
    func showDemoHistory(_ operations: [CreditOperation], month: CreditHistoryPage.Month?) {
        history = operations
        historyMonth = month
        historyNext = nil
        historyLoad = .loaded
    }

    private func fetchHistory(before: String?) async throws -> CreditHistoryPage {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером приложения.".tr) }
        var req = request(base, "v1/billing/history")
        if let url = req.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = [URLQueryItem(name: "limit", value: String(Self.historyPageSize))] + (before.map { [URLQueryItem(name: "before", value: $0)] } ?? [])
            req.url = parts.url
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw ClaudeError.api(AIErrorText.server(data, status: code)) }
        return try JSONDecoder().decode(CreditHistoryPage.self, from: data)
    }
}

// «Баланс» в шапке вкладок — BalanceChip (Views/AppChrome.swift).

// MARK: - Понятные цены: значок кредита, сумма в деньгах, значок пакета

extension StorePrice {
    init(_ product: Product) {
        self.init(id: product.id, name: product.displayName, note: product.description, price: product.price, shown: Self.shown(product),
                  style: product.priceFormatStyle, subscription: product.subscription != nil)
    }

    /// Цена, как на кнопке: у подписки — сразу с периодом («$12.99 / месяц»), у покупок — просто цена.
    static func shown(_ product: Product) -> String {
        guard let subscription = product.subscription else { return product.displayPrice }
        return "\(product.displayPrice) / \(period(subscription.subscriptionPeriod))"
    }

    /// «7 дней», «месяц», «год» — длина периода подписки или пробного периода.
    static func period(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day: return period.value == 7 ? "7 дней".tr : String(format: "%lld дн.".tr, period.value)
        case .week: return period.value == 1 ? "7 дней".tr : String(format: "%lld дн.".tr, period.value * 7)
        case .month: return period.value == 1 ? "месяц".tr : String(format: "%lld мес.".tr, period.value)
        case .year: return period.value == 1 ? "год".tr : String(format: "%lld г.".tr, period.value)
        default: return ""
        }
    }
}

extension BillingCenter {
    // MARK: Что продаётся и цена работы — для всех экранов

    /// Полки «Кредитов»: наборы от меньшего к большему, пакет сметы отдельно, подписка — если её продают.
    var shelf: CreditShelf { CreditShelf(items: me?.products ?? [], store: storeProducts.map(StorePrice.init)) }
    func product(_ offer: CreditOffer) -> Product? { storeProducts.first { $0.id == offer.id } }

    /// Остаток словами: грузится, не загрузился, всё бесплатно или число.
    var balance: CreditBalance { CreditBalance(me: me, failed: serverFailed) }

    /// Цена работы до запуска — одна на плитке, кнопке, в блоке цены и в списке «Кредитов». `items` — позиций на поиск цен,
    /// `frames` — картинок в задаче. Сборка без сервера оплаты — бесплатно.
    func price(_ work: AIWork, items: Int? = nil, frames: Int? = nil) -> AIPrice {
        guard let me else { return AIServerConfig.marketURL == nil ? .free : serverFailed ? .failed : .loading }
        return me.price(work, items: items, frames: frames)
    }

    /// Цена одной картинки из запуска в `count` — потолок каждого запроса.
    func price(_ work: AIWork, each count: Int) -> AIPrice { me?.price(work, each: count) ?? price(work) }

    /// Блок «перед запуском ИИ»: цена, хватает ли, сколько останется и что на главной кнопке. `online` — есть ли сеть.
    func gate(_ work: AIWork, items: Int? = nil, frames: Int? = nil, online: Bool = true) -> AIGate {
        AIGate(price: price(work, items: items, frames: frames), balance: me?.enabled == true ? me?.credits : nil, online: online)
    }

    // MARK: Кредиты в деньгах

    /// Цена кредита в валюте App Store этого человека; магазин не ответил — по прайсу сервера, где валюта та же. nil — неизвестна.
    var rate: CreditRate? { shelf.rate ?? CreditRate.fallback(country: country, items: me?.products ?? []) }
    /// «≈ 48 ₽» за столько кредитов; nil — цена магазина неизвестна, денег не пишем.
    func moneyText(_ credits: Int) -> String? { rate?.about(credits) }

    /// Сколько стоит 1 кредит в самом маленьком наборе (100 кредитов) — для подписи «≈ 48 ₽».
    private var creditPrice: (rub: Double, usd: Double) {
        guard let p = me?.products.first(where: { $0.id == "credits_100" }), p.credits > 0 else { return (11.9, 0.15) }
        return (p.rub / Double(p.credits), p.usd / Double(p.credits))
    }
    /// «≈ 107 ₽» / «≈ $1.35» за столько кредитов — для подписей, где строка нужна всегда: по цене магазина, а пока её нет —
    /// по прайсу сервера.
    func money(_ credits: Int, exact: Bool = false) -> String {
        if let rate { return exact ? rate.text(credits) : rate.about(credits) }
        if russia || AppLanguage.isRussian {
            let rub = Double(credits) * creditPrice.rub
            let text = exact ? String(format: "%.1f", rub).replacingOccurrences(of: ".", with: ",") : CalculationEngine.format(rub.rounded())
            return (exact ? "" : "≈ ") + text + " ₽"
        }
        return (exact ? "" : "≈ ") + String(format: "$%.2f", Double(credits) * creditPrice.usd)
    }
    /// Цены по прайсу — чистые расчёты в BillingModel.swift; здесь — по загруженному балансу (nil — ещё не пришёл).
    func credits(for kind: String) -> Int? { me?.credits(for: kind) }
    nonisolated static let priceItemsLimit = BillingMe.priceItemsLimit
    func priceEstimateCredits(items: Int) -> Int? { me?.priceEstimateCredits(items: items) }
    var sizeBased: Bool { me?.sizeBased == true }
    var smetaByContent: Bool { me?.smetaByContent == true }
    func frameCreditsExact(resolution: String = "2K", engine: String? = nil) -> Double? { me?.frameCreditsExact(resolution: resolution, engine: engine) }
    func frameCredits(resolution: String = "2K", engine: String? = nil) -> Int? { me?.frameCredits(resolution: resolution, engine: engine) }
    func isEstimate(_ kind: String) -> Bool { me?.isEstimate(kind) == true }
}

/// Цена словами: жёлтая метка «4 кредита» и сумма в деньгах рядом.
struct CreditTag: View {
    @ObservedObject private var billing = BillingCenter.shared
    let credits: Int
    var showMoney = true
    var body: some View {
        HStack(spacing: 7) {
            MaketPriceTag(credits: credits)
            if showMoney { Text(billing.money(credits)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CreditsText.count(credits) + ", " + billing.money(credits))
    }
}

/// Сколько осталось в пакете: значок коробки и «× 3».
struct PackTag: View {
    let count: Int
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "shippingbox.fill").font(.footnote)
            Text("× \(count)").font(.subheadline.weight(.bold)).monospacedDigit()
        }
        .foregroundStyle(Theme.accentDeep)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Theme.accentTint, in: MaketPlate())
        .accessibilityLabel("В пакете осталось \(count)")
    }
}

/// Под платной кнопкой: «Стоит ◎ 4 ≈ 48 ₽» (или «из пакета»); при выключенной оплате ничего не показывает.
struct PaidNote: View {
    @ObservedObject private var billing = BillingCenter.shared
    let kind: String
    /// Для поиска цен: сколько позиций уйдёт на сервер.
    var items = BillingCenter.priceItemsLimit
    var body: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 7) { Text("Из пакета").font(.subheadline).foregroundStyle(Theme.muted); PackTag(count: packs) }
        } else if let credits = kind == "priceEstimate25" ? billing.priceEstimateCredits(items: items) : billing.credits(for: kind) {
            HStack(spacing: 6) {
                Text(billing.isEstimate(kind) ? (kind == "priceEstimate25" ? "До" : kind == "smeta" && billing.smetaByContent ? "От" : "Около") : "Стоит").font(.subheadline).foregroundStyle(Theme.muted)
                CreditTag(credits: credits)
            }
        }
    }
}

// MARK: - Цены на экранах «Макета»

/// Цены ИИ‑функций на экранах «Макета» — те же, что везде: названия и цены — AIWork.swift и AIPrices.swift. Новому экрану —
/// сразу `BillingCenter.price` и `gate`: там есть «загружается», «из пакета» и «не хватает».
@MainActor enum MaketPrice {
    enum Kind: String {
        case planPhoto, photoDesign, photoDesignStyle, renderHD, cineFrames4, ownMaterial, scan

        /// За какую работу сервер берёт кредиты; скан бесплатный.
        var work: AIWork? {
            switch self {
            case .planPhoto: return .planPhoto
            case .photoDesign, .photoDesignStyle: return .photoDesign
            case .renderHD: return .render
            case .cineFrames4: return .walkVideo
            case .ownMaterial: return .ownMaterial
            case .scan: return nil
            }
        }

        /// Обычная цена — пока прайс не пришёл: эти экраны «загружается» не показывают.
        var usual: Int {
            switch self {
            case .planPhoto: return 7
            case .photoDesign, .photoDesignStyle, .renderHD, .cineFrames4: return 4
            case .ownMaterial: return 1
            case .scan: return 0
            }
        }
    }

    /// Под кнопкой картинки: цена, сколько ждать и что будет, если не получится. Бесплатное кредитов не тратит — их и не обещаем.
    static func promise(_ credits: Int?, pack: Bool) -> String {
        let words = pack ? "из пакета".tr : label(credits), price = words.prefix(1).uppercased() + words.dropFirst()
        guard pack || credits != nil else { return String(format: "%@, около минуты.".tr, price) }
        guard pack else { return String(format: "%@, около минуты. Не получится — кредиты вернутся.".tr, price) }
        return String(format: "%@, около минуты.".tr, price) + " " + "Не получится — вернём в пакет.".tr
    }

    /// Кредиты за одну единицу; nil — бесплатно (скан, оплата выключена).
    static func credits(_ kind: Kind) -> Int? {
        guard let work = kind.work else { return nil }
        guard let me = BillingCenter.shared.me else { return AIServerConfig.marketURL == nil ? nil : kind.usual }
        guard me.enabled else { return nil }
        return work == .walkVideo ? me.framesCredits(1)?.top : me.listCredits(work)
    }

    /// Видеоролик прогулки: платят за рендеры, один — на четыре кадра ролика (не меньше одного).
    static func cine(frames: Int) -> Int? {
        let shots = max(1, (frames + 3) / 4)
        guard let one = credits(.cineFrames4) else { return nil }
        return BillingCenter.shared.me?.framesCredits(shots)?.top ?? one * shots
    }

    /// Остаток кредитов (nil — оплата выключена или ещё не пришла).
    static var balance: Int? {
        guard let me = BillingCenter.shared.me, me.enabled else { return nil }
        return me.credits
    }

    /// «7 кредитов» или «бесплатно» (переведено).
    static func label(_ credits: Int?) -> String {
        guard let credits, credits > 0 else { return "бесплатно".tr }
        return CreditsText.count(credits)
    }
}
