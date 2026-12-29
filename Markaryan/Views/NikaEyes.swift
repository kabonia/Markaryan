import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - Глаза Ники
// Человек что‑то загрузил — файл или фото, на любом экране — Ника видит это сразу: с содержимым, а не только с именем. С каждой
// просьбой ей уходит и то, что написано на экране; просят посмотреть — ещё и картинка. Слова и пределы — Core/NikaSight.swift.
// Ничего не хранится: загруженное помнится, пока открыто приложение, и уходит только вместе с просьбой человека.

@MainActor final class NikaEyes: ObservableObject {
    static let shared = NikaEyes()

    struct Seen: Identifiable {
        /// Один документ — одна запись, как бы часто его ни меняли.
        var id: UUID
        /// Экран, на котором загрузили; `visit` — он же, пока его не закрыли, `object` — открытый тогда объект.
        var screen: String
        var visit: UUID?
        var object: UUID?
        var item: NikaSight.Item
        var picture: UIImage?
        var at: Date
    }

    @Published private(set) var seen: [Seen] = []
    /// Сколько помним загруженное после ухода с его экрана: «а что было в том файле?».
    private static let remembers: TimeInterval = 600
    /// Помним двенадцать, а картинки держим у трёх последних: остальное — словами.
    private static let limit = 12, pictures = 3

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NikaEyes.shared.dropPictures(after: 0) }
        }
    }

    // MARK: Загрузили

    /// Файл: `text` — что в нём написано, `note` — коротко («таблица Excel, строк 84»).
    func saw(file name: String, note: String = "", text: String, picture: UIImage? = nil, id: UUID = UUID(), screen: String? = nil) {
        put(NikaSight.Item(name: name, isPhoto: false, note: note, text: text), picture: picture, id: id, screen: screen)
    }

    /// Фото: надписи на нём читаем сразу, на телефоне. С камеры снимок полный — помним уменьшенный.
    func saw(photo: UIImage, name: String = "", id: UUID = UUID(), screen: String? = nil) {
        let title = name.isEmpty ? "Фото".tr + " \(here.filter { $0.item.isPhoto }.count + 1)" : name
        put(NikaSight.Item(name: title, isPhoto: true), picture: nil, id: id, screen: screen)
        let box = HouseBuildBox(value: photo)
        Task {
            let small = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: NikaPhotos.fitted(box.value)) }.value
            if let index = seen.firstIndex(where: { $0.id == id }) { seen[index].picture = small.value }
            dropPictures(after: Self.pictures)
            let words = await Task.detached(priority: .utility) { NikaReading.lines(small.value) }.value
            guard !words.isEmpty, let index = seen.firstIndex(where: { $0.id == id }) else { return }
            seen[index].item.text = words.joined(separator: "\n")
        }
    }

    /// Файл, который выбрали в «Файлах»: PDF, Excel, Word, текст или картинка — читаем здесь же, на телефоне.
    func saw(_ url: URL) {
        Task {
            guard let found = await Task.detached(priority: .utility, operation: { FileWords.read(url).map { HouseBuildBox(value: $0) } }).value?.value else { return }
            if found.isPhoto, let picture = found.picture { saw(photo: picture, name: url.lastPathComponent) } else {
                saw(file: url.lastPathComponent, note: found.note, text: found.text, picture: found.picture)
            }
        }
    }

    /// Документ убрали с экрана.
    func forget(_ id: UUID) { seen.removeAll { $0.id == id } }

    private func put(_ item: NikaSight.Item, picture: UIImage?, id: UUID, screen: String?) {
        let helper = HelperCenter.shared
        seen.removeAll { $0.id == id }
        seen.insert(Seen(id: id, screen: screen ?? helper.screen, visit: helper.screenVisit, object: helper.store?.activeProjectID, item: item, picture: picture, at: Date()), at: 0)
        if seen.count > Self.limit { seen.removeLast(seen.count - Self.limit) }
        dropPictures(after: Self.pictures)
    }

    private func dropPictures(after count: Int) {
        for index in seen.indices.dropFirst(count) where seen[index].picture != nil { seen[index].picture = nil }
    }

    /// Загруженное на этом экране, свежее — первым. «Кухня» есть и на даче: после ухода с экрана — только своего объекта и недолго.
    var here: [Seen] { seen.filter(isHere) }

    private func isHere(_ item: Seen) -> Bool {
        let helper = HelperCenter.shared
        return item.visit != nil && item.visit == helper.screenVisit || item.screen == helper.screen && isFresh(item)
    }
    private func isFresh(_ item: Seen) -> Bool { item.object == HelperCenter.shared.store?.activeProjectID && Date().timeIntervalSince(item.at) < Self.remembers }

    /// Для просьбы: сначала этот экран, потом недавнее с других.
    private var current: [Seen] { here + seen.filter { !isHere($0) && isFresh($0) }.prefix(3) }

    var hasPicture: Bool { here.contains { $0.picture != nil } }

    // MARK: С просьбой

    /// Экран прочитан заранее, пока человек ещё говорит: ответ этого не ждёт.
    private var reading: (at: Date, screen: String, work: Task<[String], Never>)?

    /// Прочитать надписи экрана (0,2–0,4 с, не на главном потоке).
    func look() {
        let screen = HelperCenter.shared.screen
        if let reading, reading.screen == screen, Date().timeIntervalSince(reading.at) < 8 { return }
        reading = nil
        guard allowed.words, let shot = Self.screenshot(scale: 2) else { return }
        let box = HouseBuildBox(value: shot)
        reading = (Date(), screen, Task.detached(priority: .userInitiated) { NikaReading.lines(box.value) })
    }

    /// Что можно взять с открытого экрана. Реквизиты и свой аккаунт — ничего; люди, дневник и паспорт объекта — только словами и если
    /// их не скрыли в «Что видит». Снимок экрана целиком — когда не скрыто ничего.
    private var allowed: (words: Bool, picture: Bool) {
        let access = AssistantMemory.shared.access
        switch NikaDoor.shared.here {
        case .account?, .profileFace?, .requisites?: return (false, false)
        case .team?, .contact?, .invite?, .crewLink?, .whoSees?, .sendTo?, .passport?, .diary?: return (access.team, false)
        case .files?, .file?: return (access.photos, access == AssistantAccess())
        default: return (true, access == AssistantAccess())
        }
    }

    /// Люди объекта и записной книжки: вместо имени — роль. Магазины — не люди.
    private var people: [NikaSight.Person] {
        guard let store = HelperCenter.shared.store else { return [] }
        let known = store.projectTeam.map { ($0.name, $0.role) } + ContactsBook.shared.contacts.map { ($0.name, $0.role.rawValue) }
        return known.filter { !["store", "supplier", "management"].contains($0.1) }.map { NikaSight.Person(name: $0.0, role: (ContactRole(rawValue: $0.1)?.title ?? $0.1).tr.lowercased()) }
    }

    /// Что она видит сейчас: слова и, если просят посмотреть или только что загрузили фото, — картинка (JPEG).
    func sight(for phrase: String, access: AssistantAccess) async -> (words: String, picture: Data?) {
        look()
        var lines: [String] = []
        if let work = reading?.work { lines = await Self.soon(work) }
        // Скрытое в «Что видит Ника» не уходит и отсюда, а личное — никогда.
        let clean = NikaSight.covered(NikaSight.tidy(lines), people: people, address: HelperCenter.shared.store?.passport.address ?? "")
        let shown = access.screenDetails(id: AssistantScreens.shared.top?.id, details: clean.joined(separator: "\n"))
        let items = current.filter { access.photos || !$0.item.isPhoto }
        let words = NikaSight.report(items: items.map(\.item), task: AITaskDesk.shared.sight, screen: shown.isEmpty ? [] : shown.components(separatedBy: "\n"))
        return (words, access.photos ? await picture(phrase, items: items) : nil)
    }

    /// Чтение затянулось — просьба не ждёт: уйдёт без надписей.
    private static func soon(_ work: Task<[String], Never>) async -> [String] {
        let race = AsyncStream<[String]> { out in
            Task { out.yield(await work.value); out.finish() }
            Task { try? await Task.sleep(for: .milliseconds(900)); out.finish() }
        }
        for await lines in race { return lines }
        return []
    }

    private func picture(_ phrase: String, items: [Seen]) async -> Data? {
        let asked = NikaSight.asksToLook(phrase)
        let uploaded = items.first { $0.picture != nil && isHere($0) }
        // Фото на этом экране — предмет разговора: уходит и без «посмотри», но свежее. Экран целиком — только когда просят.
        if let uploaded, let image = uploaded.picture, asked || (uploaded.item.isPhoto && Date().timeIntervalSince(uploaded.at) < Self.remembers) {
            return await Self.jpeg(image)
        }
        guard asked, allowed.picture, let shot = Self.screenshot(scale: 1.6) else { return nil }
        return await Self.jpeg(shot)
    }

    private static func jpeg(_ image: UIImage) async -> Data? {
        let box = HouseBuildBox(value: image)
        return await Task.detached(priority: .userInitiated) {
            let small = CountSession.fitted(box.value, maxSide: 1100)
            // Предел сервера — 700 000 знаков base64.
            for quality in [0.7, 0.5, 0.3] { if let data = small.jpegData(compressionQuality: quality), data.count < 480_000 { return data } }
            return nil
        }.value
    }

    /// Экран приложения без самой Ники: её окно — отдельное.
    private static func screenshot(scale: CGFloat) -> UIImage? {
        guard UIApplication.shared.applicationState == .active, let window = AssistantOverlay.shared.appTopController()?.view.window, window.bounds.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
    }
}

// MARK: - Что в файле

/// Содержимое файла словами: то, что прочитал бы человек, открыв его.
struct FileWords {
    var note = ""
    var text = ""
    var picture: UIImage?
    var isPhoto = false

    /// nil — формат, который телефон не читает.
    static func read(_ url: URL) -> FileWords? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased(), type = UTType(filenameExtension: ext)
        if type?.conforms(to: .image) == true {
            guard let data = try? Data(contentsOf: url), let image = PhotoQuality.downsample(data, maxPixel: 1800) ?? UIImage(data: data) else { return nil }
            return FileWords(picture: image, isPhoto: true)
        }
        if ext == "pdf" {
            guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
            var text = ""
            for index in 0..<min(document.pageCount, 40) where text.count < 40_000 { text += (document.page(at: index)?.string ?? "") + "\n" }
            let picture = document.page(at: 0)?.thumbnail(of: CGSize(width: 1100, height: 1100), for: .mediaBox)
            return FileWords(note: String(format: "Листов: %lld".tr, document.pageCount), text: text, picture: picture)
        }
        guard let data = try? Data(contentsOf: url), data.count < 25_000_000, let text = words(data, ext: ext), !text.isEmpty else { return nil }
        return FileWords(note: note(text, ext: ext), text: text)
    }

    /// Текст из таблицы, документа Word или простого файла; nil — не прочиталось.
    static func words(_ data: Data, ext: String) -> String? {
        switch ext {
        case "xlsx", "xlsm": return try? SheetText.xlsx(data)
        case "docx": return try? SheetText.docx(data)
        case "rtf": return (try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string
        case "txt", "csv", "tsv", "md", "json", "xml": return SheetText.text(data)
        default: return nil
        }
    }

    /// «таблица Excel, строк с числами: 84».
    static func note(_ text: String, ext: String) -> String {
        let rows = SheetText.rows(text)
        let kind = ["xlsx", "xlsm"].contains(ext) ? "таблица Excel".tr : ext == "docx" ? "документ Word".tr : "текст".tr
        return rows > 0 ? kind + ", " + String(format: "строк с числами: %lld".tr, rows) : kind
    }
}

extension PhotosPickerItem {
    /// Фото из галереи — и Нике тоже: она видит его сразу, как оно открылось.
    func seenByNika() async -> Data? {
        guard let data = try? await loadTransferable(type: Data.self) else { return nil }
        // Экран фото не ждёт: Нике — уменьшенное, в стороне.
        Task.detached(priority: .utility) {
            let small = HouseBuildBox(value: PhotoQuality.downsample(data, maxPixel: 1800))
            if let image = small.value { await NikaEyes.shared.saw(photo: image) }
        }
        return data
    }
}

// MARK: - Надписи на картинке

enum NikaReading {
    /// Строки сверху вниз; пусто — надписей нет или не прочиталось. Работает на телефоне, без сети.
    static func lines(_ image: UIImage) -> [String] {
        guard let picture = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Первым — язык приложения: китайский рядом с русским иначе читается с ошибками.
        request.recognitionLanguages = AppLanguage.code.hasPrefix("zh") ? ["zh-Hans", "en-US", "ru-RU"] : ["ru-RU", "en-US", "es-ES", "zh-Hans"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: picture, orientation: CGImagePropertyOrientation(image.imageOrientation), options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        let found = (request.results ?? []).compactMap { item -> (box: CGRect, text: String)? in
            guard let best = item.topCandidates(1).first, best.confidence > 0.3 else { return nil }
            return (item.boundingBox, best.string)
        }
        // Начало координат — внизу; строки одной высоты — слева направо.
        let sorted = found.sorted { a, b in abs(a.box.midY - b.box.midY) > 0.008 ? a.box.midY > b.box.midY : a.box.minX < b.box.minX }
        return sorted.map(\.text)
    }
}
