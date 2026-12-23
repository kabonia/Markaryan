import Foundation
import UIKit
import UserNotifications

/// Long AI jobs (renders, design concepts) run in a background URLSession: iOS keeps the transfer going
/// while the app is minimised or even unloaded, wakes the app when the server answers and the app posts
/// a notification «готово» or «не получилось». Short helper answers do not need this.
final class BackgroundAI: NSObject, URLSessionDataDelegate {
    static let shared = BackgroundAI()
    static let identifier = "smetapro.background-ai"

    /// Set by the app delegate when iOS relaunches the app for finished transfers.
    var systemCompletion: (() -> Void)?

    private struct Job {
        var title: String
        var data = Data()
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        /// The request body on disk (background uploads need a file); deleted when the transfer ends.
        var file: URL?
    }
    private var jobs: [Int: Job] = [:]
    private let lock = NSLock()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.timeoutIntervalForRequest = 330
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// Wakes the session up after a relaunch, so finished transfers are delivered.
    func reconnect() {
        _ = session
        Self.sweepTemporaryFiles()
    }

    /// Request bodies of transfers that ended while the app was unloaded: older than a day — nobody needs them.
    private static func sweepTemporaryFiles() {
        DispatchQueue.global(qos: .utility).async {
            let folder = FileManager.default.temporaryDirectory
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            let old = Date().addingTimeInterval(-24 * 3600)
            for file in files where file.lastPathComponent.hasPrefix("ai-") && file.pathExtension == "json" {
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if date < old { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    /// Sends the request through the background session; `title` names the job in the notification.
    func send(_ request: URLRequest, title: String) async throws -> (Data, HTTPURLResponse) {
        Self.askForNotificationsOnce()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ai-\(UUID().uuidString).json")
        try (request.httpBody ?? Data()).write(to: file)
        var upload = request
        upload.httpBody = nil
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: upload, fromFile: file)
            // The description outlives a relaunch: the notification can still name the job.
            task.taskDescription = title
            lock.lock(); jobs[task.taskIdentifier] = Job(title: title, continuation: continuation, file: file); lock.unlock()
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        // After a relaunch the waiting screen is gone, but the answer is still read — to tell «готово» from «не получилось».
        if jobs[dataTask.taskIdentifier] == nil { jobs[dataTask.taskIdentifier] = Job(title: dataTask.taskDescription ?? "Задача ИИ") }
        jobs[dataTask.taskIdentifier]?.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let job = jobs.removeValue(forKey: task.taskIdentifier); lock.unlock()
        let http = task.response as? HTTPURLResponse
        let ok = error == nil && http.map { (200...299).contains($0.statusCode) } == true
        if let file = job?.file { try? FileManager.default.removeItem(at: file) }
        let title = job?.title ?? task.taskDescription ?? "Задача ИИ"
        // Nobody waits for the answer (the app was unloaded during the job): the screen cannot show it by itself.
        let orphan = job?.continuation == nil
        // Long polls of a running job («смета по документам»): only the real end is worth a notification.
        let body = job.map { String(decoding: $0.data.prefix(400), as: UTF8.self) } ?? ""
        let isPoll = task.originalRequest?.url?.path.hasSuffix("/wait") == true
        let stillRunning = body.contains("\"status\":\"running\"")
        let failedJob = body.contains("\"status\":\"failed\"")
        if isPoll && (stillRunning || !ok) { return finish(job, task: task, error: error, http: http) }
        let success = ok && !failedJob
        Task { @MainActor in
            // Only when the person is not looking at the app: in the foreground the screen shows the result itself.
            if UIApplication.shared.applicationState != .active {
                let body: String
                if !success { body = "Откройте приложение — помощник подскажет, что делать." }
                else if orphan { body = "Приложение было закрыто во время работы. Откройте тот же экран — если результата нет, запустите ещё раз." }
                else { body = "Откройте приложение, чтобы посмотреть результат." }
                Self.notify(title: String(format: (success ? "%@: готово" : "%@: не получилось").tr, title.tr), body: body.tr)
            }
        }
        finish(job, task: task, error: error, http: http)
    }

    private func finish(_ job: Job?, task: URLSessionTask, error: Error?, http: HTTPURLResponse?) {
        guard let continuation = job?.continuation else { return }
        if let error { continuation.resume(throwing: error) }
        else if let http { continuation.resume(returning: (job?.data ?? Data(), http)) }
        else { continuation.resume(throwing: URLError(.badServerResponse)) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { self.systemCompletion?(); self.systemCompletion = nil }
    }

    // MARK: Notifications

    private static var asked = false
    static func askForNotificationsOnce() {
        guard !asked, !ScreenshotMode.active else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Hooks the background session into the app life cycle and shows notifications over the open app.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        QAPerf.mark("delegate_launch")
        defer { QAPerf.mark("delegate_launch_done") }
        UNUserNotificationCenter.current().delegate = self
        BackgroundAI.shared.reconnect()
        // Оформление «День»/«Вечер» (Views/AppChrome.swift): новые окна сразу в выбранной теме.
        MainActor.assumeIsolated { UIWindow.appearance().overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle }
        // Откуда сборка (Xcode / TestFlight / App Store) — точно по StoreKit, один раз за запуск; до ответа — по признакам сборки.
        // В симуляторе TestFlight не бывает, а AppTransaction.shared там просит войти в Apple Account
        // и закрывает экран системным окном (скриншоты CI) — спрашиваем только на устройстве.
        #if !targetEnvironment(simulator)
        Task { @MainActor in
            await AppChannel.resolve()
            // TestFlight: AppTransaction пришла после первого запроса баланса — спросить ещё раз (подарок тестировщикам).
            if AppChannel.testflightTransaction != nil { await BillingCenter.shared.refresh() }
        }
        #endif
        Task { @MainActor in await BillingCenter.shared.start() }
        // Окна, листы и алерты — в теме приложения («День»/«Вечер»/как в системе), а не по случайной системной.
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { (note.object as? UIWindow)?.overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle }
        }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundAI.identifier else { completionHandler(); return }
        BackgroundAI.shared.systemCompletion = completionHandler
        BackgroundAI.shared.reconnect()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// «Позвонить» в напоминании о задаче — сразу звонок.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let url = TaskReminders.callURL(response) { Task { @MainActor in UIApplication.shared.open(url) } }
        completionHandler()
    }
}

/// Быстрые действия на значке: холодный запуск приносит действие в параметрах сцены, уже открытое приложение —
/// через делегат сцены (QuickActionSceneDelegate в MarkaryanApp.swift).
extension AppDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let shortcut = options.shortcutItem {
            Task { @MainActor in QuickActions.handle(shortcut) }
        }
        let configuration = UISceneConfiguration(name: connectingSceneSession.configuration.name, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }
}

/// One look for the system parts: navigation bars with serif titles on the ivory page, lists on the same page,
/// emerald segmented controls — so system screens do not look different from the app's own.
enum AppAppearance {
    static func apply() {
        let ink = UIColor(Theme.ink), page = UIColor(Theme.background), accent = UIColor(Theme.orange)
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base
        }
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        bar.backgroundColor = page.withAlphaComponent(0.94)
        bar.shadowColor = UIColor.white.withAlphaComponent(0.06)
        bar.titleTextAttributes = [.font: serif(17, .semibold), .foregroundColor: ink]
        bar.largeTitleTextAttributes = [.font: serif(32, .bold), .foregroundColor: ink]
        let edge = bar.copy()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = bar.titleTextAttributes
        edge.largeTitleTextAttributes = bar.largeTitleTextAttributes
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        UINavigationBar.appearance().tintColor = accent

        UICollectionView.appearance().backgroundColor = page
        UITableView.appearance().backgroundColor = page

        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = accent
        segments.backgroundColor = UIColor(Theme.panelRaised)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(Theme.onAccent), .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
        segments.setTitleTextAttributes([.foregroundColor: ink, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
        UISwitch.appearance().onTintColor = accent
        UIPageControl.appearance().currentPageIndicatorTintColor = accent
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(Theme.panelRaised)
    }
}


/// Напоминания о задачах: накануне срока в 9:00, а у «Перезвонить» и «Приедет» — в свой час (когда — TaskMoments.swift).
enum TaskReminders {
    private static var pending: DispatchWorkItem?
    /// Последний список задач — чтобы поставить напоминания сразу после «Разрешить».
    private static var last: [ProjectTask] = []

    /// Пересобирает напоминания по открытым задачам; частые правки склеиваются в один проход.
    static func sync(_ tasks: [ProjectTask]) {
        pending?.cancel()
        last = tasks
        let work = DispatchWorkItem { schedule(tasks) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Человек сам поставил срок задаче: тут и спросить разрешение (один раз). После ответа напоминания пересоберутся.
    static func askIfNeeded() {
        guard !ScreenshotMode.active else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                guard granted else { return }
                DispatchQueue.main.async { sync(last) }
            }
        }
    }

    private static func schedule(_ tasks: [ProjectTask]) {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let next = TaskMoments.nearest(tasks.filter { $0.status != .done }.map { task in
            (item: task, moments: TaskMoments.list(due: task.dueDate, remindAt: task.remindAt, timed: task.timed == true,
                                                   since: task.timeSetAt ?? task.createdAt, now: now))
        })
        center.getPendingNotificationRequests { requests in
            // «maket.nikaHint.…» ставила подсказка на «Доме» — вторым уведомлением о той же задаче, и снять его было некому.
            center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter {
                $0.hasPrefix(prefix) || $0.hasPrefix("maket.nikaHint.")
            })
            guard !next.isEmpty else { return }
            // Без вопроса: разрешения ещё не спрашивали — молча пропускаем (спросим, когда человек сам поставит срок).
            center.getNotificationSettings { settings in
                let status = settings.authorizationStatus
                guard status == .authorized || status == .provisional || status == .ephemeral else { return }
                center.setNotificationCategories([UNNotificationCategory(identifier: callCategory, actions: [
                    UNNotificationAction(identifier: callAction, title: "Позвонить".tr, options: [.foreground])
                ], intentIdentifiers: [])])
                for entry in next { center.add(request(entry.item, entry.moment)) }
            }
        }
    }

    private static let prefix = "task-"
    private static let callCategory = "task.call", callAction = "task.call.phone", phoneKey = "phone"

    private static func request(_ task: ProjectTask, _ moment: TaskMoment) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title(task, moment)
        content.body = task.title
        content.sound = .default
        // Позвонить можно прямо из уведомления — номер есть у «Перезвонить» и «Приедет».
        if let phone = task.assigneePhone, PhoneRU.telURL(phone) != nil {
            content.categoryIdentifier = callCategory
            content.userInfo = [phoneKey: phone]
        }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: moment.date)
        // У приезда два напоминания: у второго свой номер, иначе оно заменило бы первое.
        let id = prefix + task.id.uuidString + (moment.kind == .hourBefore ? "-hour" : "")
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    private static func title(_ task: ProjectTask, _ moment: TaskMoment) -> String {
        let clock = task.clock.map { $0.formatted(date: .omitted, time: .shortened) }
        switch moment.kind {
        case .eve: return clock.map { String(format: "Завтра в %@".tr, $0) } ?? "Завтра срок задачи".tr
        case .day: return "Сегодня срок задачи".tr
        case .hourBefore: return clock.map { String(format: "Сегодня в %@".tr, $0) } ?? "Сегодня срок задачи".tr
        case .exact:
            // Слова общие: в общем объекте напоминание приходит и второму участнику, который его не ставил.
            if task.remindAt == nil || task.remindAt == task.dueDate, let clock { return String(format: "Сегодня в %@".tr, clock) }
            return "Напоминание".tr
        }
    }

    /// Нажали «Позвонить» в уведомлении — номер для звонка; обычное касание — nil.
    static func callURL(_ response: UNNotificationResponse) -> URL? {
        guard response.actionIdentifier == callAction else { return nil }
        return (response.notification.request.content.userInfo[phoneKey] as? String).flatMap(PhoneRU.telURL)
    }
}


/// Снимки экранов в CI (`-screenshotRoute`, только отладочная сборка): системный вопрос про уведомления не задаём —
/// он закрывал бы экран на снимке. В выпуске всегда false.
enum ScreenshotMode {
    static var active: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "screenshotRoute") != nil
        #else
        return false
        #endif
    }
}
