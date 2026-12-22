import SwiftUI
import StoreKit

// MARK: - Credits and plans: balance from the server, purchases through the App Store (USA and the rest of the world)
// or on the website with СБП / card (Russia, where the App Store does not take payments).

struct BillingMe: Decodable {
    struct Plan: Decodable { var id: String; var until: String }
    struct Autopay: Decodable { var on: Bool; var title: String? }
    struct Item: Decodable, Identifiable {
        var id: String; var title: String; var titleEn: String?; var plan: String?; var credits: Int; var rub: Double; var usd: Double
        var apple: String?; var days: Int?
        /// Пакет функций: сколько единиц каждой функции даёт (nil — обычные кредиты или подписка).
        var grants: [String: Int]?
        var includes: String?
        /// Состав пакета для карточки: по‑русски — как прислал сервер; на других языках — перевод из каталога,
        /// а если сервер сменил текст и перевода ещё нет — nil (тогда карточка берёт описание из App Store).
        var includesShown: String? {
            guard let includes, !includes.isEmpty else { return nil }
            if AppLanguage.isRussian { return includes }
            let translated = includes.tr
            return translated != includes ? translated : nil
        }
    }
    var enabled: Bool
    var code: String
    var credits: Int
    var plan: Plan?
    var autopay: Autopay?
    var prices: [String: Int]
    var helperFreePerDay: Int?
    /// Бесплатно в день (помощник и другие недорогие функции).
    var freePerDay: [String: Int]?
    /// Сколько бесплатных уже ушло сегодня, по видам (nil — сервер старше: не присылает).
    var freeUsed: [String: Int]?
    var products: [Item]
    var payUrl: String?
    /// Остатки купленных пакетов: вид функции → единиц.
    var packs: [String: Int]?
    /// Пробный период подписки: сколько кредитов на пробу (полный пакет — после первой оплаты).
    struct Trial: Decodable { var days: Int; var credits: Int }
    var trial: Trial?
    /// Цена по размеру задачи (сервер с 04.12): кадр — по движку и разрешению (4K у панорамы 360° дороже), концепция — по
    /// модели, цены рынка — по позициям без готовой цены, фото‑3D — по числу фото. Итог сервер сверяет по факту с одной и той же
    /// наценкой: вышло дешевле оценки — разница возвращается сама.
    struct Pricing: Decodable {
        struct GPU: Decodable { var rubPerMin: Double; var photo3dBaseMin: Double; var photo3dMinPerImage: Double; var walkRubPerFrame: Double; var walkRubPerTask: Double }
        var version: Int
        var defaultEngine: String?
        var frames: [String: [String: Int]]
        /// Точная (дробная) цена кадра: многокадровая задача считается целиком, без округления каждого кадра.
        var framesExact: [String: [String: Double]]?
        var defaultModel: String?
        var json: [String: Int]?
        var vision: Int?
        var chat: Int?
        var priceEstimate25: Int?
        /// Цена поиска цен по числу позиций: место в списке — сколько позиций (0…40).
        var priceEstimateBy: [Int]?
        var gpu: GPU?
        var netRubPerCredit: Double?
        /// Перерисовки после проверки геометрии — за счёт сервера (с 09.12): цена задачи — только её кадры.
        var redrawsFree: Bool?
        /// Смета по документам — по числу позиций, а не по листам (сервер с 09.12): «от» — короткий перечень работ;
        /// перед запуском сервер считает позиции и показывает цену (`smetaQuote`).
        var smetaFrom: Int?
        var smetaQuote: Bool?
    }
    var pricing: Pricing?
}

@MainActor
final class BillingCenter: ObservableObject {
    static let shared = BillingCenter()
    @Published private(set) var me: BillingMe?
    @Published private(set) var storeProducts: [Product] = []
    @Published private(set) var russia = false
    @Published var busy = false
    @Published var message: String?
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
        russia = await Storefront.current?.countryCode == "RUS"
        await refresh()
        await resendUnfinished()
        var current: [String] = []
        for await result in StoreKit.Transaction.currentEntitlements { current.append(result.jwsRepresentation) }
        if !current.isEmpty { await send(current) }
    }

    private var resending = false
    /// Покупки, которые не дошли до сервера раньше (не было связи, сервер не ответил), — дослать: при запуске и при
    /// каждом возвращении в приложение. Идёт покупка — её закрывает `buy`.
    func resendUnfinished() async {
        guard !resending, !busy else { return }
        resending = true
        defer { resending = false }
        for await result in StoreKit.Transaction.unfinished {
            if case .verified(let transaction) = result, await deliver(result) { await transaction.finish() }
        }
    }

    func refresh() async {
        // Предложения ещё не загружены — показываем загрузку, а через StoreOffers.timeout — «Не удалось» и «Повторить».
        if storeProducts.isEmpty { startOffersWatchdog() }
        if let base = AIServerConfig.marketURL {
            var meRequest = AIServerConfig.request(base, "v1/billing/me", timeout: StoreOffers.serverTimeout)
            // Сборка TestFlight: подписанная Apple AppTransaction — по ней сервер дарит кредиты тестировщикам.
            if let transaction = AppChannel.testflightTransaction { meRequest.setValue(transaction, forHTTPHeaderField: "X-App-Transaction") }
            if let answer = try? await URLSession.shared.data(for: meRequest), (answer.1 as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(BillingMe.self, from: answer.0) {
                me = decoded
                serverFailed = false
            } else {
                serverFailed = true
            }
        } else {
            serverFailed = true
        }
        // Покупки — через App Store во всех странах, в том числе в России: экран предлагает только их.
        // Сервер не ответил или не прислал список — спрашиваем App Store по встроенному списку (StoreOffers.fallbackIDs).
        await loadOffers(ids: StoreOffers.productIDs(fromServer: me?.products.compactMap(\.apple)))
        if let subscription = storeProducts.first(where: { BillingView.hasFreeTrial($0) })?.subscription {
            trialEligible = await subscription.isEligibleForIntroOffer
        }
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

    func buy(_ product: Product) async {
        busy = true; message = nil
        defer { busy = false }
        do {
            var options: Set<Product.PurchaseOption> = []
            if let token = UUID(uuidString: AIServerConfig.installID) { options.insert(.appAccountToken(token)) }
            switch try await product.purchase(options: options) {
            case .success(let result):
                guard case .verified(let transaction) = result else { message = "Покупка не прошла проверку Apple.".tr; return }
                // Деньги списаны Apple — покупку закрываем только после того, как сервер начислил кредиты. Не дошла
                // (нет связи) — покупка остаётся открытой и досылается сама при следующем запуске; кредиты не теряются.
                let outcome = await sendOne(result.jwsRepresentation)
                switch outcome {
                case .credited:
                    await transaction.finish()
                    message = String(format: "Готово: %@.".tr, product.displayName)
                    Haptics.success()
                case .sandbox:
                    await transaction.finish()
                    message = "Это тестовая покупка: деньги не списаны. Лимит тестовых покупок на сегодня исчерпан.".tr
                case .otherAccount:
                    message = "Эта покупка привязана к другому аккаунту СтройПлан 3D. Напишите в поддержку — перенесём.".tr
                case .notDelivered:
                    message = "Оплата прошла, но сервер пока не ответил. Кредиты начислятся автоматически, как только появится связь — ничего повторять не нужно.".tr
                }
            case .pending: message = "Покупка ждёт подтверждения.".tr
            case .userCancelled: break
            @unknown default: break
            }
        } catch {
            message = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Покупка в App Store")
        }
    }

    func restore() async {
        guard !busy else { return } // второе нажатие во время восстановления — не второе окно входа в Apple ID
        busy = true; defer { busy = false }
        message = nil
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
                                               notDelivered: unfinishedFailed || outcomes.contains(.notDelivered),
                                               otherAccount: outcomes.contains(.otherAccount))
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
        if let answer = try? await URLSession.shared.data(for: req) { me = (try? JSONDecoder().decode(BillingMe.self, from: answer.0)) ?? me }
    }

    /// Что сервер сделал с покупкой.
    enum Delivery: Equatable { case credited, sandbox, otherAccount, notDelivered }

    /// Отправить одну покупку; true — её можно закрывать (сервер её учёл или она тестовая).
    private func deliver(_ result: VerificationResult<StoreKit.Transaction>) async -> Bool {
        let outcome = await sendOne(result.jwsRepresentation)
        return outcome == .credited || outcome == .sandbox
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
        if let me = json["me"], let meData = try? JSONSerialization.data(withJSONObject: me) {
            self.me = (try? JSONDecoder().decode(BillingMe.self, from: meData)) ?? self.me
        }
        let results = json["results"] as? [[String: Any]] ?? []
        return transactions.indices.map { index in
            guard index < results.count else { return .notDelivered }
            let status = results[index]["status"] as? String ?? ""
            switch status {
            case "sandbox": return .sandbox
            case "error":
                let text = results[index]["error"] as? String ?? ""
                return text.contains("другого аккаунта") ? .otherAccount : .notDelivered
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
            history = page.operations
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
        history = CreditHistory.merge(history, page.operations)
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

    /// Платные функции: ключ прайса, название, пояснение, значок.
    /// Под каким ключом сервер хранит остаток пакета: цены материалов продаются позициями.
    static func packKey(_ kind: String) -> String { kind == "priceEstimate25" ? "priceEstimateItem" : kind }
    static let functions: [(key: String, title: String, note: String, icon: String)] = [
        ("houseScan", "Макет дома снаружи", "стены, окна, двери и крыша по фото", "house.lodge.fill"),
        ("json", "Дизайн‑проект комнаты", "стиль, мебель, отделка по скану", "paintpalette.fill"),
        ("json", "План квартиры по картинке", "комнаты, стены, двери и окна по фото плана", "doc.viewfinder"),
        ("imageEdit", "Визуализация", "1 фотореалистичный кадр", "photo.fill"),
        ("vision", "Счёт по фото", "сколько штук на фото, разбор фото", "camera.viewfinder"),
        ("smeta", "Смета по документам", "до 2 листов чертежей", "doc.text.fill"),
        ("smetaPage", "…каждый следующий лист", "сверх двух листов", "doc.on.doc.fill"),
        ("priceEstimate25", "Цены по рынку", "лист до 25 позиций, со ссылками", "rublesign.circle.fill"),
        ("chat", "Вопрос сильной модели", "сложный вопрос ИИ", "sparkles"),
        ("material", "Свой материал", "распознать плитку, обои по фото", "square.grid.3x3.fill"),
        ("helper", "Помощник", "сверх бесплатных в день", "bubble.left.fill"),
    ]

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
            Text("1 кредит ≈ \(billing.money(1, exact: true)) · на балансе \(billing.money(billing.me?.credits ?? 0))")
                .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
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
                Text("Без подписки · \(billing.me?.helperFreePerDay ?? 20) вопросов помощнику в день бесплатно").font(.caption).foregroundStyle(.white.opacity(0.8))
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

    /// Что даёт оплата: три главные платные функции объёмными плитками — с ценой одной задачи под названием.
    private var perksStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text("За что платят кредитами").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
                    .textCase(.uppercase)
                MaketInfoButton("Что такое кредиты",
                                text: "Кредиты — внутренняя валюта приложения. Ими платят только за работу ИИ: визуализации, сметы по документам, макет дома по фото. Калькуляторы, скан комнаты, планы и сметы по ценам города — бесплатно. Если ИИ не справился, кредиты возвращаются сами.")
            }
            HStack(alignment: .top, spacing: 10) {
                perk("photo.fill", .violet, "Визуализация", kind: "imageEdit")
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

    /// USA and the rest: App Store purchases (Apple Pay or the card of the Apple ID).
    private var selectedProduct: Product? {
        billing.storeProducts.first { $0.id == selectedProductID }
            ?? billing.storeProducts.first { Self.hasFreeTrial($0) }
            ?? billing.storeProducts.first
    }

    private var ctaTitle: String {
        guard let product = selectedProduct else { return "Купить" }
        if billing.trialEligible, Self.hasFreeTrial(product) { return "Попробовать бесплатно" }
        return String(format: "Купить за %@".tr, priceText(product))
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
                Text("ПОДПИСКИ И КРЕДИТЫ").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
                MaketInfoButton("Подписка, кредиты или пакет",
                                text: "Подписка — каждый месяц на баланс приходят кредиты, отменить можно в настройках Apple ID. Кредиты — разовая покупка на любые платные функции. Пакет — готовые задачи одной функции (например, визуализации): тратится раньше кредитов.")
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
            ForEach(billing.storeProducts, id: \.id) { product in
                planCard(product, selected: product.id == selectedProduct?.id)
            }
            if let product = selectedProduct {
                PrimaryButton(title: ctaTitle, icon: product.subscription != nil ? "crown.fill" : "sparkles") {
                    Task { await billing.buy(product) }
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
            Text("Подписка продлевается автоматически, пока её не отменят в настройках Apple ID не позднее чем за 24 часа до конца периода.")
                .font(.caption2).foregroundStyle(Theme.muted)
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
    private func planCard(_ product: Product, selected: Bool) -> some View {
        let item = billing.me?.products.first { $0.apple == product.id }
        return Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selectedProductID = product.id }
        } label: {
            HStack(spacing: 12) {
                GradientIconTile(product.subscription != nil ? "crown.fill" : (item?.grants != nil ? "shippingbox.fill" : "circle.hexagongrid.fill"),
                                 palette: product.subscription != nil ? .violet : (item?.grants != nil ? .orange : .amber), size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    ProductBadge(item: item)
                    Text(product.displayName).font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    Text(item?.includesShown ?? product.description).font(.caption).foregroundStyle(Theme.muted).lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Text(purposeLine(product, item: item)).font(.caption.weight(.medium)).foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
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
                    Text(priceText(product)).font(.subheadline.weight(.bold)).monospacedDigit()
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

    /// «Что это даёт» под составом предложения: чем подписка отличается от кредитов и пакета и на сколько визуализаций
    /// примерно хватит кредитов (по цене одного кадра с сервера).
    private func purposeLine(_ product: Product, item: BillingMe.Item?) -> String {
        if item?.grants != nil {
            return "Готовые задачи одной функции — тратятся раньше кредитов; если ИИ не справился, задача вернётся.".tr
        }
        let base: String = product.subscription != nil
            ? "Кредиты приходят каждый месяц — на любые платные функции.".tr
            : "Разовая покупка — кредиты на любые платные функции.".tr
        if let credits = item?.credits, credits > 0, let frame = billing.credits(for: "imageEdit"), frame > 0 {
            return base + " " + String(format: "Это ≈ %lld визуализаций.".tr, credits / frame)
        }
        return base
    }

    // MARK: Подписка: период, пробный период, ссылки (требования App Store к экрану подписки)

    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static var privacyURL: URL? { (AIServerConfig.marketURL ?? AIServerConfig.baseURL)?.appendingPathComponent("privacy") }

    static func hasFreeTrial(_ product: Product) -> Bool {
        product.subscription?.introductoryOffer.map { $0.paymentMode == .freeTrial } ?? false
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

    /// Цена подписки — с периодом: «$12.99 / месяц»; у покупок — просто цена.
    private func priceText(_ product: Product) -> String {
        guard let subscription = product.subscription else { return product.displayPrice }
        return "\(product.displayPrice) / \(Self.period(subscription.subscriptionPeriod))"
    }

    /// «7 дней бесплатно, затем $12.99 / месяц» — пока человек не брал пробный период.
    private func trialLine(_ product: Product) -> String? {
        guard billing.trialEligible, Self.hasFreeTrial(product), let offer = product.subscription?.introductoryOffer else { return nil }
        return String(format: "%@ бесплатно, затем %@".tr, Self.period(offer.period), priceText(product))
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
                Text("ВАШИ ПАКЕТЫ").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
                ForEach(BillingView.functions.filter { (packs[BillingView.packKey($0.key)] ?? 0) > 0 && $0.title != "План квартиры по картинке" }, id: \.title) { item in
                    HStack(spacing: 10) {
                        GradientIconTile(item.icon, palette: .orange, size: 30)
                        Text(item.title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                        Spacer()
                        PackTag(count: packs[BillingView.packKey(item.key)] ?? 0)
                    }
                }
                Text("Пока в пакете есть единицы, функции не тратят кредиты. Если ИИ не справился — единица возвращается.").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(18).panelCard(20)
        }
    }

    private var pricesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("СКОЛЬКО СТОИТ").font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(Theme.muted)
            ForEach(BillingView.functions, id: \.title) { item in
                if let credits = billing.credits(for: item.key) {
                    HStack(spacing: 12) {
                        GradientIconTile(item.icon, palette: IconPalette.cycle(BillingView.functions.firstIndex { $0.title == item.title } ?? 0), size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text((item.key == "smeta" && billing.smetaByContent ? "по числу позиций, цена — до запуска" : item.note).tr).font(.caption2).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 6)
                        CreditTag(credits: credits)
                    }
                    if item.title != BillingView.functions.last?.title { Divider().padding(.leading, 44) }
                }
            }
            if billing.sizeBased {
                Label("Цена — по размеру задачи: модель, разрешение кадра (4K у панорамы 360° дороже), число фото и позиций. Итог считается по факту с одной и той же наценкой — вышло дешевле, разница вернётся сама.", systemImage: "scalemass.fill")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Label("Бесплатно: калькуляторы, AR‑рулетка, скан комнаты, расчёт материалов, сметы по ценам города, проекты", systemImage: "gift.fill")
                .font(.caption).foregroundStyle(Theme.success)
            Text("Если ИИ не справился — кредиты возвращаются сами. Купленный пакет тратится раньше кредитов.").font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(18).panelCard(20)
    }
}

// «Баланс» в шапке вкладок — BalanceChip (Views/AppChrome.swift).

// MARK: - Понятные цены: значок кредита, сумма в деньгах, значок пакета

extension BillingCenter {
    /// Сколько стоит 1 кредит в самом маленьком наборе (100 кредитов) — для подписи «≈ 48 ₽».
    private var creditPrice: (rub: Double, usd: Double) {
        guard let p = me?.products.first(where: { $0.id == "credits_100" }), p.credits > 0 else { return (11.9, 0.15) }
        return (p.rub / Double(p.credits), p.usd / Double(p.credits))
    }
    /// «≈ 107 ₽» / «≈ $1.35» за столько кредитов.
    func money(_ credits: Int, exact: Bool = false) -> String {
        if russia || AppLanguage.isRussian {
            let rub = Double(credits) * creditPrice.rub
            let text = exact ? String(format: "%.1f", rub).replacingOccurrences(of: ".", with: ",") : CalculationEngine.format(rub.rounded())
            return (exact ? "" : "≈ ") + text + " ₽"
        }
        return (exact ? "" : "≈ ") + String(format: "$%.2f", Double(credits) * creditPrice.usd)
    }
    /// Цена функции в кредитах (nil — бесплатно или оплата выключена). С ценой по размеру задачи — для обычной задачи:
    /// кадр 2K движком сервера, концепция моделью сервера, разбор одного фото, 25 позиций без готовой цены.
    func credits(for kind: String) -> Int? {
        guard let me, me.enabled else { return nil }
        if let p = me.pricing {
            switch kind {
            case "imageEdit", "image": if let id = p.defaultEngine, let c = p.frames[id]?["2K"] { return c }
            case "json": if let m = p.defaultModel, let c = p.json?[m] { return c }
            case "vision": if let c = p.vision { return c }
            case "chat": if let c = p.chat { return c }
            case "priceEstimate25": if let c = p.priceEstimate25 { return c }
            case "smeta": if let c = p.smetaFrom { return c }
            case "smetaPage": if p.smetaQuote == true { return nil }
            default: break
            }
        }
        guard let price = me.prices[kind], price > 0 else { return nil }
        return price
    }

    /// Больше позиций за один запрос цен сервер не ищет.
    nonisolated static let priceItemsLimit = 40
    /// «До N» за поиск цен по `items` позициям — столько сервер спишет самое большее.
    func priceEstimateCredits(items: Int) -> Int? {
        guard let base = credits(for: "priceEstimate25") else { return nil }
        let n = min(max(items, 1), Self.priceItemsLimit)
        guard sizeBased else { return base * ((n + 24) / 25) }
        if let by = me?.pricing?.priceEstimateBy, by.indices.contains(n) { return by[n] }
        // Сервер ещё не прислал список: цена 25 позиций по числу поисков (пачками по 5 и треть — повторно), вверх.
        func searches(_ k: Int) -> Int { (k + 4) / 5 + (k * 3 + 9) / 10 }
        return (base * searches(n) + searches(25) - 1) / searches(25)
    }

    /// Цена считается по размеру задачи и сверяется по факту (сервер с 04.12).
    var sizeBased: Bool { me?.pricing != nil }

    /// Смета по документам — по числу позиций: перед запуском сервер считает позиции и показывает цену.
    var smetaByContent: Bool { me?.pricing?.smetaQuote == true }

    /// Кадр в этом разрешении (4K — панорама 360°) движком, который рисует на сервере первым.
    /// Точная цена кадра (дробная) — для задач из многих кадров (6 граней точки 360°, кадры видеоролика).
    func frameCreditsExact(resolution: String = "2K", engine: String? = nil) -> Double? {
        guard let me, me.enabled, let p = me.pricing, let id = engine ?? p.defaultEngine else { return nil }
        return p.framesExact?[id]?[resolution]
    }

    func frameCredits(resolution: String = "2K", engine: String? = nil) -> Int? {
        guard let me, me.enabled else { return nil }
        if let p = me.pricing, let id = engine ?? p.defaultEngine, let c = p.frames[id]?[resolution] { return c }
        return credits(for: "imageEdit")
    }

    /// Оценка до запуска, итог — по факту (ИИ: модель думает столько, сколько нужно; цены рынка: готовые цены бесплатны).
    func isEstimate(_ kind: String) -> Bool { sizeBased && ["json", "vision", "chat", "priceEstimate25", "smeta", "smetaPage"].contains(kind) }

    /// Сколько бесплатно в день (nil — квоты нет).
    func freePerDay(_ kind: String) -> Int? { me?.freePerDay?[kind] }
}

/// «1 кредит», «3 кредита», «5 кредитов» — русские формы по числу; на других языках — «%lld кредитов» из каталога.
enum CreditsText {
    static func count(_ n: Int) -> String {
        if AppLanguage.isRussian { return "\(n) " + ShoppingText.plural(n, "кредит", "кредита", "кредитов") }
        return n == 1 ? "1 " + "кредит".tr : String(format: "%lld кредитов".tr, n)
    }

    /// Цена многокадровой задачи: «≈ 30 кредитов, не больше 36» — обычно спишется около N, больше M не спишется никогда.
    static func estimate(approx: Int?, max top: Int) -> String {
        guard let approx, approx < top else { return count(top) }
        return String(format: "≈ %@, не больше %lld".tr, count(approx), top)
    }

    /// Только слово под числом баланса: «кредит», «кредита», «кредитов».
    static func word(_ n: Int) -> String {
        if AppLanguage.isRussian { return ShoppingText.plural(n, "кредит", "кредита", "кредитов") }
        return (n == 1 ? "кредит" : "кредитов").tr
    }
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

/// Над названием товара: «ПАКЕТ», «ПОДПИСКА» или «◎ 100 кредитов».
struct ProductBadge: View {
    let item: BillingMe.Item?
    var body: some View {
        if let item {
            if item.grants != nil {
                Label("ПАКЕТ · не сгорает", systemImage: "shippingbox.fill").font(.caption2.weight(.bold)).foregroundStyle(Theme.orange)
            } else if item.plan != nil {
                Label(String(format: "ПОДПИСКА · %@ в месяц".tr, CreditsText.count(item.credits)), systemImage: "crown.fill").font(.caption2.weight(.bold)).foregroundStyle(Theme.gold)
            } else {
                HStack(spacing: 4) { CreditCoin(size: 12, shine: false); Text(CreditsText.count(item.credits).uppercased()).font(.caption2.weight(.bold)).foregroundStyle(Theme.gold) }
            }
        }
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

