import CoreLocation
import PDFKit
import SwiftUI
import UIKit

// MARK: - «Участок» на iPhone: файл объекта, чтение выписки, геопозиция
// Правила и слова — Core/Parcel*.swift без iOS.

extension ParcelWords {
    /// Язык и единицы приложения.
    static var app: ParcelWords {
        ParcelWords(tr: { $0.tr }, length: { value in
            let tenth = (value * 10).rounded() / 10
            return Units.length(tenth, digits: tenth == tenth.rounded() ? 0 : 1)
        }, area: { Units.area($0, digits: 0) })
    }
}

/// Участок объекта: у каждого объекта — свой файл в «HouseScans».
enum ParcelStore {
    /// Участок объекта поменяли: `object` — UUID. Открытый экран и страница дома перечитывают.
    static let changed = Notification.Name("ParcelStoreChanged")

    private static var shared: URL { HouseScanStore.root.appendingPathComponent("parcel.json") }
    static func url(_ object: UUID) -> URL { HouseScanStore.root.appendingPathComponent("parcel-" + object.uuidString + ".json") }

    /// Участок прежних версий был один на все объекты — он переезжает в дом: открытый сейчас, иначе последний из домов. Домов нет —
    /// в открытый объект. Один раз при запуске, а не при первом взгляде: иначе участок достался бы тому, кого открыли первым.
    @MainActor static func adoptShared(in store: AppStore) {
        let houses = store.objects.filter { $0.passport.kind == .house }
        let open = store.activeProjectID
        guard let object = houses.first(where: { $0.id == open })?.id ?? houses.last?.id ?? open else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: shared.path), !fm.fileExists(atPath: url(object).path) else { return }
        try? fm.moveItem(at: shared, to: url(object))
    }

    static func remove(_ object: UUID) {
        try? FileManager.default.removeItem(at: url(object))
        ParcelReading.erase(object)
        NotificationCenter.default.post(name: changed, object: object)
    }

    /// Убрать участок, но оставить прочитанную выписку: пока видно «Отменить», оплаченное чтение не пропадает.
    static func hide(_ object: UUID) {
        try? FileManager.default.removeItem(at: url(object))
        NotificationCenter.default.post(name: changed, object: object)
    }

    static func load(_ id: UUID?) -> CadastralParcel? {
        let object = id ?? AppStore.looseWorkID
        guard let data = try? Data(contentsOf: url(object)) else { return nil }
        return try? JSONDecoder().decode(CadastralParcel.self, from: data)
    }

    /// false — не записалось: на iPhone нет места.
    @discardableResult static func save(_ parcel: CadastralParcel, object: UUID) -> Bool {
        try? FileManager.default.createDirectory(at: HouseScanStore.root, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(parcel), (try? data.write(to: url(object), options: .atomic)) != nil else { return false }
        NotificationCenter.default.post(name: changed, object: object)
        return true
    }

    /// Поправить план прямо в файле — для «Отменить», когда экран уже закрыт; открытый перечитает сам.
    static func edit(_ object: UUID, _ change: (inout ParcelPlan) -> Void) {
        guard var parcel = load(object) else { return }
        parcel.edit(change)
        parcel.editedAt = Date()
        save(parcel, object: object)
    }

    /// Участок пришёл от второго участника или из копии объекта: более поздняя правка остаётся.
    static func receive(_ parcel: CadastralParcel, for object: UUID) {
        let mine = load(object)
        guard let best = CadastralParcel.merged(local: mine, remote: parcel), best != mine else { return }
        save(best, object: object)
    }
}

// MARK: - Выписка: страницы → прочитанное

/// Чтение выписки живёт дольше экрана: страницы и ключ запроса на диске, поэтому «Назад», звонок или закрытие приложения
/// второй раз денег не стоят. Прочитанное ждёт проверки, страницы (на них фамилия) стираются сразу после чтения.
@MainActor final class ParcelReading: ObservableObject {
    static let shared = ParcelReading()

    enum State: Equatable {
        /// Идёт чтение: с какого времени.
        case reading(Date)
        case failed(SavedFailure)
        /// Прочитано, человек ещё не проверил.
        case ready(ParcelExtract)
    }

    /// Что лежит на диске между запуском и проверкой.
    private struct Job: Codable {
        var key = UUID().uuidString
        var attempt = 0
        var pages: [String] = []
        /// Цена, на которую человек согласился.
        var credits: Int?
        var found: ParcelExtract?
    }

    static let maxPages = 4
    @Published private(set) var states: [UUID: State] = [:]
    /// Страницы пишутся на диск: второе касание не начнёт второе чтение.
    @Published private(set) var starting = false

    /// Экран «Участка» открыт: итог чтения и так на виду, сообщать отдельно не нужно.
    private var watching: [UUID: Int] = [:]

    private init() {}

    func watch(_ object: UUID, _ on: Bool) { watching[object] = max(0, watching[object, default: 0] + (on ? 1 : -1)) }
    private func isWatched(_ object: UUID) -> Bool { watching[object, default: 0] > 0 }

    func isReading(_ object: UUID) -> Bool { if case .reading = states[object] { return true } else { return false } }

    nonisolated private static func folder(_ object: UUID) -> URL {
        HouseScanStore.root.appendingPathComponent("parcel-read-" + object.uuidString, isDirectory: true)
    }

    nonisolated static func erase(_ object: UUID) { try? FileManager.default.removeItem(at: folder(object)) }

    private static func job(_ object: UUID) -> Job? {
        (try? Data(contentsOf: folder(object).appendingPathComponent("job.json"))).flatMap { try? JSONDecoder().decode(Job.self, from: $0) }
    }

    @discardableResult private static func keep(_ job: Job, _ object: UUID) -> Bool {
        try? FileManager.default.createDirectory(at: folder(object), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(job) else { return false }
        return (try? data.write(to: folder(object).appendingPathComponent("job.json"), options: .atomic)) != nil
    }

    /// Открыли экран: прочитанное раньше — показать, оборванное — предложить дочитать (тем же ключом, без второй оплаты).
    func open(_ object: UUID) {
        guard states[object] == nil, let job = Self.job(object) else { return }
        if let found = job.found { states[object] = .ready(found) }
        else if !job.pages.isEmpty { states[object] = .failed(SavedFailure("Чтение прервалось. Повторите — второй раз кредиты не спишутся.")) }
    }

    /// Файл с текстом читаем на iPhone; nil — текста нет (скан) или это не выписка: нужен ИИ.
    nonisolated static func text(of url: URL) -> ParcelExtract? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
        var text = ""
        for index in 0..<min(document.pageCount, 60) { text += (document.page(at: index)?.string ?? "") + "\n" }
        let found = ParcelExtract.read(text)
        // Один номер или одна площадь — не прочитали: такой файл отдаём ИИ.
        return found.hasBorders || (found.area != nil && found.category != nil) ? found : nil
    }

    /// Прочитали сами, без ИИ.
    func take(_ found: ParcelExtract, object: UUID) {
        var job = Job()
        job.found = found
        Self.erase(object)
        Self.keep(job, object)
        withAnimation(.snappy) { states[object] = .ready(found) }
    }

    /// Прочитать страницы ИИ. `price` — цена с кнопки.
    func start(_ pages: [UIImage], object: UUID, price: AIPrice) async {
        guard !starting, !pages.isEmpty else { return }
        if case .reading = states[object] { return }
        starting = true
        defer { starting = false }
        var job = Job()
        job.credits = price.credits
        let folder = Self.folder(object), images = Array(pages.prefix(Self.maxPages))
        job.pages = await Task.detached(priority: .userInitiated) { () -> [String] in
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var names: [String] = []
            for (index, image) in images.enumerated() {
                let name = "\(index).jpg"
                guard let data = CountSession.fitted(image, maxSide: 2400).jpegData(compressionQuality: 0.88),
                      (try? data.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { break }
                names.append(name)
            }
            return names
        }.value
        guard job.pages.count == images.count, Self.keep(job, object) else {
            Self.erase(object)
            states[object] = .failed(.noSpaceForPhotos)
            return
        }
        run(object)
    }

    /// Продолжить или повторить: ключ прежний, пока ответа не было.
    func run(_ object: UUID) {
        if case .reading = states[object] { return }
        guard let job = Self.job(object), !job.pages.isEmpty else { states[object] = .failed(.noPhotos); return }
        withAnimation(.snappy) { states[object] = .reading(Date()) }
        Task { await ask(job, object) }
    }

    private func ask(_ job: Job, _ object: UUID) async {
        guard let base = AIServerConfig.baseURL else { states[object] = .failed(.noServer); return }
        let photos = job.pages.compactMap { UIImage(contentsOfFile: Self.folder(object).appendingPathComponent($0).path) }
        guard !photos.isEmpty else { states[object] = .failed(.noPhotos); return }
        var turns = photos.map { ClaudeTurn(role: .user, text: "Лист выписки", image: $0) }
        turns.append(ClaudeTurn(role: .user, text: "Прочитай сведения об участке и таблицу углов."))
        var client = ServerAIClient(base: base)
        let key = "parcel:" + job.key + (job.attempt == 0 ? "" : ":r" + String(job.attempt))
        client.requestKey = key
        let launch = AILaunch(.parcel, price: job.credits.map { .credits($0) }, place: AIPlace(title: "Участок".tr, objectID: object), key: key)
        do {
            let data = try await launch.run {
                try await client.structured(system: ParcelExtract.system, turns: turns, toolName: "land_plot", toolDescription: "Сведения об участке из выписки ЕГРН",
                                            schema: ParcelExtract.schema, maxTokens: 6000)
            }
            let found = try ParcelExtract.decode(data)
            guard !found.isEmpty else { throw ClaudeError.unread("", refunded: false) }
            // Пока читали, участок удалили — ответ его не воскрешает.
            guard var kept = Self.job(object) else { states[object] = nil; return }
            kept.found = found
            Self.keep(kept, object)
            for page in kept.pages { try? FileManager.default.removeItem(at: Self.folder(object).appendingPathComponent(page)) }
            withAnimation(.snappy) { states[object] = .ready(found) }
            tell(object)
        } catch {
            guard var kept = Self.job(object) else { states[object] = nil; return }
            var failure = SavedFailure(error)
            // Стало дороже, чем на кнопке: ничего не списано, новая цена — в словах; «Повторить» — согласие на неё.
            if let asked = error as? AIPayNeeded {
                kept.credits = asked.price
                Self.keep(kept, object)
                BillingCenter.shared.setBalance(asked.balance)
            }
            if let refunded = SavedFailure.unread(error) {
                kept.attempt += 1
                Self.keep(kept, object)
                failure = SavedFailure("Не нашли сведений об участке. Снимите лист целиком, ровно и при хорошем свете.", needsNewPhotos: true)
                if refunded { failure.text += " " + "Кредиты вернули.".tr }
            }
            withAnimation(.snappy) { states[object] = .failed(failure) }
            let action = AIWork.parcel.title
            if isWatched(object) { HelperCenter.shared.noted(failure.told(error), action: action) } else { HelperCenter.shared.failed(failure.told(error), action: action) }
        }
    }

    /// Прочитали: экран открыт — всё видно и так, ушли — сказать и дать открыть.
    private func tell(_ object: UUID) {
        Haptics.success()
        guard !isWatched(object) else { return }
        if UIApplication.shared.applicationState != .active {
            BackgroundAI.notify(id: "parcel-" + object.uuidString, title: "Выписка прочитана", body: "Откройте «Участок» и проверьте цифры.",
                                result: ResultAddress(.screen, id: "parcel", object: object))
        }
        UndoCenter.shared.saved("Выписка прочитана", button: "Проверить") { AppNavigator.shared.go(.parcel) }
    }

    /// Проверили и записали или отказались: страницы и черновик больше не нужны.
    func finish(_ object: UUID) {
        Self.erase(object)
        withAnimation(.snappy) { states[object] = nil }
    }

    /// Для снимков экрана.
    func show(_ state: State?, for object: UUID) { states[object] = state }
}

// MARK: - Геопозиция

/// Точная геопозиция (до 10–20 м) — для поиска участка и привязки скана к карте и солнцу.
@MainActor final class PreciseLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var best: CLLocation?
    private var timeout: Task<Void, Never>?

    static func current() async -> CLLocation? { await PreciseLocation().locate() }

    /// Доступ к месту запрещён — просить точку бесполезно, помогут «Настройки».
    static var denied: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .denied || status == .restricted
    }

    private func locate() async -> CLLocation? {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            if manager.authorizationStatus == .notDetermined {
                // Пока человек читает системный вопрос, 8 секунд не идут (раньше позиция терялась, если ответить не сразу);
                // запасной предел — 2 минуты, если вопрос так и не закрыли.
                manager.requestWhenInUseAuthorization()
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    self?.finish(self?.best)
                }
            } else {
                startUpdates()
            }
        }
    }

    /// До 8 секунд ждём точку точнее 15 м, иначе берём лучшую из полученных.
    private func startUpdates() {
        guard continuation != nil else { return }
        manager.startUpdatingLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.finish(self?.best)
        }
    }

    private func finish(_ location: CLLocation?) {
        manager.stopUpdatingLocation()
        timeout?.cancel()
        continuation?.resume(returning: location)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: self.startUpdates()
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            // Первой приходит запомненная точка — с прошлого места: ждём свежую.
            for location in locations where location.horizontalAccuracy >= 0 && abs(location.timestamp.timeIntervalSinceNow) < 15 {
                if self.best == nil || location.horizontalAccuracy < self.best!.horizontalAccuracy { self.best = location }
            }
            if let best = self.best, best.horizontalAccuracy <= 15 { self.finish(best) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if self.best == nil { self.finish(nil) } }
    }
}

