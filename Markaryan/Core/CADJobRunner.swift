import Foundation

/// Одна задача Pro-экспорта на сервере (IFC/STEP плана, навес с раскроем): цена → оплата → слежение → файлы.
/// Общий для листов экспорта и навеса. Оплаченная задача не теряется: она запоминается по описанию и форматам,
/// при новом открытии листа показывается снова (а не просит платить ещё раз); повтор после обрыва связи идёт
/// с тем же ключом запроса — сервер вернёт ту же задачу без второго списания. Готовый файл остаётся в телефоне
/// (`CADJobBook`): открывается без сети и не пропадает, когда комнату поправили.
@MainActor
final class CADJobRunner: ObservableObject {
    @Published private(set) var quote: CADExport.Quote?
    @Published private(set) var job: CADExport.Job?
    @Published private(set) var files: [URL] = []
    @Published private(set) var error: String?
    @Published private(set) var working = false
    @Published private(set) var loading = false

    private var payload: [String: Any] = [:]
    private var formats: [String] = []
    private var title = ""
    private var key = ""
    /// Для чего файл и чей он — чтобы «Отправить» нашло его и после правки плана.
    private var scope: CADScope?
    private var object: UUID?
    private let book: CADJobBook
    private var task: Task<Void, Never>?
    /// Номер текущего описания: ответы, пришедшие для прежнего описания (человек успел поменять размеры), отбрасываются.
    private var generation = 0
    /// Лист закрыт: ответ, пришедший после закрытия, слежение не запускает (иначе оно шло бы 15 минут без экрана).
    private var closed = false

    init(book: CADJobBook = .shared) { self.book = book }

    /// Уже оплачено и не провалилось: дальше только следим, нового списания нет.
    var hasPaidJob: Bool { job.map { !$0.failed } ?? false }

    /// Строка «готов · открыть» или «готовится»: оплаченный файл как есть — без цены и без сверки с планом, даже если комнату
    /// с тех пор поправили. Готовый открывается без сети, за остальным следим. `payload` — план сейчас: по нему
    /// «Повторить» после неудачи.
    func open(_ record: CADJobRecord, payload: [String: Any]) {
        cancel()
        closed = false
        generation += 1
        self.payload = payload
        formats = record.formats
        title = record.title
        key = record.key
        scope = record.scope
        object = record.object
        quote = nil
        error = nil
        loading = false
        let kept = book.files(record)
        show(record, kept)
        if kept.isEmpty { follow() }
    }

    /// Новое описание (план или навес): показать уже оплаченную задачу или готовый файл, если они есть, и свежую цену.
    /// `scope` и `object` — для чего файл: по ним его найдёт «Отправить».
    func prepare(payload: [String: Any], formats: [String], title: String, scope: CADScope? = nil, object: UUID? = nil) async {
        cancel()
        closed = false
        generation += 1
        let current = generation
        self.payload = payload
        self.formats = formats
        self.title = title
        self.scope = scope
        self.object = object
        key = CADExport.payloadKey(payload, formats: formats)
        quote = nil
        job = nil
        files = []
        error = nil
        if let record = book.record(key: key), case let kept = book.files(record), !kept.isEmpty {
            // Файл уже в телефоне: ни сервер, ни новая цена не нужны.
            note(record.id)
            show(record, kept)
            return
        }
        loading = true
        defer { if current == generation { loading = false } }
        if let id = CADExport.rememberedJob(key) ?? book.record(key: key)?.id {
            note(id)
            do {
                let saved = try await CADExport.status(id)
                guard current == generation, !closed else { return }
                if saved.failed {
                    CADExport.remember(nil, for: key)
                    CADExport.forgetRequestKey(for: key)
                    book.remove(id)
                    // Ушёл, не дождавшись, и вернулся: иначе непонятно, почему снова цена.
                    error = "Не удалось собрать файл. Кредиты возвращены.".tr
                } else {
                    job = saved
                    follow()
                }
            } catch CADExport.Failure.notFound {
                // Задачи на сервере больше нет (срок хранения вышел) — можно собрать заново.
                guard current == generation else { return }
                CADExport.remember(nil, for: key)
                book.gone(id)
            } catch {
                // Временный сбой: задача, скорее всего, есть — показываем её и следим, а не предлагаем платить снова.
                // Лист закрыли, пока ждали ответа (запрос отменён) — ничего не запускаем.
                guard current == generation, !closed, !Task.isCancelled else { return }
                job = CADExport.Job(id: id, status: "queued", progress: nil, message: nil, queuePosition: nil, files: [], cutting: nil)
                follow()
            }
        }
        do {
            let fresh = try await CADExport.quote(plan: payload, formats: formats)
            guard current == generation else { return }
            quote = fresh
        } catch {
            guard current == generation else { return }
            if job == nil { self.error = error.localizedDescription }
        }
    }

    /// «Повторить» после неудачной первой загрузки.
    func retry() async {
        await prepare(payload: payload, formats: formats, title: title, scope: scope, object: object)
    }

    /// «Оплатить и собрать»: списание не выше показанной цены.
    func start() {
        guard let quote, !working, !hasPaidJob, !closed else { return }
        cancel()
        task = Task { [weak self] in await self?.run(quote) }
    }

    /// «Проверить снова»: следим за уже оплаченной задачей.
    func follow() {
        guard let job, !closed else { return }
        cancel()
        task = Task { [weak self] in await self?.watch(job) }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    /// Лист закрыли: слежение останавливается и не начнётся от запоздалого ответа; задача на сервере идёт дальше.
    func close() {
        closed = true
        cancel()
    }

    /// Оплаченная задача — в книге: теперь её видно в «Отправить», что бы ни стало с планом.
    private func note(_ id: String) {
        book.started(CADJobRecord(id: id, key: key, scope: scope, object: object, formats: formats, title: title))
    }

    /// Файлов ещё нет — задача в очереди: экран покажет ход, а не «готово» без файла.
    private func show(_ record: CADJobRecord, _ kept: [URL]) {
        let cutting = record.cutting.flatMap { try? JSONDecoder().decode(CADExport.Cutting.self, from: $0) }
        job = CADExport.Job(id: record.id, status: kept.isEmpty ? "queued" : "ready", progress: kept.isEmpty ? nil : 1, message: nil, queuePosition: nil,
                            files: record.formats, cutting: cutting)
        files = kept
    }

    private func run(_ quote: CADExport.Quote) async {
        working = true
        error = nil
        let current = generation, key = self.key, payload = self.payload, formats = self.formats, title = self.title
        let scope = self.scope, object = self.object
        let requestKey = CADExport.requestKey(for: key)
        let started: CADExport.Job
        do {
            // Оплата не отменяется вместе с листом: запрос идёт до конца, номер задачи запоминается всегда —
            // иначе оплаченная задача потерялась бы, если лист закрыли, пока ждали ответа.
            started = try await Task.detached {
                try await CADExport.start(plan: payload, formats: formats, title: title, maxCredits: quote.credits, requestKey: requestKey)
            }.value
        } catch {
            working = false
            guard !Task.isCancelled, current == generation else { return }
            self.error = error.localizedDescription
            // Цена могла измениться (сервер не берёт больше показанной) — показываем свежую.
            if let fresh = try? await CADExport.quote(plan: payload, formats: formats), current == generation { self.quote = fresh }
            return
        }
        CADExport.remember(started.id, for: key)
        // Именно эта задача: пока ждали ответа, человек мог открыть другой план.
        book.started(CADJobRecord(id: started.id, key: key, scope: scope, object: object, formats: formats, title: title))
        Task { await BillingCenter.shared.refresh() }
        guard !Task.isCancelled, current == generation else { working = false; return }
        job = started
        await watch(started)
    }

    /// Ждём готовности (не дольше 15 минут на одно открытие листа) и скачиваем файлы. Сбой сети не обрывает слежение:
    /// повторяем с паузой до срока; задача пропала на сервере — так и говорим.
    private func watch(_ start: CADExport.Job) async {
        working = true
        error = nil
        defer { working = false }
        let current = generation
        var state = start
        let deadline = Date().addingTimeInterval(15 * 60)
        var pause = 1.5
        // Подряд неудачных опросов и последняя ошибка: долгий сбой (нет сети, сервер упал) виден, а не прячется
        // за «Собираем модель» до конца срока.
        var failures = 0
        var lastFailure: String?
        do {
            while !state.ready && !state.failed {
                guard Date() < deadline else {
                    error = lastFailure.map { String(format: "Не удаётся узнать, готов ли файл: %@ Задача на сервере сохранена — загляните чуть позже.".tr, $0) }
                        ?? "Файл ещё собирается — загляните чуть позже.".tr
                    return
                }
                try await Task.sleep(for: .seconds(pause))
                do {
                    state = try await CADExport.status(state.id)
                    pause = 1.5
                    failures = 0
                    lastFailure = nil
                    guard current == generation else { return }
                    if self.error != nil { self.error = nil }
                    job = state
                } catch CADExport.Failure.notFound {
                    throw CADExport.Failure.notFound("Задача не найдена — соберите файл заново.".tr)
                } catch is CancellationError {
                    return
                } catch {
                    if Task.isCancelled { return }
                    pause = min(pause * 2, 20)   // временный сбой — подождём и спросим снова
                    failures += 1
                    lastFailure = error.localizedDescription
                    if failures >= 3, current == generation {
                        self.error = String(format: "Нет ответа сервера: %@ Продолжаем спрашивать.".tr, error.localizedDescription)
                    }
                }
            }
            guard current == generation else { return }
            if state.failed {
                CADExport.remember(nil, for: key)
                CADExport.forgetRequestKey(for: key)
                // Человек смотрит на лист и видит ошибку сам — в строке её повторять незачем.
                book.remove(state.id)
                error = "Не удалось собрать файл. Кредиты возвращены.".tr
                await BillingCenter.shared.refresh()
                return
            }
            let urls = try await CADJobCollector.collect(state, title: title, into: book)
            guard current == generation else { return }
            files = urls
        } catch is CancellationError {
            return
        } catch CADExport.Failure.notFound(let text) {
            if await CADJobCollector.stayed(book.building.first { $0.id == state.id }) {
                job = nil
                error = "Файл — в аккаунте. Войдите, и он придёт сюда".tr
                return
            }
            CADExport.remember(nil, for: key)
            book.gone(state.id)
            job = nil
            error = text
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

/// Забирает готовые файлы с сервера в телефон.
@MainActor
enum CADJobCollector {
    /// Скачать файлы готовой задачи и положить их в книгу; возвращает, где они лежат.
    static func collect(_ job: CADExport.Job, title: String, into book: CADJobBook) async throws -> [URL] {
        var urls: [URL] = []
        for format in job.files {
            urls.append(try await CADExport.download(jobID: job.id, format: format, name: title))
        }
        return book.ready(job.id, files: urls, cutting: job.cutting.flatMap { try? JSONEncoder().encode($0) })
    }

    /// Оплатили и ушли, не дождавшись: при входе в «Отправить» и при запуске приложения забираем готовое сами — сервер
    /// хранит файлы несколько дней. Нет сети — попробуем в другой раз; уже идёт — второй раз то же не качаем.
    static func refresh(_ book: CADJobBook = .shared) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        book.settle { archive($0, $1) }
        for record in book.building {
            guard !Task.isCancelled else { return }
            do {
                let job = try await CADExport.status(record.id)
                // Пока спрашивали, открытый лист мог забрать файл или увидеть неудачу сам.
                guard book.building.contains(where: { $0.id == record.id }) else { continue }
                if job.failed {
                    if remembers(record) {
                        CADExport.remember(nil, for: record.key)
                        CADExport.forgetRequestKey(for: record.key)
                    }
                    if record.orphan { book.remove(record.id) } else { book.failed(record.id) }
                    await BillingCenter.shared.refresh()
                } else if job.ready {
                    _ = try await collect(job, title: record.title, into: book)
                    book.settle { archive($0, $1) }
                }
            } catch CADExport.Failure.notFound {
                if await stayed(record) { continue }
                if remembers(record) { CADExport.remember(nil, for: record.key) }
                book.gone(record.id)
            } catch {
                continue
            }
        }
    }

    private static var refreshing = false

    /// Сервер не знает задачу, потому что из аккаунта вышли — здесь или на другом телефоне. Файл в нём: заберём, когда войдут снова.
    static func stayed(_ record: CADJobRecord?) async -> Bool {
        guard await LoginCenter.shared.trustsGone() else { return true }
        return record.map { LoginCenter.shared.stayed($0.createdAt) } ?? false
    }

    /// Под этим планом помним именно эту задачу. Нет — там уже новая: её ключ запроса не трогаем, повтор после обрыва
    /// связи по нему вернёт её же.
    private static func remembers(_ record: CADJobRecord) -> Bool { CADExport.rememberedJob(record.key) == record.id }

    /// Удаление объекта и комнаты (`DataDeletionCenter.purge`): оплаченные файлы — в «Оплаченные».
    static func forget(object: UUID, rooms: [UUID], name: String?, in book: CADJobBook = .shared) {
        book.forget(object: object, rooms: rooms, name: name) { archive($0, $1) }
    }
    static func forget(room: UUID, name: String?, in book: CADJobBook = .shared) { book.forget(room: room, name: name) { archive($0, $1) } }

    /// Вид и ссылка — как у списания на сервере: из «На что ушли» файл открывается и после удаления. false — переехало не
    /// всё: остальное ждёт в книге.
    private static func archive(_ record: CADJobRecord, _ files: [URL]) -> Bool {
        PaidArchive.keep(kind: record.formats.contains("csv") ? "cadTruss" : "cadExport", title: record.title, ref: record.id, files: files,
                         projectName: record.project, createdAt: record.createdAt, move: true)
        return !files.contains { FileManager.default.fileExists(atPath: $0.path) }
    }
}
