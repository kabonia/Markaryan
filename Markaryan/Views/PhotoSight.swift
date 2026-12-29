import SwiftUI
import UIKit
import Vision

// MARK: - Что на фото: телефон смотрит сам
// Чтобы найти снимок словами, подписывать его не нужно: предметы и надписи iPhone узнаёт на месте, без сети и кредитов, один раз на
// фото. Не нашлось — можно попросить Нику посмотреть самой: один лист пронумерованных снимков, цена на кнопке. Правила поиска —
// Core/PhotoFinder.swift, экран — «Фото и файлы».

/// «Покажи трубы до штукатурки»: Ника ставит просьбу сюда, «Фото и файлы» забирают её при открытии.
@MainActor final class PhotoSearchDesk: ObservableObject {
    static let shared = PhotoSearchDesk()
    @Published var wanted: String?
    /// С какой полки открыть «Фото и файлы»: просят снять скрытые работы — сразу она.
    var shelf: FileShelf?
    func ask(_ query: String) { wanted = query }
}

/// Узнанное на снимках открытого объекта. Кэш — Caches/PhotoSight.json: стёрт — посчитается заново.
@MainActor final class PhotoSight: ObservableObject {
    static let shared = PhotoSight()

    struct Seen: Codable, Equatable { var labels: [String]; var text: String }

    @Published private(set) var seen: [UUID: Seen]
    /// Сколько снимков ещё не смотрели; 0 — все.
    @Published private(set) var left = 0
    private var work: Task<Void, Never>?
    private static var file: URL { UserDataPaths.caches.appendingPathComponent("PhotoSight.json") }

    private init() { seen = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([UUID: Seen].self, from: $0) } ?? [:] }

    /// Посмотреть новые снимки: по одному, не торопясь; экран закрыли — досмотрит в следующий раз.
    func look(_ store: AppStore) {
        guard work == nil else { return }
        let fresh = store.projectPhotos.filter { seen[$0.id] == nil }.sorted { $0.date > $1.date }
        left = fresh.count
        guard !fresh.isEmpty else { return }
        let files = fresh.compactMap { photo in store.projectPhotoURL(photo).map { (photo.id, $0) } }
        work = Task {
            for (index, item) in files.enumerated() {
                guard !Task.isCancelled else { break }
                let url = item.1
                let found = await Task.detached(priority: .utility) { Self.read(url) }.value
                // Файла нет (снимок на другом iPhone) — запоминаем пусто, чтобы не читать каждый раз.
                seen[item.0] = found ?? Seen(labels: [], text: "")
                left = files.count - index - 1
                if index % 20 == 19 { save() }
            }
            save()
            left = 0
            work = nil
        }
    }

    func stop() { work?.cancel(); work = nil }

    private func save() {
        guard let data = try? JSONEncoder().encode(seen) else { return }
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    nonisolated private static func read(_ url: URL) -> Seen? {
        guard let data = try? Data(contentsOf: url), let image = PhotoQuality.downsample(data, maxPixel: 1400), let picture = image.cgImage else { return nil }
        let labels = VNClassifyImageRequest(), words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.recognitionLanguages = ["ru-RU", "en-US"]
        let handler = VNImageRequestHandler(cgImage: picture, options: [:])
        guard (try? handler.perform([labels, words])) != nil else { return nil }
        // Точность важнее полноты: лишнее имя на снимке испортило бы поиск.
        let sure = (labels.results ?? []).filter { $0.confidence > 0.25 }.prefix(12).map(\.identifier)
        let lines = (words.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.4 }.map(\.string)
        return Seen(labels: Array(sure), text: String(lines.joined(separator: " ").prefix(400)))
    }

    // MARK: Найти

    func find(_ query: String, store: AppStore) -> [UUID] {
        let rooms = Dictionary(store.floorPlans.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first })
        let jobs = store.objectWorks.schedule.filter { $0.kind == .work }.map { PhotoFinder.Job(title: $0.title, place: $0.place, start: $0.start, end: $0.end) }
        let cards = store.projectPhotos.map { photo -> PhotoFinder.Card in
            let known = seen[photo.id]
            return PhotoFinder.Card(id: photo.id, caption: photo.caption, room: photo.roomID.flatMap { rooms[$0] } ?? "", hidden: photo.hidden == true, date: photo.date,
                                    labels: known?.labels ?? [], text: known?.text ?? "")
        }
        return PhotoFinder.find(PhotoFinder.wish(query, rooms: Array(rooms.values), jobs: jobs), in: cards, jobs: jobs)
    }

    // MARK: Ника посмотрит сама

    static let sheetLimit = 20

    /// Лист до двадцати снимков с номерами: один вопрос на все вместо двадцати.
    static func sheet(_ files: [URL]) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<UIImage>? in
            let pictures = files.prefix(sheetLimit).compactMap { url -> UIImage? in (try? Data(contentsOf: url)).flatMap { PhotoQuality.downsample($0, maxPixel: 520) } }
            guard !pictures.isEmpty else { return nil }
            let columns = 4, side: CGFloat = 390, rows = (pictures.count + columns - 1) / columns
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: CGSize(width: side * CGFloat(columns), height: side * CGFloat(rows)), format: format).image { context in
                UIColor.black.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side * CGFloat(columns), height: side * CGFloat(rows)))
                for (index, picture) in pictures.enumerated() {
                    let cell = CGRect(x: CGFloat(index % columns) * side, y: CGFloat(index / columns) * side, width: side, height: side).insetBy(dx: 4, dy: 4)
                    let scale = min(cell.width / max(picture.size.width, 1), cell.height / max(picture.size.height, 1))
                    let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
                    picture.draw(in: CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height))
                    let plate = CGRect(x: cell.minX, y: cell.minY, width: 74, height: 60)
                    UIColor.white.setFill()
                    context.fill(plate)
                    let text = NSAttributedString(string: "\(index + 1)", attributes: [.font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.black])
                    text.draw(at: CGPoint(x: plate.minX + 8, y: plate.minY + 3))
                }
            }
            return HouseBuildBox(value: image)
        }.value?.value
    }
}

/// «Пусть посмотрит Ника · 3 кредита»: когда по словам и узнанному ничего не нашлось. Цена, повтор и возврат кредитов — у `AIGateBox`.
@MainActor final class PhotoAsk: ObservableObject {
    /// На какой вопрос этот ответ; снимков нет — пустой список.
    @Published private(set) var answer: (query: String, photos: [UUID])?

    func ask(_ query: String, photos: [ProjectPhoto], store: AppStore) async throws {
        let list = Array(photos.compactMap { photo in store.projectPhotoURL(photo).map { (photo.id, $0) } }.prefix(PhotoSight.sheetLimit))
        guard await AIConsent.require(.photo) else { throw AIConsentDeclined() }
        guard let sheet = await PhotoSight.sheet(list.map(\.1)) else { throw ClaudeError.api("Снимков на этом iPhone нет".tr) }
        // Подсказка не для глаз: всегда по‑русски, ответ — только номера.
        let question = "На листе пронумерованные снимки ремонта, номер — в углу каждого. На каких снимках видно: «\(query.prefix(200))»? Ответь только номерами через запятую. Не видно ни на одном — ответь 0."
        guard let stream = store.streamAssistant(question: question, context: .general, history: [], image: sheet) else { throw ClaudeError.api("Сервер не ответил.") }
        var text = ""
        for try await chunk in stream { text += chunk }
        answer = (query, PhotoFinder.numbers(text, count: list.count).map { list[$0].0 })
    }
}

/// Поле «Что на фото?» с микрофоном: сказали — и сразу видно найденное.
struct PhotoSearchField: View {
    @Binding var search: String
    @StateObject private var ear = VoiceCommandRecognizer()
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            field
            if let problem = ear.problem { Text(verbatim: problem).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .onChange(of: ear.text) { _, heard in if ear.listening { search = heard } }
        .onDisappear { ear.stop() }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(ear.listening ? "Говорите…" : "Что на фото? «Трубы в ванной»", text: $search).font(.body).submitLabel(.search).focused($typing)
            if search.isEmpty || ear.listening { mic } else {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                    .accessibilityLabel(Text("Стереть"))
            }
        }
        .padding(.leading, 14).frame(minHeight: 48).fieldSurface(14)
    }

    private var mic: some View {
        Button {
            Haptics.tap()
            typing = false
            if ear.listening { ear.stop() } else { Task { await ear.start() } }
        } label: {
            Image(systemName: ear.listening ? "stop.fill" : "mic.fill").font(.headline).foregroundStyle(ear.listening ? Theme.danger : Theme.accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(ear.listening ? "Закончить" : "Сказать, что ищете"))
    }
}
