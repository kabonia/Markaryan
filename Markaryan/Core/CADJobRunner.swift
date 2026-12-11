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

    private var payload: [String: Any] = [:]
    private var formats: [String] = []
    private var title = ""
    private var key = ""
    private var task: Task<Void, Never>?

    /// Уже оплачено и не провалилось: дальше только следим, нового списания нет.
    var hasPaidJob: Bool { job.map { !$0.failed } ?? false }

    /// Новое описание (план или навес): показать уже оплаченную задачу, если она есть, и свежую цену.
    func prepare(payload: [String: Any], formats: [String], title: String) async {
        cancel()
        self.payload = payload
        self.formats = formats
        self.title = title
        key = CADExport.payloadKey(payload, formats: formats)
        quote = nil
        job = nil
        files = []
        error = nil
        if let id = CADExport.rememberedJob(key), let saved = try? await CADExport.status(id) {
            if saved.failed {
                CADExport.remember(nil, for: key)
                CADExport.forgetRequestKey(for: key)
            } else {
                job = saved
                follow()
            }
        }
        do {
            quote = try await CADExport.quote(plan: payload, formats: formats)
        } catch {
            if job == nil { self.error = error.localizedDescription }
        }
    }

    /// «Оплатить и собрать»: списание не выше показанной цены.
    func start() {
        guard let quote, !working else { return }
        cancel()
        task = Task { [weak self] in await self?.run(quote) }
    }

    /// «Проверить снова»: следим за уже оплаченной задачей.
    func follow() {
        guard let job else { return }
        cancel()
        task = Task { [weak self] in await self?.watch(job) }
    }

    /// Лист закрыли: слежение останавливается, задача на сервере идёт дальше.
    func cancel() {
        task?.cancel()
        task = nil
    }

    private func run(_ quote: CADExport.Quote) async {
        working = true
        error = nil
        let started: CADExport.Job
        do {
            started = try await CADExport.start(plan: payload, formats: formats, title: title, maxCredits: quote.credits,
                                                requestKey: CADExport.requestKey(for: key))
        } catch {
            working = false
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            // Цена могла измениться (сервер не берёт больше показанной) — показываем свежую.
            if let fresh = try? await CADExport.quote(plan: payload, formats: formats) { self.quote = fresh }
            return
        }
        job = started
        CADExport.remember(started.id, for: key)
        Task { await BillingCenter.shared.refresh() }
        await watch(started)
    }

    /// Ждём готовности (не дольше 15 минут на одно открытие листа) и скачиваем файлы. Ошибка сети не теряет задачу.
    private func watch(_ start: CADExport.Job) async {
        working = true
        error = nil
        defer { working = false }
        var current = start
        let deadline = Date().addingTimeInterval(15 * 60)
        do {
            while !current.ready && !current.failed {
                guard Date() < deadline else {
                    error = "Файл ещё собирается — загляните чуть позже.".tr
                    return
                }
                try await Task.sleep(for: .seconds(1.5))
                current = try await CADExport.status(current.id)
                job = current
            }
            if current.failed {
                CADExport.remember(nil, for: key)
                CADExport.forgetRequestKey(for: key)
                error = "Не удалось собрать файл. Кредиты возвращены.".tr
                await BillingCenter.shared.refresh()
                return
            }
            var urls: [URL] = []
            for format in current.files {
                urls.append(try await CADExport.download(jobID: current.id, format: format, name: title))
            }
            files = urls
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
