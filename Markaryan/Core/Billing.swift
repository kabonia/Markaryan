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
    @Published var message: String?
    /// Чем кончилась последняя покупка или восстановление — для крупной карточки итога; `message` — то же одной строкой.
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
                    if case .verified(let transaction) = result {
                        // Покупка закрывается, только когда сервер её засчитал: иначе App Store пришлёт её снова.
                        if await self?.deliver(result) == true { await transaction.finish() }
                    }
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
    /// Оплачено, но сервер ещё не учёл: номер покупки и чем она станет на экране, когда дойдёт.
    private var awaited: (id: UInt64, title: String, credits: Int?)?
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
            if delivery == .notDelivered { answered = false; continue }
            // Ждали эту покупку на экране — «Готово» вместо «дойдёт, как только появится связь».
            if let waited = awaited, waited.id == transaction.id {
                awaited = nil
                if outcome == .onItsWay { show(delivery, title: waited.title, credits: waited.credits) }
            }
        }
        return answered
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
        await loadBalance(timeout: StoreOffers.serverTimeout)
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

    private func loadBalance(timeout: TimeInterval) async {
        defer { balanceLoad = nil }
        guard let base = AIServerConfig.marketURL else { serverFailed = true; return }
        var meRequest = AIServerConfig.request(base, "v1/billing/me", timeout: timeout)
        // Сборка TestFlight: подписанная Apple AppTransaction — по ней сервер дарит кредиты тестировщикам.
        if let transaction = AppChannel.testflightTransaction { meRequest.setValue(transaction, forHTTPHeaderField: "X-App-Transaction") }
        if let answer = try? await URLSession.shared.data(for: meRequest), (answer.1 as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(BillingMe.self, from: answer.0) {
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
    }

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
        busy = true; message = nil; outcome = nil
        defer { busy = false }
        let offer = shelf.all.first { $0.id == product.id }
        do {
            var options: Set<Product.PurchaseOption> = []
            if let token = UUID(uuidString: AIServerConfig.installID) { options.insert(.appAccountToken(token)) }
            switch try await product.purchase(options: options) {
            case .success(let result):
                guard case .verified(let transaction) = result else {
                    message = "Покупка не прошла проверку Apple.".tr
                    outcome = .notVerified
                    return
                }
                // Деньги списаны Apple — покупку закрываем только после того, как сервер начислил кредиты. Не дошла
                // (нет связи) — покупка остаётся открытой и досылается сама (`resendUnfinished`); кредиты не теряются.
                let delivery = await sendOne(result.jwsRepresentation), title = offer?.title ?? product.displayName
                if delivery.closes { await transaction.finish() }
                show(delivery, title: title, credits: offer?.credits)
                if delivery == .notDelivered {
                    awaited = (transaction.id, title, offer?.credits)
                    keepResending()
                }
            case .pending:
                message = "Покупка ждёт подтверждения.".tr
                outcome = .waiting
            case .userCancelled: break
            @unknown default: break
            }
        } catch StoreKitError.userCancelled {
            // Закрыли окно оплаты — не ошибка.
        } catch {
            outcome = .failed
            message = PurchaseOutcome.failed.detail(russia: russia)
            // В российском App Store отказ — почти всегда карта: говорим, как платить, а не «попробуйте ещё раз».
            HelperCenter.shared.failed(russia ? ClaudeError.api(PaymentNote.russia) : error, action: "Покупка в App Store")
        }
    }

    /// Итог покупки на экране — сразу после оплаты или позже, когда она дошла до сервера.
    private func show(_ delivery: Delivery, title: String, credits: Int?) {
        switch delivery {
        case .credited:
            message = String(format: "Готово: %@.".tr, title)
            outcome = credits.map(PurchaseOutcome.credits) ?? .ready(title)
            Haptics.success()
        case .sandbox:
            message = "Это тестовая покупка: деньги не списаны. Лимит тестовых покупок на сегодня исчерпан.".tr
            outcome = .testLimit
        case .otherAccount:
            message = "Эта покупка привязана к другому аккаунту СтройПлан 3D. Напишите в поддержку — перенесём.".tr
            outcome = .otherAccount
        case .refused:
            message = PurchaseOutcome.refused.title + ". " + PurchaseOutcome.refused.detail(russia: russia)
            outcome = .refused
        case .notDelivered:
            message = "Оплата прошла, но сервер пока не ответил. Кредиты начислятся автоматически, как только появится связь — ничего повторять не нужно.".tr
            outcome = .onItsWay
        }
    }

    func restore() async {
        guard !busy else { return } // второе нажатие во время восстановления — не второе окно входа в Apple ID
        busy = true; defer { busy = false }
        message = nil; outcome = nil
        // Ошибку синхронизации не глотаем: «нечего восстанавливать» и «App Store не ответил» — разные итоги.
        var sync = StoreSyncOutcome.ok
        do { try await StoreKit.AppStore.sync() }
        catch StoreKitError.userCancelled { sync = .cancelled }
        catch { sync = .failed }
        var all: [String] = []
        for await result in StoreKit.Transaction.currentEntitlements { all.append(result.jwsRepresentation) }
        var unfinished = 0, unfinishedFailed = false
        for await result in StoreKit.Transaction.unfinished {
            guard case .verified(let transaction) = result else { continue }
            unfinished += 1
            if await deliver(result) { await transaction.finish() } else { unfinishedFailed = true }
        }
        let outcomes = await sendAll(all)
        let result = StoreOffers.restoreResult(sync: sync, found: all.count + unfinished,
                                               notDelivered: unfinishedFailed || outcomes.contains(.notDelivered) || outcomes.contains(.refused),
                                               otherAccount: outcomes.contains(.otherAccount))
        outcome = PurchaseOutcome(result)
        switch result {
        case .restored: message = "Покупки восстановлены.".tr; Haptics.success()
        case .nothingToRestore: message = "Подписок и покупок для восстановления нет. Купленные кредиты хранятся на сервере и уже на балансе.".tr
        case .cancelled: message = nil
        case .appStoreFailed: message = "Не удалось связаться с App Store. Проверьте интернет и попробуйте ещё раз.".tr
        case .serverUnavailable: message = "Сервер не ответил — попробуйте восстановить ещё раз, когда появится связь.".tr
        case .otherAccount: message = "Подписка оформлена на другой аккаунт СтройПлан 3D (например, на старом iPhone). Напишите в поддержку — перенесём.".tr
        }
    }

    func setAutopay(_ on: Bool) async {
        guard let base = AIServerConfig.marketURL else { return }
        var req = request(base, "v1/billing/autopay")
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["on": on])
        if let answer = try? await URLSession.shared.data(for: req), let value = try? JSONDecoder().decode(BillingMe.self, from: answer.0) { show(value) }
    }

    /// Что сервер сделал с покупкой.
    enum Delivery: Equatable {
        /// `refused` — сервер ответил, но покупку не принял; `notDelivered` — не ответил: дослать позже.
        case credited, sandbox, otherAccount, refused, notDelivered
        /// Покупку можно закрывать: сервер её учёл или она тестовая.
        var closes: Bool { self == .credited || self == .sandbox }
    }

    /// Отправить одну покупку; true — её можно закрывать.
    private func deliver(_ result: VerificationResult<StoreKit.Transaction>) async -> Bool {
        await sendOne(result.jwsRepresentation).closes
    }

    private func sendOne(_ transaction: String) async -> Delivery {
        await sendAll([transaction]).first ?? .notDelivered
    }

    /// Отправляет подписанные покупки; для каждой — что с ней стало. Сеть или сервер не ответили — `.notDelivered`.
    @discardableResult
    private func sendAll(_ transactions: [String]) async -> [Delivery] {
        guard !transactions.isEmpty else { return [] }
        guard let base = AIServerConfig.marketURL else { return transactions.map { _ in .notDelivered } }
        var req = request(base, "v1/billing/apple")
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["transactions": transactions])
        guard let answer = try? await URLSession.shared.data(for: req),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any] else {
            return transactions.map { _ in .notDelivered }
        }
        if let me = json["me"], let meData = try? JSONSerialization.data(withJSONObject: me),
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
    @Published private(set) var historyLoadingMore = false
    /// Время последней строки для следующей страницы; nil — всё загружено.
    @Published private(set) var historyNext: String?
    static let historyPageSize = 30

    /// Первая страница заново (открытие экрана, «потянуть вниз», «Повторить»). Пока грузится — старые строки остаются.
    func loadHistory() async {
        if history.isEmpty { historyLoad = .loading }
        do {
            let page = try await fetchHistory(before: nil)
            history = CreditHistory.marked(page.operations, launches: AILaunchLog.entries())
            historyMonth = page.month
            historyNext = page.next
            if let balance = page.balance, me?.credits != balance { await refresh() }
            historyLoad = .loaded
        } catch {
            historyLoad = .failed(error.localizedDescription)
        }
    }

    /// Следующая страница (дошли до конца списка).
    func loadMoreHistory() async {
        guard let next = historyNext, !historyLoadingMore, historyLoad == .loaded else { return }
        historyLoadingMore = true
        defer { historyLoadingMore = false }
        guard let page = try? await fetchHistory(before: next) else { return }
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

// MARK: - «Тарифы и баланс»

struct BillingView: View {
    @ObservedObject private var billing = BillingCenter.shared
    @State private var copied = false
    /// Выбранное предложение App Store: карточки выбирают, большая кнопка покупает.
    @State private var selectedProductID: String?

    /// Сколько кредитов не хватило там, откуда пришли: строка сверху и набор, которого хватит.
    var missing: Int? = nil

    /// Под каким ключом сервер хранит остаток пакета (названия и цены функций — AIWork и AIPrices).
    static func packKey(_ kind: String) -> String { BillingMe.packKey(kind) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                balance
                // Номер аккаунта — всегда (для обращений в поддержку), в любой стране.
                if billing.me != nil { accountCard }
                if let me = billing.me, !me.enabled {
                    InfoNote(text: "Сейчас все функции бесплатны. Когда включится оплата, баланс и тарифы будут здесь.")
                }
                if billing.serverFailed { serverNote }
                // Покупки — когда оплата включена на сервере (пока выключена, всё бесплатно и покупать нечего). Сервер не ответил —
                // предложения App Store всё равно показываем (по встроенному списку): купленное засчитается, когда появится связь.
                if billing.me?.enabled != false {
                    perksStrip
                    packsCard
                    // В приложении — только покупки через Apple (правило App Review 3.1.1): ЮKassa сюда не подключается и на оплату
                    // на сайте не ссылаемся. Кредиты, купленные на сайте, приходят на этот аккаунт сами — это разрешено.
                    storeCard
                    if billing.me != nil { pricesCard }
                }
                NavigationLink { CreditsHistoryView() } label: {
                    AppTabRow(icon: "clock.arrow.circlepath", title: "На что ушли кредиты",
                              subtitle: "Что получили, что ещё идёт и где был возврат", palette: .teal)
                }
                .buttonStyle(PremiumCardPressStyle())
                NavigationLink { SupportView(presetTopic: "paid") } label: {
                    AppTabRow(icon: "bubble.left.and.exclamationmark.bubble.right.fill", title: "Списались кредиты, а результата нет?",
                              subtitle: "Напишите в поддержку — проверим и вернём кредиты")
                }
                .buttonStyle(PremiumCardPressStyle())
            }
            .padding(20)
            .readableWidth(720)
        }
        .screenBackground()
        .navigationTitle("Тарифы и баланс").helperScreen("Тарифы и баланс").featureIntro(.billing)
        .navigationBarTitleDisplayMode(.inline)
        .task { await billing.refresh() }
        .refreshable { await billing.refresh() }
    }

    private var balance: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("БАЛАНС").font(.caption.weight(.heavy)).tracking(1.6).foregroundStyle(.white.opacity(0.78))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Сервер ещё не ответил — «—», а не «0»: ноль на балансе пугает, а он просто не загружен.
                Text(billing.me.map { "\($0.credits)" } ?? "—").font(.system(size: 46, weight: .heavy)).tracking(-1.2).foregroundStyle(.white).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: Double(billing.me?.credits ?? 0)))
                    .animation(.snappy, value: billing.me?.credits)
                Text(CreditsText.word(billing.me?.credits ?? 0)).font(.headline).foregroundStyle(.white.opacity(0.85))
            }
            // Не загрузился — так и пишем (ниже — «Повторить»), а не «≈ 0 ₽».
            Text(balanceNote).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            if let plan = billing.me?.plan {
                HStack(spacing: 6) {
                    Image(systemName: "crown.fill").font(.caption.weight(.bold))
                    Text("\(plan.id == "business" ? "Бизнес" : "Про") до \(String(plan.until.prefix(10)))").font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.white.opacity(0.18), in: Capsule())
                .padding(.top, 2)
            } else {
                Text("Вопросы Нике".tr + ": " + NikaPayText.rule(billing.me?.questions)).font(.caption).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22).padding(.trailing, 78).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            CreditCoin(size: 76).rotationEffect(.degrees(-8)).padding(.trailing, 20)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 8)
        }
        .background {
            ZStack {
                Theme.heroGradient
                Circle().fill(Theme.mint.opacity(0.35)).frame(width: 220).blur(radius: 50).offset(x: 120, y: -70)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .shadow(color: Theme.accent.opacity(0.28), radius: 22, y: 14)
    }

    /// Под балансом: на что его хватит и сколько стоит кредит; не загрузился — почему числа нет.
    private var balanceNote: String {
        guard case .ready(let credits) = billing.balance else { return billing.balance.text }
        if let missing, missing > 0 { return CreditsText.missing(missing) }
        return CreditBuys.line(credits, me: billing.me) ?? CreditGift.meaning(rate: billing.rate)
    }

    /// Что даёт оплата: три главные платные функции объёмными плитками — с ценой одной задачи под названием.
    private var perksStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text("За что платят кредитами").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
                    .textCase(.uppercase)
                MaketInfoButton("Что такое кредиты",
                                text: "Кредит — не заём: это монета, которой платят только за работу ИИ. Калькуляторы, скан комнаты, планы и сметы по ценам города — бесплатно. Если ИИ не справился, кредиты возвращаются сами.")
            }
            HStack(alignment: .top, spacing: 10) {
                perk("photo.fill", .violet, "Рендер", kind: "imageEdit")
                perk("doc.text.fill", .blue, "Смета по документам", kind: "smeta")
                perk("house.lodge.fill", .green, "Макет дома снаружи", kind: "houseScan")
            }
        }
    }

    private func perk(_ icon: String, _ palette: IconPalette, _ title: String, kind: String) -> some View {
        VStack(spacing: 6) {
            GradientIconTile(icon, palette: palette, size: 46)
            Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
            HubPriceCaption(kind: kind)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14).padding(.horizontal, 6)
        .softCard(radius: 20)
    }

    /// Номер аккаунта (и автопродление, если оплата шла картой на сайте).
    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Правило App Store 3.1.1/3.1.3(b): внутри приложения не указываем, где и как оплатить мимо App Store —
            // только номер аккаунта (кредиты, купленные в других местах, появляются здесь сами).
            Text("ВАШ АККАУНТ").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
            Text("Номер аккаунта — для обращений в поддержку. Баланс и подписка обновляются здесь автоматически.")
                .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(billing.me?.code ?? "—").font(.system(.title3, design: .monospaced, weight: .bold)).foregroundStyle(Theme.ink)
                Spacer()
                Button { UIPasteboard.general.string = billing.me?.code; copied = true; Haptics.success() } label: {
                    Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : "doc.on.doc").font(.subheadline.weight(.semibold))
                }
            }
            .padding(14).fieldSurface(14)
            // Правило 3.1.1: в приложении автосписание оформленной вне App Store подписки можно только выключить.
            if let pay = billing.me?.autopay {
                if pay.on {
                    Toggle(isOn: Binding(get: { pay.on }, set: { on in if !on { Task { await billing.setAutopay(false) } } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Автопродление подписки").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(pay.title ?? "Сохранённый способ оплаты").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                } else {
                    Text("Автопродление подписки выключено.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(18).panelCard(20)
    }

    /// Заранее выбран самый маленький набор кредитов — или тот, которого хватит, если не хватило `missing`.
    private var selectedOffer: CreditOffer? {
        let shelf = billing.shelf
        return shelf.all.first { $0.id == selectedProductID } ?? shelf.suggested(missing: missing)
    }

    private var ctaTitle: String {
        guard let offer = selectedOffer else { return "Купить" }
        if billing.trialEligible, let product = billing.product(offer), Self.hasFreeTrial(product) { return "Попробовать бесплатно" }
        return offer.buy
    }

    /// Сервер не ответил: баланс и цены могут быть неточными; «Повторить» — заново сервер и App Store.
    private var serverNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.", systemImage: "wifi.exclamationmark")
                .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            retryButton
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var retryButton: some View {
        Button { Task { await billing.retryOffers() } } label: {
            Label("Повторить", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Theme.accent)
        .disabled(billing.offersState == .loading && billing.storeProducts.isEmpty) // уже грузится — не второй запрос
    }

    private var storeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("Пополнить").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                MaketInfoButton("Кредиты или смета по проекту",
                                text: "Кредиты — на любую работу ИИ: дизайн, рендер, план по фото. «Смета по проекту» — отдельно: одна большая смета по чертежам, кредиты на неё не тратятся. Срок не ограничен.")
            }
            if !billing.storeProducts.isEmpty {
                Text("Выберите вариант — внизу кнопка покупки с ценой.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if billing.storeProducts.isEmpty {
                if billing.offersState == .failed {
                    // Тайм-аут, ошибка или App Store вернул пустой список — не вечная загрузка, а понятный итог и «Повторить».
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Не удалось загрузить предложения App Store", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Проверьте подключение к интернету и попробуйте ещё раз.")
                            .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        retryButton
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 10) {
                        SkeletonBlock(height: 74, radius: 18)
                        SkeletonBlock(height: 74, radius: 18)
                        Text("Загружаем предложения App Store…").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            ForEach(billing.shelf.all) { offer in
                if let product = billing.product(offer) { planCard(product, offer: offer, selected: offer.id == selectedOffer?.id) }
            }
            if billing.russia {
                // Российский App Store карты не принимает — говорим до кнопки, а не после отказа.
                Label(PaymentNote.russia, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let offer = selectedOffer {
                PrimaryButton(title: ctaTitle, icon: "creditcard.fill") {
                    Task { await billing.buy(offer) }
                }
                .disabled(billing.busy)
                .overlay { if billing.busy { ProgressView().tint(.white) } }
                .padding(.top, 4)
            }
            Button { Task { await billing.restore() } } label: {
                Text("Восстановить покупки").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(Theme.accent)
            .disabled(billing.busy)
            // Итог покупки или восстановления — сразу под кнопками, а не внизу длинного экрана.
            if let message = billing.message {
                Text(message.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let offer = selectedOffer { Text(offer.terms).font(.footnote).foregroundStyle(Theme.muted) }
            if let note = trialNote {
                Text(note).font(.caption2).foregroundStyle(Theme.muted)
            }
            // На узком экране (iPhone SE, крупный шрифт) ссылки встают столбиком, а не обрезаются.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { legalLinks }
                VStack(alignment: .leading, spacing: 8) { legalLinks }
            }
            .font(.caption2.weight(.semibold))
        }
        .padding(18).panelCard(Theme.Radius.card)
    }

    @ViewBuilder private var legalLinks: some View {
        Link("Условия использования (EULA)", destination: BillingView.termsURL)
        if let privacy = BillingView.privacyURL { Link("Политика конфиденциальности", destination: privacy) }
    }

    /// Карточка предложения: значок, название, состав, пробный период и цена; выбранная — изумрудная рамка.
    private func planCard(_ product: Product, offer: CreditOffer, selected: Bool) -> some View {
        let item = billing.me?.products.first { $0.apple == product.id }
        let credits = offer.credits ?? item?.credits ?? 0
        let about = offer.detail ?? CreditBuys.line(credits, me: billing.me)
        return Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selectedProductID = product.id }
        } label: {
            HStack(spacing: 12) {
                GradientIconTile(product.subscription != nil ? "crown.fill" : (item?.grants != nil ? "shippingbox.fill" : "circle.hexagongrid.fill"),
                                 palette: product.subscription != nil ? .violet : (item?.grants != nil ? .orange : .amber), size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.title).font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    if let about {
                        Text(about).font(.footnote).foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if let trial = trialLine(product) {
                        Text(trial).font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 8) {
                    ZStack {
                        Circle().strokeBorder(Theme.ink.opacity(0.16), lineWidth: 2).opacity(selected ? 0 : 1)
                        Circle().fill(Theme.accentGradient)
                            .overlay(Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white))
                            .scaleEffect(selected ? 1 : 0.3).opacity(selected ? 1 : 0)
                    }
                    .frame(width: 24, height: 24)
                    Text(StorePrice.shown(product)).font(.subheadline.weight(.bold)).monospacedDigit()
                        .foregroundStyle(selected ? Theme.accent : Theme.ink)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(14)
            .background(selected ? Theme.accentTint.opacity(0.55) : Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(PremiumCardPressStyle())
        .disabled(billing.busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Подписка: период, пробный период, ссылки (требования App Store к экрану подписки)

    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static var privacyURL: URL? { (AIServerConfig.marketURL ?? AIServerConfig.baseURL)?.appendingPathComponent("privacy") }

    static func hasFreeTrial(_ product: Product) -> Bool {
        product.subscription?.introductoryOffer.map { $0.paymentMode == .freeTrial } ?? false
    }

    /// «7 дней бесплатно, затем $12.99 / месяц» — пока человек не брал пробный период.
    private func trialLine(_ product: Product) -> String? {
        guard billing.trialEligible, Self.hasFreeTrial(product), let offer = product.subscription?.introductoryOffer else { return nil }
        return String(format: "%@ бесплатно, затем %@".tr, StorePrice.period(offer.period), StorePrice.shown(product))
    }

    /// Что входит в пробный период — честно и под списком подписок.
    private var trialNote: String? {
        guard billing.trialEligible, let trial = billing.me?.trial, billing.storeProducts.contains(where: { Self.hasFreeTrial($0) }) else { return nil }
        return String(format: "Пробный период — %lld кредитов на пробу, полный пакет подписки — после первой оплаты. Отменить можно в любой момент в настройках Apple ID; если отменить до конца пробного периода, списания не будет.".tr, trial.credits)
    }

    /// Остатки купленных пакетов: пока они есть, функции не тратят кредиты.
    @ViewBuilder private var packsCard: some View {
        if let packs = billing.me?.packs, !packs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ваши пакеты").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                ForEach(PackUnit.list(packs)) { unit in
                    HStack(spacing: 10) {
                        GradientIconTile(unit.symbol, palette: .orange, size: 30)
                        Text(unit.title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                        Spacer()
                        PackTag(count: unit.left)
                    }
                }
                Text("Пока в пакете есть единицы, функции не тратят кредиты. Если ИИ не справился — единица возвращается.").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(18).panelCard(20)
        }
    }

    private var pricesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Сколько стоит").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
            ForEach(AIWork.priceList) { work in
                HStack(spacing: 12) {
                    GradientIconTile(work.symbol, palette: IconPalette.cycle(AIWork.priceList.firstIndex(of: work) ?? 0), size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(work.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(priceNote(work)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Text(billing.price(work).text).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
                if work != AIWork.priceList.last { Divider().padding(.leading, 44) }
            }
            Label("Точную цену покажем до запуска. Выйдет дешевле — разницу вернём.", systemImage: "checkmark.seal.fill")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Label("Бесплатно: калькуляторы, рулетка, скан комнаты, расчёт материалов, сметы по ценам города", systemImage: "gift.fill")
                .font(.footnote).foregroundStyle(Theme.success)
            Text("Если ИИ не справился — кредиты возвращаются сами.").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(18).panelCard(20)
    }

    /// Под названием работы: что получит человек; у вопросов Нике — правило целиком.
    private func priceNote(_ work: AIWork) -> String {
        work == .question ? NikaPayText.rule(billing.me?.questions) : work.note.tr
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

/// Значок цены: золотая монета, число кредитов и сумма в деньгах.
struct CreditTag: View {
    @ObservedObject private var billing = BillingCenter.shared
    let credits: Int
    var showMoney = true
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                CreditCoin(size: 15, shine: false)
                Text("\(credits)").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.goldTint, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.goldHairline, lineWidth: 0.8))
            if showMoney { Text(billing.money(credits)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted) }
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
            Image(systemName: "shippingbox.fill").font(.caption)
            Text("× \(count)").font(.subheadline.weight(.bold)).monospacedDigit()
        }
        .foregroundStyle(Theme.orange)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Theme.accentTint, in: Capsule())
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
            HStack(spacing: 6) { Text("Из пакета").font(.caption).foregroundStyle(Theme.muted); PackTag(count: packs) }
        } else if let credits = kind == "priceEstimate25" ? billing.priceEstimateCredits(items: items) : billing.credits(for: kind) {
            HStack(spacing: 6) {
                Text(billing.isEstimate(kind) ? (kind == "priceEstimate25" ? "До" : kind == "smeta" && billing.smetaByContent ? "От" : "Около") : "Стоит").font(.caption).foregroundStyle(Theme.muted)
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
