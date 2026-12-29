import Foundation
import UIKit

// MARK: - Кадры прогулки и фото 360° дорисовываются, когда приложение свёрнуто
//
// Правила и слова — Core/FrameQueue.swift. Конвейер кладёт сюда готовые запросы кадров (`enlist`), пока приложение на экране.
// Свернули — все, что ещё не нарисованы, разом уходят фоновой загрузкой: дальше их везёт iOS, даже если приложение выгрузит.
// Ответ ложится на диск; конвейер, вернувшись к кадру, берёт его отсюда (`take`) — без сети и без второй оплаты.
// Своя сессия, а не BackgroundAI: там по уведомлению на каждый запрос, а здесь их десятки — и одно уведомление на всю работу.

final class FrameCourier: NSObject, URLSessionDataDelegate {
    static let shared = FrameCourier()
    static let identifier = "smetapro.frames"
    private static let path = "v1/ai/image-edit"

    /// iOS разбудила приложение ради закончившихся загрузок (AppDelegate).
    var systemCompletion: (() -> Void)?

    private let lock = NSLock()
    private var queue = FrameQueue()
    /// Название работы для уведомления: «Видеоролик прогулки».
    private var titles: [String: String] = [:]
    private var bodies: [Int: Data] = [:]
    private var pace = 17
    private var watching = false

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 330
        configuration.timeoutIntervalForResource = 2 * 3600
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private struct Saved: Codable { var queue: FrameQueue; var titles: [String: String] }

    /// Список есть, а прочитать его пока нельзя (iPhone включили и ещё не разблокировали): поверх не пишем, читаем снова.
    private var unread = false

    private override init() {
        super.init()
        load()
    }

    /// Прочитать список; то, что успели добавить, пока он был закрыт, остаётся.
    private func load() {
        guard let data = try? Data(contentsOf: Self.list) else {
            unread = FileManager.default.fileExists(atPath: Self.list.path)
            return
        }
        unread = false
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        let late = queue.parcels
        queue = saved.queue
        for parcel in late { _ = queue.add(parcel) }
        titles = saved.titles.merging(titles) { $1 }
    }

    // MARK: Файлы: Application Support/FrameQueue

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("FrameQueue", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Запросы — десятки мегабайт и живут сутки: в копию iPhone не нужны.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()
    private static var list: URL { folder.appendingPathComponent("queue.json") }
    private static func body(_ file: String) -> URL { folder.appendingPathComponent(file + ".json") }
    private static func answer(_ file: String) -> URL { folder.appendingPathComponent(file + ".answer") }

    /// На главной очереди: пока `handOver` раздаёт список, его файлы на месте.
    private static func erase(_ files: [String]) {
        guard !files.isEmpty else { return }
        DispatchQueue.main.async {
            for file in files {
                try? FileManager.default.removeItem(at: body(file))
                try? FileManager.default.removeItem(at: answer(file))
            }
        }
    }

    /// Изменить список и записать его. Возвращает то, что вернул блок.
    private func edit<T>(_ change: (inout FrameQueue) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if unread { load() }
        let result = change(&queue)
        let jobs = Set(queue.parcels.map(\.job))
        titles = titles.filter { jobs.contains($0.key) }
        if !unread, let data = try? JSONEncoder().encode(Saved(queue: queue, titles: titles)) { try? data.write(to: Self.list, options: .atomic) }
        return result
    }

    private func read<T>(_ look: (FrameQueue) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return look(queue)
    }

    // MARK: Конвейер

    /// Вид снят, запрос готов: положить на диск. `pace` — сколько запросов в минуту принимает сервер.
    func enlist(key: String, title: String, body: Data, pace: Int) {
        guard let job = FrameQueue.job(ofKey: key) else { return }
        let file = UUID().uuidString
        guard (try? body.write(to: Self.body(file), options: .atomic)) != nil else { return }
        let extra = edit { $0.add(FrameParcel(key: key, job: job, file: file, at: Date())) }
        lock.lock(); titles[job] = title; self.pace = pace; lock.unlock()
        if let extra { Self.erase([extra]) }
        watch()
    }

    /// Кадр пришёл обычным путём.
    func done(_ key: String) {
        guard read({ $0.parcel(key) }) != nil else { return }
        if let file = edit({ $0.remove(key) }) { Self.erase([file]) }
    }

    /// Ответ, который пришёл без приложения: отдаётся один раз. nil — его нет, спрашивать сервер.
    func take(_ key: String) -> Data? {
        guard let parcel = read({ $0.parcel(key) }), parcel.state == .answered else { return nil }
        let data = try? Data(contentsOf: Self.answer(parcel.file))
        if let file = edit({ $0.remove(key) }) { Self.erase([file]) }
        return data
    }

    /// Кадр уже нарисован и оплачен без нас: в цену следующего запуска не входит.
    func isAnswered(prefix: String) -> Bool { read { $0.isAnswered(prefix: prefix) } }
    func isAnswered(launch: String) -> Bool { read { $0.isAnswered(launch: launch) } }

    /// Работа закончена или остановлена: ничего больше не отправлять. Оплаченные ответы остаются до следующего запуска.
    func stop(_ job: String) {
        let keys = read { q in Set(q.parcels.filter { $0.job == job && $0.state == .sent }.map(\.key)) }
        Self.erase(edit { $0.stop(job) })
        guard !keys.isEmpty else { return }
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription.map(keys.contains) == true { task.cancel() }
        }
    }

    // MARK: Свернули и вернулись

    private func watch() {
        lock.lock()
        let first = !watching
        watching = true
        lock.unlock()
        guard first else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.handOver() }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.comeBack() }
    }

    /// Всё, что ждёт, — iOS, разом. Кадры, которые обычный путь уже начал, уходят тоже: по тому же ключу сервер не рисует дважды.
    private func handOver() {
        let waiting = read { $0.waiting }
        guard !waiting.isEmpty, let base = AIServerConfig.baseURL else { return }
        lock.lock(); let pace = pace; lock.unlock()
        BackgroundAI.askForNotificationsOnce()
        let now = Date()
        for (parcel, start) in zip(waiting, FrameQueue.starts(count: waiting.count, pace: pace)) {
            // Файла нет — фоновая отправка закрыла бы приложение.
            let body = Self.body(parcel.file)
            guard FileManager.default.isReadableFile(atPath: body.path) else { continue }
            let request = AIServerConfig.request(base, Self.path, method: "POST", timeout: 330, accept: "application/json")
            let task = session.uploadTask(with: request, fromFile: body)
            task.taskDescription = parcel.key
            if start > 0 { task.earliestBeginDate = now.addingTimeInterval(start) }
            _ = edit { $0.mark(parcel.key, .sent, at: now) }
            task.resume()
        }
    }

    /// Приложение снова на экране: что iOS ещё не начала, нарисует обычный путь — он быстрее и сразу сверяет кадр.
    private func comeBack() {
        session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            let now = Date()
            for task in tasks where task.countOfBytesSent == 0 {
                guard let key = task.taskDescription else { continue }
                _ = self.edit { $0.recall(key, at: now) }
                task.cancel()
            }
        }
    }

    /// Запуск приложения (AppDelegate): забрать то, что iOS довезла без нас, и убрать старое.
    func reconnect() {
        Self.erase(edit { $0.prune(now: Date()) })
        guard read({ !$0.sending.isEmpty }) || systemCompletion != nil else { return }
        _ = session
        watch()
    }

    // MARK: Ответы

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); bodies[dataTask.taskIdentifier, default: Data()].append(data); lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let data = bodies.removeValue(forKey: task.taskIdentifier) ?? Data(); lock.unlock()
        guard let key = task.taskDescription, let parcel = read({ $0.parcel(key) }), parcel.state != .answered else { return }
        if (error as? URLError)?.code == .cancelled { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        let painted = error == nil && (200...299).contains(status) && (try? data.write(to: Self.answer(parcel.file), options: .atomic)) != nil
        _ = edit { $0.mark(key, painted ? .answered : .failed, at: Date()) }
        if painted { try? FileManager.default.removeItem(at: Self.body(parcel.file)) }
        // Кредиты кончились: остальные получили бы тот же отказ.
        if status == 402 { stop(parcel.job) }
        finishedIfLast(parcel.job)
    }

    /// Все кадры работы довезены, а приложение свёрнуто — одно уведомление на всю работу.
    private func finishedIfLast(_ job: String) {
        let (left, progress) = read { q in (q.sending.contains { $0.job == job }, q.progress(job)) }
        guard !left, progress.done > 0 else { return }
        // Готовые точки 360° открываются прогулкой; ролик ещё собирать — касание просто вернёт в приложение.
        let round = read { q in q.parcels.contains { $0.job == job && !$0.key.hasPrefix("walk:") } }
        let result = round ? ResultAddress(.walk, id: job) : nil
        lock.lock(); let title = titles[job]; lock.unlock()
        Task { @MainActor in
            guard UIApplication.shared.applicationState != .active else { return }
            BackgroundAI.notify(id: "frames-" + job, title: String(format: "%@: кадры готовы".tr, title ?? "Прогулка".tr),
                                body: "Откройте приложение — iPhone проверит их и закончит. Это бесплатно.".tr, result: result)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            self.systemCompletion?()
            self.systemCompletion = nil
        }
    }
}
