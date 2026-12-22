import SwiftUI
import UIKit

// MARK: - Счёт по фото: съёмка по частям, платный счёт каждого снимка и правки касанием. Всё сохраняется само: снимок —
// сразу, ответ — как только пришёл, правка меток и размеров — через долю секунды. Экран закрыли посреди счёта — ответ
// всё равно допишется; открыли снова — тот же счёт. Правила и формат — Core/PhotoCount.swift.

struct CountPart: Identifiable {
    enum Status: Equatable { case counting, done, failed(String) }
    let id: UUID
    let image: UIImage
    var points: [CGPoint] = []
    var history: [[CGPoint]] = []
    var status: Status = .counting
    var note = ""
    /// Ответ на этот снимок уже был.
    var counted = false
    /// Который раз считаем (ключ платного запроса — `PhotoCountRecord.requestKey`).
    var run = 0
    /// Последний запрос остался без ответа: повтор — с тем же ключом, второй раз сервер не спишет.
    var unanswered = false
    /// «Заново»: прежние метки, пока не пришёл новый ответ.
    var kept: [CGPoint]?

    init(id: UUID = UUID(), image: UIImage) {
        self.id = id
        self.image = image
    }

    /// Снимок сохранённого счёта; непосчитанный ждёт кнопки «Заново».
    init(_ saved: PhotoCountRecord.Part, image: UIImage) {
        self.init(id: saved.id, image: image)
        points = CountMarks.unpack(saved.marks)
        note = saved.note
        counted = saved.counted
        run = saved.run
        unanswered = !saved.counted
        status = saved.counted ? .done : .failed("Этот снимок ещё не посчитан.".tr)
    }

    var saved: PhotoCountRecord.Part {
        PhotoCountRecord.Part(id: id, photo: Self.photoName(id), marks: CountMarks.pack(kept ?? points), counted: counted, note: note, run: run)
    }

    static func photoName(_ id: UUID) -> String { id.uuidString + ".jpg" }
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
    /// Не записалось на iPhone (кончилось место): счёт пока только на экране.
    @Published private(set) var saveFailed = false

    private var createdAt = Date()
    private var object: UUID?
    /// Снимки, которые уже лежат на диске.
    private var stored: Set<UUID> = []
    private var saving: Task<Void, Never>?
    private var loading = false
    /// Счёт удалили из списка, пока он досчитывался: ответ его не воскрешает.
    private var deleted = false

    /// Счёт, с которого только что ушли («Новый счёт», удалили последний снимок): «Отменить» вернёт снимки — и запись та же.
    private struct Left {
        var record: UUID
        var createdAt: Date
        var object: UUID?
        var parts: Set<UUID>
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
        parts = record.parts.map { part in
            let image = part.photo.isEmpty ? nil : UIImage(contentsOfFile: SavedResults.file(part.photo, .count, record.id).path)
            if image != nil { stored.insert(part.id) }
            return CountPart(part, image: image ?? Self.blank)
        }
        selectedID = parts.first?.id
        loading = false
    }

    // MARK: Прошлые счета

    /// Счета, которые ещё считаются: экран закрыли и открыли снова — та же сессия, а не второй платный счёт.
    private static var working: [UUID: CountSession] = [:]

    static func open(_ id: UUID) -> CountSession? {
        working[id] ?? SavedResults.load(PhotoCountRecord.self, id).map(CountSession.init)
    }

    /// Удалить счёт из списка: оплаченный — в «Оплаченные» вместе со снимками.
    static func delete(_ id: UUID) {
        working[id]?.deleted = true
        working[id] = nil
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
    /// Снимки без ответа: «Посчитать ещё 2 снимка».
    var waiting: [CountPart] { parts.filter { !$0.counted && $0.status != .counting } }
    var selectedIndex: Int? { parts.firstIndex { $0.id == selectedID } ?? (parts.isEmpty ? nil : parts.count - 1) }

    /// What the AI should look for. After the first part is recognised, the next parts count the same thing.
    private var aiObject: String? {
        if autoDetect { return detectedName.isEmpty ? nil : detectedName }
        guard material == .other else { return material.aiObject }
        let clean = customObject.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "все одинаковые предметы на фото (гайки, болты, кирпичи, мешки и т.п.); каждый предмет — одна точка" : "\(clean); каждый отдельный предмет — одна точка"
    }

    // MARK: Снимки

    func add(_ image: UIImage, store: AppStore) {
        // Снимок камеры (~12 Мп, ~48 МБ в памяти) уменьшаем до 2 400 px: точки нормированы, ИИ получает 1 568 px —
        // точность та же, а 10–15 частей большой кучи больше не роняют приложение по памяти.
        let part = CountPart(image: Self.fitted(image, maxSide: 2400))
        parts.append(part)
        selectedID = part.id
        // Снимок — на диск до запроса: приложение закроется, пока ИИ считает, — переснимать не придётся.
        persist()
        count(part.id, store: store)
    }

    /// Посчитать снимок ещё раз. Был ответ — новый платный счёт; ответа не было — повтор прежнего запроса.
    func retry(_ id: UUID, store: AppStore) {
        guard let index = parts.firstIndex(where: { $0.id == id }), parts[index].status != .counting else { return }
        var part = parts[index]
        if part.counted {
            // Прежние метки (и поправленные руками) — до нового ответа: без связи оплаченный счёт не пропадёт.
            part.kept = part.points
            if !part.unanswered { part.run += 1 }
        }
        part.status = .counting
        part.points = []
        part.history = []
        parts[index] = part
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

    /// Снимок стёрся, а метки остались: серый лист вместо фото, счёт на месте.
    private static let blank: UIImage = {
        let size = CGSize(width: 400, height: 300)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGray5.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }()

    // MARK: Счёт

    private func count(_ id: UUID, store: AppStore) {
        guard let part = parts.first(where: { $0.id == id }), let recordID else { return }
        let object = aiObject, key = record.requestKey(part.saved)
        needsTopUp = false
        Self.working[recordID] = self
        Task {
            do {
                let result = try await store.countObjectsOnPhoto(part.image, object: object, requestKey: key)
                if let index = parts.firstIndex(where: { $0.id == id }) {
                    withAnimation(.snappy) {
                        parts[index].points = result.points
                        parts[index].note = result.note
                        parts[index].status = .done
                        parts[index].counted = true
                        parts[index].unanswered = false
                        parts[index].kept = nil
                        if autoDetect && detectedName.isEmpty {
                            material = CountMaterial(rawValue: result.kind) ?? .other
                            detectedName = result.name
                            if material == .other { customObject = result.name }
                        }
                    }
                    persist()
                } else {
                    Self.deliver(result, part: id, record: recordID)
                }
                Haptics.success()
            } catch {
                if let index = parts.firstIndex(where: { $0.id == id }) {
                    parts[index].unanswered = true
                    if let kept = parts[index].kept {
                        parts[index].points = kept
                        parts[index].kept = nil
                        parts[index].note = error.localizedDescription
                        parts[index].status = .done
                    } else {
                        parts[index].status = .failed(error.localizedDescription)
                    }
                    needsTopUp = (error as? ClaudeError)?.needsTopUp ?? false
                }
                Haptics.warning()
            }
            if Self.working[recordID] === self, countingCount == 0 { Self.working[recordID] = nil }
        }
    }

    /// Ответ пришёл, а на экране уже другой счёт: оплаченное дописываем в запись на диске.
    private static func deliver(_ result: (points: [CGPoint], note: String, kind: String, name: String), part id: UUID, record: UUID) {
        guard var saved = SavedResults.load(PhotoCountRecord.self, record), let index = saved.parts.firstIndex(where: { $0.id == id }) else { return }
        saved.parts[index].marks = CountMarks.pack(result.points)
        saved.parts[index].counted = true
        saved.parts[index].note = result.note
        if saved.autoDetect, saved.detectedName.isEmpty {
            saved.material = (CountMaterial(rawValue: result.kind) ?? .other).rawValue
            saved.detectedName = result.name
        }
        SavedResults.save(saved)
    }

    // MARK: Правка меток

    /// Касание снимка: метку — убрать, пустое место — добавить. `radius` — в долях снимка: на увеличенном снимке меньше.
    func tap(at location: CGPoint, radius: CGFloat = 0.025) {
        guard let index = selectedIndex, parts[index].status == .done else { return }
        var part = parts[index]
        part.history.append(part.points)
        if part.history.count > 50 { part.history.removeFirst() }
        part.points = CountMarks.toggle(part.points, at: location, radius: radius)
        parts[index] = part
        Haptics.tap()
    }

    func undo() {
        guard let index = selectedIndex, let last = parts[index].history.popLast() else { return }
        parts[index].points = last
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
        if let left, parts.contains(where: { left.parts.contains($0.id) }) {
            recordID = left.record
            createdAt = left.createdAt
            object = left.object
            if !left.archive.isEmpty {
                for id in left.archive { PaidArchive.delete(id) }
                stored = []
            }
        } else {
            recordID = UUID()
            createdAt = Date()
            object = DataLedger.currentProject
            stored = []
        }
        left = nil
    }

    private func leave(delete: Bool) {
        guard let recordID else { return }
        persist()
        let before = record
        var gone = Left(record: recordID, createdAt: createdAt, object: object, parts: Set(parts.map(\.id)))
        if delete { gone.archive = SavedResults.remove(.count, recordID, title: Self.archiveTitle(before)).archiveIDs }
        Self.working[recordID] = nil
        left = gone
        self.recordID = nil
    }

    private func persist() {
        saving?.cancel()
        saving = nil
        guard let recordID, !parts.isEmpty, !deleted else { return }
        // Запись успели удалить (вместе с объектом) — не возвращаем её; счёт остаётся на экране.
        guard stored.isEmpty || SavedResults.exists(.count, recordID) else { return }
        saveFailed = !SavedResults.save(record)
        for part in parts where !stored.contains(part.id) {
            stored.insert(part.id)
            let image = part.image, name = CountPart.photoName(part.id)
            Task.detached(priority: .userInitiated) {
                guard let data = image.jpegData(compressionQuality: 0.85), SavedResults.exists(.count, recordID) else { return }
                SavedResults.write(data, name: name, .count, recordID)
            }
        }
    }
}
