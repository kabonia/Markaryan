import SwiftUI
import UIKit

// MARK: - Счёт по фото: съёмка по частям, платный счёт каждого снимка и правки касанием. Всё сохраняется само: снимок —
// сразу, ответ — как только пришёл, правка меток и размеров — через долю секунды. Экран закрыли посреди счёта — ответ
// всё равно допишется; открыли снова — тот же счёт. Правила и формат — Core/PhotoCount.swift.

struct CountPart: Identifiable {
    enum Status: Equatable { case counting, done, failed(String) }
    /// Что было до «Заново»: вернётся, если новый ответ не придёт.
    struct Before {
        var points: [CGPoint]
        var doubts: [CGPoint]
        var history: [Marks]
        var note: String
    }
    /// Метки, как они были до правки, — для «Отменить».
    struct Marks: Equatable {
        var points: [CGPoint]
        var doubts: [CGPoint]
    }
    let id: UUID
    let image: UIImage
    var points: [CGPoint] = []
    /// Места под вопросом: ИИ не уверен, человек ещё не сказал «есть» или «нет».
    var doubts: [CGPoint] = []
    var history: [Marks] = []
    var status: Status = .counting
    /// Замечание ИИ; «Заново» не удалось — почему (на диск идёт не это, а `aiNote`).
    var note = ""
    /// Замечание ИИ, пока вместо него показана ошибка.
    var aiNote: String?
    /// Ответ на этот снимок уже был.
    var counted = false
    /// Который раз считаем (ключ платного запроса — `PhotoCountRecord.requestKey`).
    var run = 0
    /// Последний запрос остался без ответа: повтор — с тем же ключом, второй раз сервер не спишет.
    var unanswered = false
    /// Что просили посчитать в последний раз (`CountSession.choice`); nil — счёт открыт с диска.
    var choice: String?
    var before: Before?
    /// Снимок стёрся: метки на месте, а считать заново нечего.
    var lost = false

    init(id: UUID = UUID(), image: UIImage) {
        self.id = id
        self.image = image
    }

    /// Снимок сохранённого счёта; непосчитанный ждёт кнопки «Заново». `image` nil — файла больше нет.
    init(_ saved: PhotoCountRecord.Part, image: UIImage?) {
        self.init(id: saved.id, image: image ?? Self.blank)
        lost = image == nil
        points = CountMarks.unpack(saved.marks)
        doubts = CountMarks.unpack(saved.doubts)
        note = saved.note
        counted = saved.counted
        run = saved.run
        unanswered = saved.awaits
        status = saved.counted ? .done : .failed(lost ? SavedFailure.noPhotos.text : "Этот снимок ещё не посчитан.".tr)
    }

    var saved: PhotoCountRecord.Part {
        PhotoCountRecord.Part(id: id, photo: Self.photoName(id), marks: CountMarks.pack(before?.points ?? points),
                              doubts: CountMarks.pack(before?.doubts ?? doubts), counted: counted,
                              asked: unanswered || status == .counting, note: before?.note ?? aiNote ?? note, run: run)
    }

    /// Запомнить метки перед правкой.
    mutating func remember() {
        history.append(Marks(points: points, doubts: doubts))
        if history.count > 50 { history.removeFirst() }
    }

    static func photoName(_ id: UUID) -> String { id.uuidString + ".jpg" }

    /// Серый лист вместо стёртого снимка: счёт на месте.
    private static let blank: UIImage = {
        let size = CGSize(width: 400, height: 300)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGray5.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }()
}

/// Keeps every part of a big pile: each photo is counted by the AI in the background
/// while the user keeps shooting the next part; the total is the sum of all parts.
@MainActor final class CountSession: ObservableObject {
    @Published var parts: [CountPart] = [] { didSet { changed() } }
    @Published var selectedID: UUID?
    @Published var autoDetect = true { didSet { changed() } }
    @Published var material: CountMaterial = .rebar { didSet { changed() } }
    @Published var customObject = "" { didSet { changed() } }
    @Published var detectedName = "" { didSet { changed() } }
    /// Диаметр, толщина, длина, цена — сохраняются вместе со счётом.
    @Published var sizes = PhotoCountRecord.Sizes() { didSet { changed() } }
    /// Запись этого счёта; nil — ещё ничего не сняли.
    @Published private(set) var recordID: UUID?
    /// Не хватило кредитов: рядом с текстом ошибки — «Пополнить».
    @Published private(set) var needsTopUp = false
    /// Не записалось на iPhone (кончилось место): счёт пока только на экране. Вернулись в приложение — пишем ещё раз.
    @Published private(set) var saveFailed = false

    private var createdAt = Date()
    private var object: UUID?
    /// Снимки, которые уже лежат на диске.
    private var stored: Set<UUID> = []
    /// Запись хотя бы раз легла на диск: пропала оттуда — её удалили.
    private var onDisk = false
    private var saving: Task<Void, Never>?
    private var loading = false
    /// Счёт удалили из списка, пока он досчитывался: ответ его не воскрешает.
    private var deleted = false
    /// Снимки, которые досчитываются в записи, пока «Новый счёт» не отменили.
    private var returning: Set<UUID> = []

    /// Счёт, с которого только что ушли («Новый счёт», удалили последний снимок): «Отменить» вернёт снимки — и запись та же.
    private struct Left {
        var record: UUID
        var createdAt: Date
        var object: UUID?
        var parts: Set<UUID>
        var counting: Set<UUID>
        var stored: Set<UUID>
        var onDisk: Bool
        var archive: [String] = []
    }
    private var left: Left?

    init() {}

    /// Открыть сохранённый счёт: метки, размеры, снимки. Ничего не стоит.
    init(_ record: PhotoCountRecord) {
        loading = true
        recordID = record.id
        createdAt = record.createdAt
        object = record.object
        autoDetect = record.autoDetect
        material = record.countMaterial
        customObject = record.customObject
        detectedName = record.detectedName
        sizes = record.sizes
        // Файл читается только при показе: десяток снимков не держит экран.
        parts = record.parts.map { CountPart($0, image: Self.photo($0, record.id)) }
        stored = Set(parts.filter { !$0.lost }.map(\.id))
        onDisk = true
        selectedID = parts.first?.id
        loading = false
        Self.register(self, record.id)
    }

    private static func photo(_ part: PhotoCountRecord.Part, _ record: UUID) -> UIImage? {
        part.photo.isEmpty ? nil : UIImage(contentsOfFile: SavedResults.file(part.photo, .count, record).path)
    }

    // MARK: Прошлые счета

    private struct Weak { weak var session: CountSession? }
    /// Счета, которые сейчас на экране или дописываются: открыли снова — та же сессия, а не вторая с прежними метками.
    private static var sessions: [UUID: Weak] = [:]
    private static var back: NSObjectProtocol?

    private static func register(_ session: CountSession, _ id: UUID) {
        sessions = sessions.filter { $0.value.session != nil }
        sessions[id] = Weak(session: session)
        if back == nil {
            back = SavedResults.whenBack { for item in Self.sessions.values where item.session?.saveFailed == true { item.session?.persist() } }
        }
    }

    /// Этот счёт сейчас открыт или досчитывается.
    static func live(_ id: UUID) -> CountSession? { sessions[id]?.session.flatMap { $0.recordID == id && !$0.deleted ? $0 : nil } }

    static func open(_ id: UUID) -> CountSession? {
        live(id) ?? SavedResults.load(PhotoCountRecord.self, id).map(CountSession.init)
    }

    /// Удалить счёт из списка: оплаченный — в «Оплаченные» вместе со снимками.
    static func delete(_ id: UUID) {
        live(id)?.deleted = true
        guard let record = SavedResults.load(PhotoCountRecord.self, id) else { return }
        SavedResults.remove(.count, id, title: archiveTitle(record))
    }

    private static func archiveTitle(_ record: PhotoCountRecord) -> String {
        [SavedResultKind.count.title.tr, record.title(.app), record.headline(.app)].joined(separator: " · ")
    }

    // MARK: Итог

    /// Запись как есть сейчас: название, масса, объём, стоимость — её методами.
    var record: PhotoCountRecord {
        PhotoCountRecord(id: recordID ?? UUID(), createdAt: createdAt, editedAt: Date(), object: object, autoDetect: autoDetect, material: material,
                         customObject: customObject, detectedName: detectedName, sizes: sizes, parts: parts.map(\.saved))
    }

    var total: Int { parts.reduce(0) { $0 + $1.points.count } }
    var countingCount: Int { parts.filter { $0.status == .counting }.count }
    /// Снимки без ответа: «Посчитать оставшиеся: 2».
    var waiting: [CountPart] { parts.filter { !$0.counted && $0.status != .counting && !$0.lost } }
    var selectedIndex: Int? { parts.firstIndex { $0.id == selectedID } ?? (parts.isEmpty ? nil : parts.count - 1) }

    /// What the AI should look for. After the first part is recognised, the next parts count the same thing.
    private var aiObject: String? {
        if autoDetect { return detectedName.isEmpty ? nil : detectedName }
        guard material == .other else { return material.aiObject }
        let clean = customObject.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "все одинаковые предметы на фото (гайки, болты, кирпичи, мешки и т.п.); каждый предмет — одна точка" : "\(clean); каждый отдельный предмет — одна точка"
    }

    /// Что выбрал считать человек — без того, что ИИ узнал сам.
    private var choice: String { autoDetect ? "" : material == .other ? "other " + customObject : material.rawValue }

    // MARK: Снимки

    func add(_ image: UIImage, store: AppStore) {
        // Счёт удалили в «Фото и файлах», а снимают дальше: новый снимок платный — счёт становится новой записью.
        if let recordID, deleted || (onDisk && !SavedResults.exists(.count, recordID)) {
            deleted = false
            self.recordID = nil
        }
        // Снимок камеры (~12 Мп, ~48 МБ в памяти) уменьшаем до 2 400 px: точки нормированы, ИИ получает 1 568 px —
        // точность та же, а 10–15 частей большой кучи больше не роняют приложение по памяти.
        var part = CountPart(image: Self.fitted(image, maxSide: 2400))
        part.choice = choice
        parts.append(part)
        selectedID = part.id
        // Снимок — на диск до запроса: приложение закроется, пока ИИ считает, — переснимать не придётся.
        persist()
        count(part.id, store: store)
    }

    /// Посчитать снимок ещё раз. Был ответ — новый платный счёт; ответа не было — повтор прежнего запроса. Попросили считать
    /// другое — прежний ответ уже не подойдёт: это новый запрос.
    func retry(_ id: UUID, store: AppStore) {
        guard let index = parts.firstIndex(where: { $0.id == id }), parts[index].status != .counting, !parts[index].lost else { return }
        var part = parts[index]
        if !part.unanswered || (part.choice != nil && part.choice != choice) { part.run += 1 }
        // Прежние метки (и поправленные руками) — до нового ответа: без связи оплаченный счёт не пропадёт.
        if part.counted { part.before = CountPart.Before(points: part.points, doubts: part.doubts, history: part.history, note: part.aiNote ?? part.note) }
        part.choice = choice
        part.status = .counting
        part.points = []
        part.doubts = []
        part.history = []
        part.note = ""
        part.aiNote = nil
        parts[index] = part
        persist()
        count(id, store: store)
    }

    /// Посчитать всё, что осталось без ответа.
    func countWaiting(store: AppStore) {
        for part in waiting { retry(part.id, store: store) }
    }

    func remove(_ id: UUID) {
        if parts.count == 1, parts[0].id == id {
            leave(delete: true)
        } else if let recordID {
            SavedResults.deleteFile(CountPart.photoName(id), .count, recordID)
            stored.remove(id)
        }
        parts.removeAll { $0.id == id }
        if selectedID == id { selectedID = parts.last?.id }
        if parts.isEmpty { detectedName = "" }
    }

    /// Новый счёт: прежний уже сохранён и остаётся в списке.
    func reset() {
        leave(delete: false)
        parts = []
        selectedID = nil
        detectedName = ""
        needsTopUp = false
    }

    nonisolated static func fitted(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    // MARK: Счёт

    private func count(_ id: UUID, store: AppStore) {
        guard let part = parts.first(where: { $0.id == id }), let recordID else { return }
        let object = aiObject, key = record.requestKey(part.saved)
        needsTopUp = false
        Task {
            do {
                let answer = try await store.countObjectsOnPhoto(part.image, object: object, requestKey: key)
                if !take(answer, for: id) { Self.deliver(answer, part: id, record: recordID) }
                Haptics.success()
            } catch {
                fail(id, error)
                Haptics.warning()
            }
        }
    }

    /// Ответ — на свой снимок. false — снимка здесь уже нет: начали новый счёт или удалили.
    private func take(_ answer: CountAnswer, for id: UUID) -> Bool {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return false }
        var part = parts[index]
        // Прежние метки остаются за «Отменить»: новый счёт бывает хуже поправленного руками.
        part.history = part.before.map { Array(($0.history + [CountPart.Marks(points: $0.points, doubts: $0.doubts)]).suffix(50)) } ?? []
        part.before = nil
        part.aiNote = nil
        part.points = answer.points
        part.doubts = answer.doubts
        part.note = answer.note
        part.status = .done
        part.counted = true
        part.unanswered = false
        withAnimation(.snappy) {
            parts[index] = part
            if autoDetect && detectedName.isEmpty {
                material = CountMaterial(rawValue: answer.kind) ?? .other
                detectedName = answer.name
                if material == .other { customObject = answer.name }
            }
        }
        persist()
        return true
    }

    /// Ответ, который пришёл мимо экрана (`SavedResults.take`). false — ключ не от этих снимков или ответ не читается.
    func take(_ answer: Data, request ref: String) -> Bool {
        let record = record
        guard let part = record.parts.first(where: { record.requestKey($0) == ref }) else { return false }
        guard part.awaits else { return true }
        guard let read = try? JSONDecoder().decode(CountAnswer.self, from: answer) else { return false }
        return take(read, for: part.id)
    }

    private func fail(_ id: UUID, _ error: Error) {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        var part = parts[index]
        // Ответ пришёл, но не читается: с тем же ключом сервер вернул бы его же.
        part.unanswered = SavedFailure.unread(error) == nil
        let why = SavedFailure(error).text
        if let before = part.before {
            part.points = before.points
            part.doubts = before.doubts
            part.history = before.history
            part.aiNote = before.note
            part.before = nil
            part.note = why
            part.status = .done
        } else {
            part.status = .failed(why)
        }
        parts[index] = part
        needsTopUp = (error as? ClaudeError)?.needsTopUp ?? false
    }

    /// Ответ пришёл, а на экране уже другой счёт: оплаченное дописываем в его запись — открытую заново или на диске.
    private static func deliver(_ answer: CountAnswer, part id: UUID, record: UUID) {
        if live(record)?.take(answer, for: id) == true { return }
        guard var saved = SavedResults.load(PhotoCountRecord.self, record), saved.parts.contains(where: { $0.id == id }) else { return }
        saved.apply(answer, to: id)
        SavedResults.save(saved)
    }

    // MARK: Правка меток

    /// Касание снимка: метку — убрать, пустое место — добавить. `radius` — в долях снимка: на увеличенном снимке меньше.
    func tap(at location: CGPoint, radius: CGFloat = 0.025) {
        guard let index = selectedIndex, parts[index].status == .done else { return }
        // Коснулись красной — это «есть».
        if let doubt = parts[index].doubts.first(where: { hypot($0.x - location.x, $0.y - location.y) < radius }) { return answer(doubt, isThere: true, in: parts[index].id) }
        var part = parts[index]
        part.remember()
        part.points = CountMarks.toggle(part.points, at: location, radius: radius)
        parts[index] = part
        Haptics.tap()
    }

    /// Место под вопросом: «есть» — в счёт, «нет» — убрать.
    func answer(_ doubt: CGPoint, isThere: Bool, in id: UUID) {
        guard let index = parts.firstIndex(where: { $0.id == id }), let at = parts[index].doubts.firstIndex(of: doubt) else { return }
        var part = parts[index]
        part.remember()
        part.doubts.remove(at: at)
        if isThere { part.points.append(doubt) }
        parts[index] = part
        Haptics.tap()
    }

    func undo() {
        guard let index = selectedIndex, let last = parts[index].history.popLast() else { return }
        parts[index].points = last.points
        parts[index].doubts = last.doubts
    }

    // MARK: Сохранение

    /// Любая правка — на диск через долю секунды: десять касаний подряд пишутся один раз.
    private func changed() {
        guard !loading, !deleted else { return }
        if recordID == nil {
            guard !parts.isEmpty else { return }
            attach()
        }
        saving?.cancel()
        // Экран могут закрыть раньше: сессия живёт, пока не запишет.
        saving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            persist()
        }
    }

    /// Первый снимок — новая запись; вернули удалённое («Отменить») — прежняя.
    private func attach() {
        let back = left.flatMap { gone in parts.contains { gone.parts.contains($0.id) } ? gone : nil }
        let id = back?.record ?? UUID()
        createdAt = back?.createdAt ?? Date()
        object = back == nil ? DataLedger.currentProject : back?.object
        stored = back?.stored ?? []
        onDisk = back?.onDisk ?? false
        returning = back?.counting ?? []
        left = nil
        recordID = id
        Self.register(self, id)
        // Удалённое возвращается из «Оплаченных»: сначала записать, потом убрать оттуда.
        guard let archive = back?.archive, !archive.isEmpty else { return }
        persist()
        if !saveFailed { archive.forEach(PaidArchive.delete) }
    }

    private func leave(delete: Bool) {
        guard let recordID else { return }
        persist()
        let before = record
        var gone = Left(record: recordID, createdAt: createdAt, object: object, parts: Set(parts.map(\.id)),
                        counting: Set(parts.filter { $0.status == .counting }.map(\.id)), stored: stored, onDisk: onDisk)
        if delete {
            gone.archive = SavedResults.remove(.count, recordID, title: Self.archiveTitle(before)).archiveIDs
            // Вернут — всё пишется заново.
            gone.counting = []
            gone.stored = []
            gone.onDisk = false
        }
        left = gone
        self.recordID = nil
    }

    private func persist() {
        saving?.cancel()
        saving = nil
        guard let recordID, !parts.isEmpty, !deleted else { return }
        // Запись успели удалить (вместе с объектом) — не возвращаем её; счёт остаётся на экране.
        guard !onDisk || SavedResults.exists(.count, recordID) else { return }
        if !returning.isEmpty { bringBack(recordID) }
        saveFailed = !SavedResults.save(record)
        guard !saveFailed else { return }
        onDisk = true
        for part in parts where !part.lost && !stored.contains(part.id) { store(part, recordID) }
    }

    /// Снимок — на диск, не на главном потоке. Не поместился — попробуем со следующим сохранением.
    private func store(_ part: CountPart, _ record: UUID) {
        stored.insert(part.id)
        let image = part.image, name = CountPart.photoName(part.id)
        Task { [weak self] in
            let written = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard let data = image.jpegData(compressionQuality: 0.85), SavedResults.exists(.count, record) else { return false }
                return SavedResults.write(data, name: name, .count, record)
            }.value
            guard !written, let self, self.recordID == record else { return }
            self.stored.remove(part.id)
            if SavedResults.exists(.count, record) { self.saveFailed = true }
        }
    }

    /// «Новый счёт» отменили, а часть снимков досчитывалась уже без экрана: они и их ответы — тоже здесь.
    private func bringBack(_ record: UUID) {
        let saved = SavedResults.load(PhotoCountRecord.self, record)?.parts ?? []
        let missing = saved.filter { part in returning.contains(part.id) && !parts.contains { $0.id == part.id } }
        returning = []
        guard !missing.isEmpty else { return }
        parts += missing.map { CountPart($0, image: Self.photo($0, record)) }
        stored.formUnion(missing.map(\.id))
    }
}
