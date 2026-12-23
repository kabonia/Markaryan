import Foundation
import UIKit
import UserNotifications

/// Long AI jobs (renders, design concepts) run in a background URLSession: iOS keeps the transfer going
/// while the app is minimised or even unloaded, wakes the app when the server answers and the app posts
/// a notification «готово» or «не получилось». Short helper answers do not need this.
/// Оплаченный ответ при этом не теряется: он записан «билетом» (Core/PaidAnswers.swift), и если ждать его уже некому,
/// ложится на своё место сам (Core/PaidDelivery.swift).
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
        /// Билет оплаченного ответа; nil — бесплатный запрос или опрос.
        var ticket: String?
    }

    /// Подпись загрузки: переживает перезапуск приложения. Прежние сборки писали в неё одно название.
    private struct Label: Codable {
        var title: String
        var ticket: String?

        init(title: String, ticket: String?) { self.title = title; self.ticket = ticket }

        init(_ text: String?) {
            if let data = text?.data(using: .utf8), let label = try? JSONDecoder().decode(Label.self, from: data) { self = label }
            else { self.init(title: text ?? "Задача ИИ", ticket: nil) }
        }

        var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? title }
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
    /// `owner` — чья это работа (комната, объект): её ответ ляжет туда, даже если приложение закроют.
    func send(_ request: URLRequest, title: String, owner: PaidOwner? = nil) async throws -> (Data, HTTPURLResponse) {
        Self.askForNotificationsOnce()
        let paid = Self.ticket(for: request, owner: owner)
        // Этот же запрос уже оплачен, а его ответ ещё не показывали (приложение закрывали): отдать сразу.
        if let paid, let answer = paid.answer, let url = request.url,
           let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            if let ticket = PaidAnswers.shared.ticket(paid.ticket) { await PaidDelivery.taken(ticket) }
            hand(paid.ticket, answer)
            return (answer, ok)
        }
        let file: URL
        if let paid { file = paid.file } else {
            file = FileManager.default.temporaryDirectory.appendingPathComponent("ai-\(UUID().uuidString).json")
            try (request.httpBody ?? Data()).write(to: file)
        }
        var upload = request
        upload.httpBody = nil
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: upload, fromFile: file)
            // The description outlives a relaunch: the notification can still name the job.
            task.taskDescription = Label(title: title, ticket: paid?.ticket).text
            lock.lock()
            jobs[task.taskIdentifier] = Job(title: title, continuation: continuation, file: paid == nil ? file : nil, ticket: paid?.ticket)
            lock.unlock()
            task.resume()
        }
    }

    private static func ticket(for request: URLRequest, owner: PaidOwner?) -> PaidAnswers.Sending? {
        guard let body = request.httpBody, let path = request.url?.path else { return nil }
        var owner = owner ?? PaidOwner()
        if owner.object == nil { owner.object = DataLedger.currentProject }
        return PaidAnswers.shared.open(path: path.hasPrefix("/") ? String(path.dropFirst()) : path, body: body, owner: owner)
    }

    /// Ответ отдан экрану: через несколько секунд, когда экран его сохранит, наша копия не нужна.
    func hand(_ ticket: String, _ answer: Data) {
        PaidAnswers.shared.hand(ticket, answer: answer)
        Task.detached {
            try? await Task.sleep(for: .seconds(5))
            if !self.awaited(ticket) { PaidAnswers.shared.settled(ticket) }
        }
    }

    /// Этот же ответ ждёт ещё один экран: тот же запрос ушёл второй раз, пока первый был в пути, — билет и тело общие.
    private func awaited(_ ticket: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return jobs.values.contains { $0.ticket == ticket && $0.continuation != nil }
    }

    /// Запросы, которые iOS ещё везёт с прошлого запуска.
    func aliveTickets(_ done: @escaping @Sendable (Set<String>) -> Void) {
        session.getAllTasks { tasks in done(Set(tasks.compactMap { Label($0.taskDescription).ticket })) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        // After a relaunch the waiting screen is gone, but the answer is still read — to tell «готово» from «не получилось».
        if jobs[dataTask.taskIdentifier] == nil {
            let label = Label(dataTask.taskDescription)
            jobs[dataTask.taskIdentifier] = Job(title: label.title, ticket: label.ticket)
        }
        jobs[dataTask.taskIdentifier]?.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let job = jobs.removeValue(forKey: task.taskIdentifier); lock.unlock()
        let http = task.response as? HTTPURLResponse
        let ok = error == nil && http.map { (200...299).contains($0.statusCode) } == true
        if let file = job?.file { try? FileManager.default.removeItem(at: file) }
        let label = Label(task.taskDescription)
        // Nobody waits for the answer (the app was unloaded during the job): the screen cannot show it by itself.
        let orphan = job?.continuation == nil
        let data = job?.data ?? Data(), status = http?.statusCode ?? 0
        if let ticket = label.ticket {
            let refused = error == nil && !ok && PaidAnswers.isRefusal(status: status, body: data)
            landed(ticket, answer: ok ? data : nil, refusal: refused ? AIErrorText.server(data, status: status) : nil,
                   topUp: PaidAnswers.isShort(status: status, body: data), orphan: orphan)
        } else if orphan, ok, task.originalRequest?.url?.path.hasSuffix("/wait") == true {
            // Long polls of a running job («смета по документам»): the estimate centre goes on following or files the result.
            let house = task.originalRequest?.url?.path.contains("/house/scans/") == true
            Task { @MainActor in if house { HouseScanCenter.shared.landed(data) } else { DocEstimateCenter.shared.landed(data) } }
        }
        finish(job, task: task, error: error, http: http)
    }

    /// Чем кончился платный запрос: ответ — экрану или на своё место; обрыв — запомнить; отказ (кредиты вернулись) экран
    /// показал сам — забыть, а без экрана — запомнить слова сервера. Приложение свёрнуто — уведомление, которое ведёт к
    /// результату.
    private func landed(_ ticket: String, answer: Data?, refusal: String?, topUp: Bool, orphan: Bool) {
        let vault = PaidAnswers.shared
        // Тот же ответ придёт и живому экрану — покажет и сообщит он.
        guard let paid = vault.ticket(ticket), !(orphan && awaited(ticket)) else { return }
        if let answer {
            if orphan { vault.keep(ticket, answer: answer) } else { hand(ticket, answer) }
        } else if let refusal {
            // Тот же запрос ещё ждёт другой экран — билет и тело нужны ему.
            if orphan { vault.refused(ticket, words: refusal, topUp: topUp) } else if !awaited(ticket) { vault.close(ticket) }
        } else {
            vault.lostLine(ticket, told: !orphan)
        }
        Task { @MainActor in
            let task = PaidDelivery.task(paid)
            var address = PaidDelivery.home(paid), failed = answer == nil
            if orphan {
                // Ждать некому: ответ — на своё место, а не вышло — сказать, почему.
                if failed { PaidDelivery.missed(ticket) } else {
                    address = vault.ticket(ticket).flatMap(PaidDelivery.deliver)
                    failed = address == nil
                }
            } else if TaskCenter.shared.running.contains(where: { $0.id == task }) {
                // Задача на плашке объявит о себе сама (LiveProgress.finish).
                return
            }
            TaskNotice.post(task: task, title: PaidDelivery.name(paid), stage: nil, failed: failed, address: address)
        }
    }

    private func finish(_ job: Job?, task: URLSessionTask, error: Error?, http: HTTPURLResponse?) {
        guard let continuation = job?.continuation else { return }
        if let error { continuation.resume(throwing: error) }
        else if let http { continuation.resume(returning: (job?.data ?? Data(), http)) }
        else { continuation.resume(throwing: URLError(.badServerResponse)) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            // Экран или PaidDelivery дописывают результат на диск — после этого iOS снова усыпит приложение.
            await PaidDelivery.settle()
            self.systemCompletion?()
            self.systemCompletion = nil
        }
    }

    // MARK: Notifications

    private static var asked = false
    static func askForNotificationsOnce() {
        guard !asked, !ScreenshotMode.active else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Уведомление прямо сейчас; касание ведёт к самой вещи (`result`, nil — просто откроет приложение) — это весь путь для любой
    /// новости: ответ оператора, мастер прислал фото или назвал цену. `id` — номер события: то же ещё раз заменит прежнее, а не
    /// придёт вторым. `kind` — вид из «Уведомлений» (Core/NotifyPrefs.swift); `silent` — без звука в любое время. У задач ИИ — `TaskNotice`.
    static func notify(id: String = UUID().uuidString, title: String, body: String, result: ResultAddress? = nil, kind: NotifyKind = .ready, silent: Bool = false) {
        let content = UNMutableNotificationContent()
        content.title = title.tr
        content.body = body.tr
        // Звук и важность — по виду и часу; вид выключен в «Уведомлениях» — не присылаем.
        guard NotifyPrefs.configure(content, kind) else { return }
        if silent {
            content.sound = nil
            content.interruptionLevel = .passive
        }
        if let result { content.userInfo = [ResultAddress.notificationKey: result.url.absoluteString] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// Уведомление о готовой (или не вышедшей) работе — одно на задачу, и ведёт к самому результату. Только когда на приложение
/// не смотрят: открытое показывает готовое на плашке.
@MainActor enum TaskNotice {
    /// `stage` — чем кончилось («Рендер готов · за 42 с»), уже переведено; nil — общими словами. `quiet` — без звука: о том же
    /// только что сказала карточка процесса на экране блокировки, а это останется в списке уведомлений.
    static func post(task id: String, title: String, stage: String?, failed: Bool, address: ResultAddress?, quiet: Bool = false) {
        guard UIApplication.shared.applicationState != .active else { return }
        let advice = (failed ? "Откройте — там причина и что можно сделать." : "Нажмите, чтобы открыть результат.").tr
        BackgroundAI.notify(id: ResultAddress.readyID(id), title: String(format: (failed ? "%@: не получилось" : "%@: готово").tr, title),
                            body: Phrases.line([stage, advice]), result: address, silent: quiet)
    }

    /// Результат открыли или увидели в приложении — уведомление о нём больше не нужно.
    static func remove(task id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [ResultAddress.readyID(id)])
    }
}

/// Hooks the background session into the app life cycle and shows notifications over the open app.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        QAPerf.mark("delegate_launch")
        defer { QAPerf.mark("delegate_launch_done") }
        UNUserNotificationCenter.current().delegate = self
        BackgroundAI.shared.reconnect()
        FrameCourier.shared.reconnect()
        // Удалённое, чьё «Отменить» не успело погаснуть до закрытия приложения, — доделать: оплаченное в «Оплаченные».
        DispatchQueue.global(qos: .utility).async { UndoTrash.sweep() }
        // Ответы ИИ, которые пришли без нас: разложить по местам, когда приложение на экране (сообщения — людям, а не фону).
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            BackgroundAI.shared.aliveTickets { alive in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    PaidDelivery.recover(alive: alive)
                }
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PaidDelivery.sleeping() }
        }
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
        // Кадры прогулки и фото 360° (Core/FrameCourier.swift).
        if identifier == FrameCourier.identifier {
            FrameCourier.shared.systemCompletion = completionHandler
            FrameCourier.shared.reconnect()
            return
        }
        guard identifier == BackgroundAI.identifier else { completionHandler(); return }
        BackgroundAI.shared.systemCompletion = completionHandler
        BackgroundAI.shared.reconnect()
    }

    /// Уведомление пришло в открытое приложение. То, о чём оно, уже перед глазами (та самая переписка, тот самый платёж) — не мешаем.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let address = Self.address(notification.request)
        Task { @MainActor in completionHandler(ShownResults.shows(address) ? [] : [.banner, .sound]) }
    }

    private static func address(_ request: UNNotificationRequest) -> ResultAddress? {
        ResultAddress.notification(id: request.identifier, link: request.content.userInfo[ResultAddress.notificationKey] as? String)
    }

    /// Касание уведомления — прямо к результату, платежу или задаче (Core/ResultAddress.swift), а не просто открыть приложение.
    /// Приложение только запускается — ссылка дождётся главного экрана. «Позвонить» в напоминании о задаче — сразу звонок.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let url = TaskReminders.callURL(response) { Task { @MainActor in UIApplication.shared.open(url) } }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let address = Self.address(response.notification.request) {
            Task { @MainActor in DeepLinkCenter.shared.open(.result(address)) }
        }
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
                for entry in next { if let reminder = request(entry.item, entry.moment) { center.add(reminder) } }
            }
        }
    }

    private static let prefix = "task-"
    private static let callCategory = "task.call", callAction = "task.call.phone", phoneKey = "phone"

    /// nil — «Сроки задач» выключены в «Уведомлениях».
    private static func request(_ task: ProjectTask, _ moment: TaskMoment) -> UNNotificationRequest? {
        let content = UNMutableNotificationContent()
        content.title = title(task, moment)
        content.body = task.title
        guard NotifyPrefs.configure(content, .tasks, at: moment.date) else { return nil }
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
