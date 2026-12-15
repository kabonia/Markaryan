import Foundation

/// Одна задача Pro-экспорта на сервере (IFC/STEP плана, навес с раскроем): цена → оплата → слежение → файлы.
/// Общий для листов экспорта и навеса. Оплаченная задача не теряется: она запоминается по описанию и форматам,
/// при новом открытии листа показывается снова (а не просит платить ещё раз); повтор после обрыва связи идёт
/// с тем же ключом запроса — сервер вернёт ту же задачу без второго списания.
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
    private var task: Task<Void, Never>?
    /// Номер текущего описания: ответы, пришедшие для прежнего описания (человек успел поменять размеры), отбрасываются.
    private var generation = 0
    /// Лист закрыт: ответ, пришедший после закрытия, слежение не запускает (иначе оно шло бы 15 минут без экрана).
    private var closed = false

    /// Уже оплачено и не провалилось: дальше только следим, нового списания нет.
    var hasPaidJob: Bool { job.map { !$0.failed } ?? false }

    /// Новое описание (план или навес): показать уже оплаченную задачу, если она есть, и свежую цену.
    func prepare(payload: [String: Any], formats: [String], title: String) async {
        cancel()
        closed = false
        generation += 1
        let current = generation
        self.payload = payload
        self.formats = formats
        self.title = title
        key = CADExport.payloadKey(payload, formats: formats)
        quote = nil
        job = nil
        files = []
        error = nil
        loading = true
        defer { if current == generation { loading = false } }
        if let id = CADExport.rememberedJob(key) {
            do {
                let saved = try await CADExport.status(id)
                guard current == generation, !closed else { return }
                if saved.failed {
                    CADExport.remember(nil, for: key)
                    CADExport.forgetRequestKey(for: key)
                } else {
                    job = saved
                    follow()
                }
            } catch CADExport.Failure.notFound {
                // Задачи на сервере больше нет (срок хранения вышел) — можно собрать заново.
                guard current == generation else { return }
                CADExport.remember(nil, for: key)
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
        await prepare(payload: payload, formats: formats, title: title)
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

    private func run(_ quote: CADExport.Quote) async {
        let began = Date()
        working = true
        error = nil
        let current = generation, key = self.key, payload = self.payload, formats = self.formats, title = self.title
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
        Task { await BillingCenter.shared.refresh() }
        guard !Task.isCancelled, current == generation else { working = false; return }
        job = started
        await watch(started)
        // Журнал скорости: от «Оплатить и собрать» до файлов (лист закрыли раньше — «остановлено»).
        let outcome: PerfOutcome = !files.isEmpty ? .done : (Task.isCancelled || closed ? .stopped : .failed)
        PerfLog.record(kind: .cad, seconds: Date().timeIntervalSince(began), outcome: outcome, credits: quote.credits > 0 ? quote.credits : nil, started: began)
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
                error = "Не удалось собрать файл. Кредиты возвращены.".tr
                await BillingCenter.shared.refresh()
                return
            }
            var urls: [URL] = []
            for format in state.files {
                urls.append(try await CADExport.download(jobID: state.id, format: format, name: title))
            }
            guard current == generation else { return }
            files = urls
        } catch is CancellationError {
            return
        } catch CADExport.Failure.notFound(let text) {
            CADExport.remember(nil, for: key)
            job = nil
            error = text
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
