import PDFKit
import SwiftUI
import UIKit

// MARK: - Платные разборы, которые живут дольше экрана: проверка сметы мастера, цены материалов, размеры по фото.
// Экран только показывает и нажимает: снимки и каждый ответ ложатся на диск здесь, поэтому «Назад», звонок или закрытие
// приложения ничего не стоят. Правила и формат — SavedResults, QuoteCheck, FoundPrices; счёт по фото — PhotoCount+App.

extension ResultText {
    /// Язык, рубли и даты приложения.
    static var app: ResultText {
        ResultText(tr: { $0.tr }, money: { CalculationEngine.money($0) }, date: { $0.formatted(date: .abbreviated, time: .omitted) })
    }
}

/// Что читаем по фото — чтобы подсказать, как снять иначе. Слова те же, что у сервера.
enum PhotoReading {
    case quote, receipt, sizes, plan

    var advice: String {
        switch self {
        case .quote: return "Не нашли строк сметы на фото — снимите ровнее и ближе."
        case .receipt: return "Не нашли итог на чеке — снимите ровнее, чтобы была видна сумма."
        case .sizes: return "Не получилось оценить размеры комнаты. Снимите её из угла, чтобы были видны пол, потолок и дверь."
        case .plan: return "На картинке не удалось найти комнаты. Снимите план ровнее и крупнее."
        }
    }
}

/// Что не получилось — для показа рядом с делом: текст уже переведён.
struct SavedFailure: Equatable {
    var text: String
    /// Не хватает кредитов: вместо «Повторить» — «Пополнить».
    var needsTopUp = false
    /// Прочитать нечего: главная кнопка — «Другие фото». Запись со снимками осталась — рядом «Попробовать ещё раз» с ценой:
    /// это уже новый запрос. О возврате кредитов сказано в тексте — если сервер их вернул.
    var needsNewPhotos = false

    init(_ text: String, needsNewPhotos: Bool = false) {
        self.text = text.tr
        self.needsNewPhotos = needsNewPhotos
    }

    /// `reading` — что читали по фото: пустой или испорченный ответ — не поломка, а повод снять иначе.
    init(_ error: Error, reading: PhotoReading? = nil) {
        if let reading, let refunded = Self.unread(error) {
            text = reading.advice.tr + (refunded ? " " + "Кредиты вернули.".tr : "")
            needsNewPhotos = true
            return
        }
        text = (error is DecodingError ? ClaudeError.badResponse : error).localizedDescription
        needsTopUp = (error as? ClaudeError)?.needsTopUp ?? false
        // Цена выросла — ничего не списано, кнопка рядом должна показать уже новую.
        if error is AIPayNeeded { Task { @MainActor in await BillingCenter.shared.refreshBalance() } }
    }

    /// То же — для общего сообщения: пустой ответ словами, а не кодом ошибки.
    func told(_ error: Error) -> Error {
        if needsNewPhotos { return ClaudeError.unread(text, refunded: false) }
        return error is DecodingError ? ClaudeError.badResponse : error
    }

    /// Ответ пришёл, но в нём ничего нет: вернул ли сервер кредиты. nil — ответа не было, повтор с тем же ключом бесплатен.
    static func unread(_ error: Error) -> Bool? {
        if case ClaudeError.unread(_, let refunded) = error { return refunded }
        return error is DecodingError ? false : nil
    }

    static let noServer = SavedFailure("ИИ сейчас недоступен — обновите приложение или попробуйте позже.")
    static let noPhotos = SavedFailure("Фото не открылись — снимите или выберите их ещё раз.", needsNewPhotos: true)
    static let noCity = SavedFailure("Сначала выберите город — цены ищем в нём.")
    /// Снимки не поместились — начинать не с чем.
    static let noSpaceForPhotos = SavedFailure("Не удалось сохранить фото на iPhone. Проверьте свободное место и попробуйте ещё раз.")
    /// Ответ не поместился: он пока только в памяти.
    static let noSpace = SavedFailure("Не записалось на iPhone: мало места. Освободите место, пока открыт этот экран, — иначе результат пропадёт.")
}

extension FoundPrices {
    /// Найти цены одним платным запросом (до `batch` позиций). Повтор с тем же ключом сервер не списывает.
    @MainActor static func search(_ asks: [PriceAsk], city: String, requestKey: String) async throws -> MarketEstimate {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Поиск цен работает через сервер приложения.") }
        let items = asks.prefix(batch).map { MarketEstimateRequestItem(name: $0.name, kind: $0.kind, unit: $0.unit, quantity: ($0.quantity * 100).rounded() / 100) }
        return try await ServerAIClient(base: base).priceEstimate(city: city, items: Array(items), requestKey: requestKey)
    }
}

/// «Файл» рядом со «Снять» и «Из галереи»: PDF — страницами по 1 600 px, картинка — как есть. Пусто — не открылось. PDF под
/// паролем — тоже: его страницы вышли бы белыми, а чтение платное.
enum PageImages {
    static func read(_ url: URL, limit: Int) -> [UIImage] { pages(url, limit: limit).images }

    /// `total` — сколько страниц в файле всего.
    static func pages(_ url: URL, limit: Int) -> (images: [UIImage], total: Int) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url) else {
            return (try? Data(contentsOf: url)).flatMap { UIImage(data: $0) }.map { ([$0], 1) } ?? ([], 0)
        }
        guard !document.isLocked else { return ([], 0) }
        let images = (0..<min(limit, document.pageCount)).compactMap { index -> UIImage? in
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox), scale = 1600 / max(bounds.width, bounds.height, 1)
            return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        }
        return (images, document.pageCount)
    }
}

extension SavedResults {
    /// Снимки — в папку записи, уменьшенные до 2 400 px (ИИ получает 1 568): «0.jpg», «1.jpg»… Не на главном потоке. Меньше
    /// имён, чем снимков, — не поместились.
    static func keep(_ images: [UIImage], _ kind: SavedResultKind, _ id: UUID) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            var names: [String] = []
            for (index, image) in images.enumerated() {
                let name = "\(index).jpg"
                let small = CountSession.fitted(image, maxSide: 2400)
                if let data = small.jpegData(compressionQuality: 0.85), write(data, name: name, kind, id) { names.append(name) }
            }
            return names
        }.value
    }

    static func image(_ name: String, _ kind: SavedResultKind, _ id: UUID) -> UIImage? {
        UIImage(contentsOfFile: file(name, kind, id).path)
    }

    /// Ответ, который ждать уже некому (`deliver`), — и номер вещи в «Моих файлах», чтобы её открыть. Счёт тем временем
    /// открыли — ответ ложится прямо в него. Комнату успели удалить — цены её материалов сразу уходят в «Оплаченные».
    @MainActor static func take(_ answer: Data, request ref: String, body: [String: Any], store: AppStore) -> String? {
        if let own = owner(ofRequest: ref), own.kind == .count, CountSession.live(own.id)?.take(answer, request: ref) == true {
            return FileEntry.id(.savedResult, own.kind.key(own.id))
        }
        guard let saved = deliver(answer, request: ref, body: body) else { return nil }
        if saved.kind == .prices, let record = load(MaterialPriceRecord.self, saved.id), record.calculator == nil, store.planInAnyObject(saved.id) == nil {
            remove(.prices, saved.id, title: saved.kind.title.tr)
            return nil
        }
        return FileEntry.id(.savedResult, saved.kind.key(saved.id))
    }

    /// Сигнал об изменениях этого вида: сохранили, удалили по одному или вместе с объектом.
    static func watch(_ kind: SavedResultKind, _ changed: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: SavedResults.changed, object: nil, queue: .main) { note in
            guard note.object == nil || note.object as? String == kind.rawValue else { return }
            Task { @MainActor in changed() }
        }
    }

    /// Вернулись в приложение: место на iPhone могли освободить — то, что не записалось, пишем ещё раз.
    static func whenBack(_ again: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in again() }
        }
    }
}

/// Когда началась каждая из идущих работ: закончилась — забываем.
enum WorkBegan {
    static func keep<Running: Collection>(_ began: inout [UUID: Date], _ running: Running) where Running.Element == UUID {
        for id in running where began[id] == nil { began[id] = Date() }
        for id in Array(began.keys) where !running.contains(id) { began[id] = nil }
    }
}

// MARK: - Проверка сметы мастера

/// Проверки сметы: список, чтение страниц и сверка цен. Экран: `start` → показать `record(id)`; `stages[id]` — что идёт
/// сейчас, `failures[id]` — что не вышло и чем помочь. Работа не привязана к экрану: ушли — допишется сама.
@MainActor final class QuoteChecks: ObservableObject {
    static let shared = QuoteChecks()

    enum Stage: Equatable {
        case reading
        /// Ищем цены: сколько позиций.
        case prices(Int)
    }

    /// Свежие первыми; вместе с недочитанными (`isDraft`).
    @Published private(set) var records: [QuoteCheckRecord]
    @Published private(set) var stages: [UUID: Stage] = [:] { didSet { WorkBegan.keep(&began, stages.keys) } }
    /// Когда начали: ушли и вернулись — время ожидания идёт дальше.
    private(set) var began: [UUID: Date] = [:]
    @Published private(set) var failures: [UUID: SavedFailure] = [:]
    /// Страницы пишутся на диск: второе касание кнопки не начнёт вторую платную проверку.
    @Published private(set) var starting = false
    /// Не записались на iPhone (кончилось место): пока только в памяти.
    private var unsaved: Set<UUID> = []
    private var watchers: [NSObjectProtocol] = []

    private init() {
        records = QuoteCheckRecord.all()
        watchers = [SavedResults.watch(.quote) { [weak self] in self?.reload() }, SavedResults.whenBack { [weak self] in self?.saveAgain() }]
    }

    /// С диска; то, что не поместилось на iPhone, остаётся как есть в памяти.
    private func reload() {
        let here = records.filter { unsaved.contains($0.id) }
        records = (here + QuoteCheckRecord.all().filter { !unsaved.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
    }

    private func saveAgain() { records.filter { unsaved.contains($0.id) }.forEach(keep) }

    func record(_ id: UUID) -> QuoteCheckRecord? { records.first { $0.id == id } }

    /// Проверки объекта; nil — все.
    func list(object: UUID?) -> [QuoteCheckRecord] { records.filter { object == nil || $0.object == object } }

    /// Самое большее, что спишет проверка: чтение страниц и сверка `items` позиций. nil — оплата выключена или цена не пришла.
    static func price(items: Int = FoundPrices.batch) -> Int? {
        guard let read = BillingCenter.shared.credits(for: "vision"), let search = BillingCenter.shared.priceEstimateCredits(items: items) else { return nil }
        return read + search
    }

    /// Новая проверка: страницы — на диск, и сразу номер записи; чтение и сверка идут дальше сами. `city` nil — город не
    /// выбран: смету прочитаем, а поиск цен подождёт. `instead` — проверка, чьи фото не прочитались: новые страницы её
    /// заменяют. nil — проверка уже начинается или страниц нет.
    func start(_ pages: [UIImage], words: String = "", object: UUID?, city: String?, store: AppStore, instead: UUID? = nil) async -> UUID? {
        guard !starting, !pages.isEmpty else { return nil }
        starting = true
        defer { starting = false }
        var record = QuoteCheckRecord(object: object)
        if !words.isEmpty { record.words = String(words.prefix(QuoteReading.maxWords)) }
        let chosen = Array(pages.prefix(QuoteReading.maxPages))
        record.pages = await SavedResults.keep(chosen, .quote, record.id)
        guard record.pages.count == chosen.count else {
            // Записались не все страницы: за чтение половины сметы платить не должны. Страницы остаются на экране.
            SavedResults.erase(.quote, record.id)
            failures[record.id] = .noSpaceForPhotos
            return record.id
        }
        keep(record)
        if let instead, let old = self.record(instead), old.isDraft, stages[instead] == nil {
            SavedResults.erase(.quote, instead)
            forget(instead)
        }
        resume(record.id, city: city, store: store)
        return record.id
    }

    /// С того места, где остановились: дочитать смету, потом сверить самые дорогие позиции.
    func resume(_ id: UUID, city: String?, store: AppStore) {
        guard stages[id] == nil, let record = record(id) else { return }
        forgive(id)
        guard record.isDraft else {
            if record.outcome == .unchecked { searchNext(id, city: city, store: store) }
            return
        }
        stages[id] = .reading
        Task {
            await read(record, store: store)
            stages[id] = nil
            if self.record(id)?.outcome == .unchecked { searchNext(id, city: city, store: store) }
        }
    }

    /// Сверить следующие позиции (до 40).
    func searchNext(_ id: UUID, city: String?, store: AppStore) {
        search(id, city: city, store: store) { record, city in record.nextBatch(city: city) }
    }

    /// Обновить самые старые цены (до 40).
    func refresh(_ id: UUID, city: String?, store: AppStore) {
        search(id, city: city, store: store) { record, city in record.refreshBatch(city: city) }
    }

    func delete(_ id: UUID) {
        guard let record = record(id) else { return }
        SavedResults.remove(.quote, id, title: SavedResultKind.quote.title.tr + " · " + record.title(.app))
        forget(id)
    }

    private func forget(_ id: UUID) {
        records.removeAll { $0.id == id }
        unsaved.remove(id)
        failures[id] = nil
    }

    private func read(_ record: QuoteCheckRecord, store: AppStore) async {
        let id = record.id
        guard let base = AIServerConfig.baseURL else { failures[id] = .noServer; return }
        let pages = record.pages.compactMap { SavedResults.image($0, .quote, id) }
        guard !pages.isEmpty else { failures[id] = .noPhotos; return }
        var turns = pages.map { ClaudeTurn(role: .user, text: "Страница сметы", image: $0) }
        // Числа из файла точнее, чем с картинки, и строки дальше последней страницы не теряются.
        if let words = record.words {
            turns.append(ClaudeTurn(role: .user, text: "Текст того же файла целиком. Числа бери отсюда; строки со страниц второй раз не пиши, а чего на страницах нет — добавь.\n" + words))
        }
        turns.append(ClaudeTurn(role: .user, text: "Перепиши смету по схеме."))
        var client = ServerAIClient(base: base)
        client.requestKey = record.readKey
        do {
            let data = try await client.structured(system: QuoteReading.system, turns: turns, toolName: "quote", toolDescription: "Строки сметы подрядчика",
                                                   schema: QuoteReading.schema, maxTokens: 16_000)
            let reading = try JSONDecoder().decode(QuoteReading.self, from: data)
            guard !reading.lines.isEmpty else { throw ClaudeError.unread("", refunded: false) }
            update(id) { $0.reading = reading; $0.words = nil }
            store.track("quote_check")
        } catch {
            // Строк нет — страницы остаются, а следующая попытка идёт новым ключом: прежний вернул бы то же самое.
            if SavedFailure.unread(error) != nil { update(id) { $0.attempt += 1 } }
            fail(id, error, reading: .quote)
        }
    }

    private func search(_ id: UUID, city: String?, store: AppStore, asks: (QuoteCheckRecord, String) -> [PriceAsk]) {
        guard stages[id] == nil, let record = record(id) else { return }
        guard let city, !city.isEmpty else { failures[id] = .noCity; return }
        let batch = asks(record, city)
        guard !batch.isEmpty else { return }
        forgive(id)
        stages[id] = .prices(batch.count)
        let key = FoundPrices.requestKey(record.readKey, city: city, asks: batch, after: record.prices)
        Task {
            do {
                let found = try await FoundPrices.search(batch, city: city, requestKey: key)
                update(id) { $0.merge(batch, found) }
                Haptics.success()
            } catch {
                fail(id, error)
            }
            stages[id] = nil
        }
    }

    /// Проверку успели удалить — и сообщать не о чем.
    private func fail(_ id: UUID, _ error: Error, reading: PhotoReading? = nil) {
        guard record(id) != nil else { return }
        let failure = SavedFailure(error, reading: reading)
        failures[id] = failure
        HelperCenter.shared.noted(failure.told(error), action: SavedResultKind.quote.title)
    }

    /// Новая попытка — прежняя ошибка уходит. «Мало места» остаётся, пока запись действительно не ляжет на диск.
    private func forgive(_ id: UUID) { failures[id] = unsaved.contains(id) ? .noSpace : nil }

    /// Дописать ответ. Проверку успели удалить (или весь объект) — ответ её не воскрешает.
    private func update(_ id: UUID, _ change: (inout QuoteCheckRecord) -> Void) {
        guard var record = record(id), unsaved.contains(id) || SavedResults.exists(.quote, id) else { return }
        change(&record)
        keep(record)
    }

    private func keep(_ record: QuoteCheckRecord) {
        if SavedResults.save(record) { unsaved.remove(record.id) } else { unsaved.insert(record.id) }
        failures[record.id] = unsaved.contains(record.id) ? .noSpace : nil
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record } else { records.insert(record, at: 0) }
    }
}

// MARK: - Цены материалов: комнаты и калькуляторов

extension PriceAsk {
    /// Список материалов комнаты — позициями для поиска цен.
    static func room(_ groups: [MaterialGroup]) -> [PriceAsk] {
        groups.flatMap(\.lines).map { PriceAsk(material: $0.name, unit: $0.unit, quantity: $0.quantity, packs: $0.packs, pack: $0.pack) }
    }
}

/// Купленные цены. Экран: `fit(…)` — что показать при нынешних материалах; `fit.missing` — сколько новых докупить;
/// `searching[id]`, `failures[id]` — что идёт и что не вышло. Номер: комната или `MaterialPriceRecord.owner(calculator:)`.
@MainActor final class MaterialPrices: ObservableObject {
    static let shared = MaterialPrices()

    @Published private(set) var records: [UUID: MaterialPriceRecord] = [:]
    /// Ищем сейчас: чьи цены → сколько позиций.
    @Published private(set) var searching: [UUID: Int] = [:] { didSet { WorkBegan.keep(&began, searching.keys) } }
    private(set) var began: [UUID: Date] = [:]
    @Published private(set) var failures: [UUID: SavedFailure] = [:]
    /// Не записались на iPhone (кончилось место): пока только в памяти.
    private var unsaved: Set<UUID> = []
    private var watchers: [NSObjectProtocol] = []

    private init() {
        reload()
        watchers = [SavedResults.watch(.prices) { [weak self] in self?.reload() }, SavedResults.whenBack { [weak self] in self?.saveAgain() }]
    }

    /// С диска; то, что не поместилось на iPhone, остаётся как есть в памяти.
    private func reload() {
        var saved = Dictionary(SavedResults.list(MaterialPriceRecord.self).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in unsaved { saved[id] = records[id] }
        records = saved
    }

    private func saveAgain() { unsaved.compactMap { records[$0] }.forEach(keep) }

    /// Нынешние материалы комнаты против купленных цен; nil — цен ещё не искали.
    func fit(_ plan: UUID, _ groups: [MaterialGroup]) -> MaterialPriceFit? { fit(plan, PriceAsk.room(groups)) }

    /// То же у калькулятора — при любых его размерах.
    func fit(_ kind: CalculationKind, _ result: CalculationResult) -> MaterialPriceFit? {
        fit(MaterialPriceRecord.owner(calculator: kind), PriceAsk.calculator(kind, result))
    }

    private func fit(_ id: UUID, _ items: [PriceAsk]) -> MaterialPriceFit? { records[id].map { MaterialPriceFit($0.prices, items: items) } }

    /// Найти цены новых материалов комнаты, а `refresh` — обновить самые старые. До 40 позиций за раз; экран можно закрыть.
    func search(_ plan: FloorPlan, _ groups: [MaterialGroup], city: String?, refresh: Bool = false, store: AppStore) {
        search(plan.id, PriceAsk.room(groups), city: city, refresh: refresh) { [self] prices in
            let record = MaterialPriceRecord(id: plan.id, title: plan.name, prices: prices)
            keep(record)
            guard store.planInAnyObject(plan.id) == nil else { return }
            // Комнату удалили, пока искали: оплаченное — в «Оплаченные», как всё остальное этой комнаты.
            SavedResults.remove(.prices, plan.id, title: SavedResultKind.prices.title.tr + " · " + record.title)
            records[plan.id] = nil
            unsaved.remove(plan.id)
            failures[plan.id] = nil
        }
    }

    /// Найти цены материалов расчёта: то, что уже купили для этого калькулятора, второй раз не ищем.
    func search(_ kind: CalculationKind, _ result: CalculationResult, city: String?, refresh: Bool = false) {
        search(MaterialPriceRecord.owner(calculator: kind), PriceAsk.calculator(kind, result), city: city, refresh: refresh) { [self] prices in
            keep(MaterialPriceRecord(calculator: kind, prices: prices))
        }
    }

    private func search(_ id: UUID, _ items: [PriceAsk], city: String?, refresh: Bool, save: @escaping (FoundPrices) -> Void) {
        guard searching[id] == nil else { return }
        guard let city, !city.isEmpty else { failures[id] = .noCity; return }
        let batch = Self.batch(items, known: records[id]?.prices, city: city, refresh: refresh)
        guard !batch.isEmpty else { return }
        failures[id] = unsaved.contains(id) ? .noSpace : nil
        searching[id] = batch.count
        let key = FoundPrices.requestKey(SavedResults.request(.prices, id), city: city, asks: batch, after: records[id]?.prices)
        Task {
            do {
                let found = try await FoundPrices.search(batch, city: city, requestKey: key)
                var prices = records[id]?.prices ?? FoundPrices(city: found.city)
                prices.merge(batch, found.items, city: found.city)
                save(prices)
                Haptics.success()
            } catch {
                failures[id] = SavedFailure(error)
                HelperCenter.shared.noted(error, action: SavedResultKind.prices.title)
            }
            searching[id] = nil
        }
    }

    /// Что уйдёт в поиск — по нему же цена на кнопке: «Найти цены 12 материалов · до N».
    static func batch(_ items: [PriceAsk], known: FoundPrices?, city: String, refresh: Bool) -> [PriceAsk] {
        let items = FoundPrices.unique(items.filter { $0.quantity > 0 })
        guard let known, known.isFor(city) else { return Array(items.prefix(FoundPrices.batch)) }
        return refresh ? known.oldest(in: items) : Array(known.missing(in: items).prefix(FoundPrices.batch))
    }

    private func keep(_ record: MaterialPriceRecord) {
        if SavedResults.save(record) { unsaved.remove(record.id) } else { unsaved.insert(record.id) }
        failures[record.id] = unsaved.contains(record.id) ? .noSpace : nil
        records[record.id] = record
    }
}

// MARK: - Размеры по фото

/// Размеры комнаты по фото: каждый разбор — своя запись, пока из него не создали комнату.
@MainActor final class PhotoSizes: ObservableObject {
    static let shared = PhotoSizes()

    @Published private(set) var records: [RoomSizesRecord]
    @Published private(set) var reading: Set<UUID> = [] { didSet { WorkBegan.keep(&began, reading) } }
    private(set) var began: [UUID: Date] = [:]
    @Published private(set) var failures: [UUID: SavedFailure] = [:]
    /// Снимки пишутся на диск: второе касание кнопки не начнёт вторую платную оценку.
    @Published private(set) var starting = false
    /// Не записались на iPhone (кончилось место): пока только в памяти.
    private var unsaved: Set<UUID> = []
    private var naming: Task<Void, Never>?
    private var watchers: [NSObjectProtocol] = []

    private init() {
        records = RoomSizesRecord.all()
        watchers = [SavedResults.watch(.sizes) { [weak self] in self?.reload() }, SavedResults.whenBack { [weak self] in self?.saveAgain() }]
    }

    /// С диска; то, что не поместилось на iPhone, остаётся как есть в памяти.
    private func reload() {
        let here = records.filter { unsaved.contains($0.id) }
        records = (here + RoomSizesRecord.all().filter { !unsaved.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
    }

    private func saveAgain() { records.filter { unsaved.contains($0.id) }.forEach(keep) }

    func record(_ id: UUID) -> RoomSizesRecord? { records.first { $0.id == id } }

    /// Снимки (до 3) — на диск, и сразу номер записи; оценка идёт дальше сама. Пришли из «Дизайна по фото» или «Примерки
    /// отделки» — `wish` и картинка `after`: комната получит тот же вид. `instead` — запись, чьи фото не прочитались: новые
    /// её заменяют. nil — уже начинается или снимков нет.
    func start(_ photos: [UIImage], object: UUID?, wish: RoomWish? = nil, after: UIImage? = nil, instead: UUID? = nil) async -> UUID? {
        guard !starting, !photos.isEmpty else { return nil }
        starting = true
        defer { starting = false }
        var record = RoomSizesRecord(object: object, wish: wish)
        let chosen = Array(photos.prefix(3)), all = chosen + [after].compactMap { $0 }
        let names = await SavedResults.keep(all, .sizes, record.id)
        guard names.count == all.count else {
            SavedResults.erase(.sizes, record.id)
            failures[record.id] = .noSpaceForPhotos
            return record.id
        }
        record.photos = Array(names.prefix(chosen.count))
        record.after = after == nil ? nil : names.last
        keep(record)
        if let instead, let old = self.record(instead), old.isDraft, !reading.contains(instead) { finish(instead) }
        read(record.id)
        return record.id
    }

    /// Оценить размеры; после обрыва связи — повторить тем же ключом, без второй оплаты.
    func read(_ id: UUID) {
        guard !reading.contains(id), let record = record(id), record.isDraft else { return }
        failures[id] = unsaved.contains(id) ? .noSpace : nil
        reading.insert(id)
        Task {
            await ask(record)
            reading.remove(id)
        }
    }

    private func ask(_ record: RoomSizesRecord) async {
        let id = record.id
        guard let base = AIServerConfig.baseURL else { failures[id] = .noServer; return }
        let photos = record.photos.compactMap { SavedResults.image($0, .sizes, id) }
        guard !photos.isEmpty else { failures[id] = .noPhotos; return }
        var turns = photos.map { ClaudeTurn(role: .user, text: "Фото комнаты", image: $0) }
        turns.append(ClaudeTurn(role: .user, text: "Оцени размеры комнаты."))
        var client = ServerAIClient(base: base)
        client.requestKey = record.requestKey
        do {
            let data = try await client.structured(system: PhotoRoomReading.system, turns: turns, toolName: "room_size", toolDescription: "Размеры комнаты по фото",
                                                   schema: PhotoRoomReading.schema, maxTokens: 2000)
            let answer = try JSONDecoder().decode(PhotoRoomReading.self, from: data)
            update(id) { $0.fill(answer) }
            Haptics.success()
        } catch {
            guard self.record(id) != nil else { return }
            if SavedFailure.unread(error) != nil { update(id) { $0.attempt += 1 } }
            let failure = SavedFailure(error, reading: .sizes)
            failures[id] = failure
            HelperCenter.shared.noted(failure.told(error), action: SavedResultKind.sizes.title)
        }
    }

    /// Человек поправил цифру.
    func edit(_ id: UUID, _ change: (inout RoomSizesRecord) -> Void) { update(id, change) }

    /// Название печатают по букве: на экране — сразу, на диск — когда остановились.
    func rename(_ id: UUID, _ name: String) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].name != name else { return }
        records[index].name = name
        naming?.cancel()
        naming = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { update(id) { _ in } }
        }
    }

    /// Комната создана — запись больше не нужна.
    func finish(_ id: UUID) {
        SavedResults.erase(.sizes, id)
        forget(id)
    }

    func delete(_ id: UUID) {
        guard let record = record(id) else { return }
        SavedResults.remove(.sizes, id, title: [SavedResultKind.sizes.title.tr, record.name].filter { !$0.isEmpty }.joined(separator: " · "))
        forget(id)
    }

    private func forget(_ id: UUID) {
        records.removeAll { $0.id == id }
        unsaved.remove(id)
        failures[id] = nil
    }

    private func update(_ id: UUID, _ change: (inout RoomSizesRecord) -> Void) {
        guard var record = record(id), unsaved.contains(id) || SavedResults.exists(.sizes, id) else { return }
        change(&record)
        keep(record)
    }

    private func keep(_ record: RoomSizesRecord) {
        if SavedResults.save(record) { unsaved.remove(record.id) } else { unsaved.insert(record.id) }
        failures[record.id] = unsaved.contains(record.id) ? .noSpace : nil
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record } else { records.insert(record, at: 0) }
    }
}
