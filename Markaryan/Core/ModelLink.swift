import Foundation

// MARK: - «3D‑модель ссылкой»: что уходит, в каком порядке и что говорить человеку
//
// По ссылке модель вертится в любом браузере: для этого рядом с USDZ (iPhone, iPad) уходит GLB (все остальные) и снимок —
// его видно сразу и в мессенджере. Прежний сервер GLB не берёт: ссылка всё равно работает, а сказать надо честно — на Android
// и компьютере откроется снимок и файл. Связь оборвалась на полпути — досылаем только то, чего не хватает: ссылка одна.
// Чистая логика без iOS (Tests/ModelLink); сеть и сборка файлов — ModelShare.swift, окно — Views/ModelLinkSheet.swift.

/// Что за модель: от этого слова на странице («Поставить в комнате», «потолок») и размер в комнате получателя.
enum ModelLinkKind: String { case room, home, house, item }

/// Файлы, готовые к отправке. Нет `glb` — собрать не вышло, ссылка останется для iPhone и iPad.
struct ModelLinkFiles: Equatable, Sendable {
    struct File: Equatable, Sendable {
        let url: URL
        let bytes: Int
    }
    var usdz: File
    var glb: File?
    /// Снимок, JPEG.
    var poster: Data?
}

/// Ссылка, которую сделал сервер.
struct ModelLinkMade: Equatable, Sendable {
    let id: String
    let url: URL
    /// Метка: по ней ссылку закрывают раньше срока. Прежний сервер её не присылает.
    var key: String?
    let until: Date
    var takesGLB = false

    init?(_ data: Data, host: URL, now: Date = Date()) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = json["id"] as? String, !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let raw = json["url"] as? String else { return nil }
        var root = host.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        guard let url = URL(string: raw.hasPrefix("http") ? raw : root + raw) else { return nil }
        self.id = id
        self.url = url
        key = json["key"] as? String
        takesGLB = (json["accepts"] as? [String])?.contains("glb") == true
        let days = max(1, json["days"] as? Int ?? ModelLink.days)
        until = (json["until"] as? String).flatMap(ModelLink.date) ?? now.addingTimeInterval(Double(days) * 86_400)
    }
}

/// У кого модель повернётся.
enum ModelLinkReach: Equatable, Sendable {
    /// Любой телефон, планшет и компьютер.
    case everyone
    /// iPhone и iPad; у остальных — снимок и файл.
    case apple(Why)

    enum Why: Equatable, Sendable {
        /// Прежний сервер берёт только USDZ, либо GLB не приняли.
        case server
        /// Для браузера модель слишком тяжёлая.
        case heavy
        /// GLB не собрался или его решили не досылать.
        case missing
    }

    /// Что сказать под готовой ссылкой.
    var text: String {
        switch self {
        case .everyone: return "Модель откроется в браузере на любом телефоне и компьютере. Её можно крутить пальцем или мышью."
        case .apple(.heavy): return "Модель большая: крутить её можно на iPhone и iPad. На Android и компьютере откроется снимок, а файл можно скачать."
        case .apple: return "Крутить модель можно на iPhone и iPad. На Android и компьютере откроется снимок, а файл можно скачать."
        }
    }
}

enum ModelLinkFailure: LocalizedError, Equatable {
    /// Связь пропала; `made` — ссылка уже есть, не дошла только модель для Android и компьютера.
    case offline(made: Bool)
    case heavy
    /// Пока досылали, ссылку закрыли.
    case closed
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .offline(made: false): return "Нет связи. Проверьте интернет и нажмите «Повторить».".tr
        case .offline(made: true): return "Связь прервалась. Ссылка уже есть, но на Android и компьютере модель пока не повернуть.".tr
        case .heavy: return "Модель больше 80 МБ — отправьте файлом.".tr
        case .closed: return "Эту ссылку уже закрыли. Нажмите «Повторить» — сделаем новую.".tr
        case .refused(let text): return text
        }
    }
}

enum ModelLink {
    static let days = 30
    /// Больше сервер не принимает.
    static let limit = 80 * 1024 * 1024

    static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: text)
    }

    /// Имя, вид и размеры — на страницу; `draft` — номер отправки: повтор после обрыва не заводит вторую ссылку.
    /// `metres` — длина, ширина и высота потолка; высоты нет — 0, странице её не называем.
    static func query(title: String, kind: ModelLinkKind?, metres: [Double]?, draft: String) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "title", value: String(title.prefix(120)))]
        if let kind { items.append(URLQueryItem(name: "kind", value: kind.rawValue)) }
        if let metres, metres.count == 3, metres.allSatisfy({ $0.isFinite && (0...1000).contains($0) }), metres[0] > 0, metres[1] > 0 {
            let parts = metres.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) }
            items.append(URLQueryItem(name: "size", value: parts.joined(separator: "x")))
        }
        items.append(URLQueryItem(name: "draft", value: draft))
        return items
    }
}

/// Один запрос к серверу.
struct ModelLinkCall: Equatable, Sendable {
    enum Body: Equatable, Sendable {
        case file(URL)
        case data(Data)
    }
    let path: String
    var query: [URLQueryItem] = []
    let type: String
    let body: Body
}

/// Отправка модели: одна ссылка, сколько бы раз ни пришлось повторить. Сервер и пауза подставляются — в тестах своими.
@MainActor final class ModelLinkFlow {
    /// Запрос → ответ и код. Связи нет — бросает `ModelLinkFailure.offline`; отменили — `CancellationError`.
    typealias Send = @MainActor (ModelLinkCall, _ sent: @escaping @MainActor (Double) -> Void) async throws -> (data: Data, status: Int)

    private let host: URL
    private let send: Send
    /// Слова ошибки сервера на языке приложения.
    private let words: (Data, Int) -> String
    private let pause: (Int) async throws -> Void
    private var draft = UUID().uuidString
    private var posterSent = false
    private(set) var made: ModelLinkMade?

    init(host: URL, send: @escaping Send, words: @escaping (Data, Int) -> String,
         pause: @escaping (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.host = host
        self.send = send
        self.words = words
        self.pause = pause
    }

    /// Отправить всё, чего на сервере ещё нет. `progress` — доля от 0 до 1, назад не идёт.
    func run(_ files: ModelLinkFiles, title: String, kind: ModelLinkKind?, metres: [Double]?, progress: @escaping @MainActor (Double) -> Void) async throws -> ModelLinkReach {
        guard files.usdz.bytes <= ModelLink.limit else { throw ModelLinkFailure.heavy }
        let glb = files.glb.flatMap { $0.bytes <= ModelLink.limit ? $0 : nil }
        let first = Double(max(1, files.usdz.bytes)), second = Double(glb?.bytes ?? 0)
        var total = first + second, best = 0.0
        /// Обрыв и повтор начинают файл сначала, а полоска назад не идёт.
        func show(_ value: Double) { best = max(best, min(1, value / total)); progress(best) }

        if made == nil {
            let query = ModelLink.query(title: title, kind: kind, metres: metres, draft: draft)
            let call = ModelLinkCall(path: "v1/share/model", query: query, type: "model/vnd.usdz+zip", body: .file(files.usdz.url))
            let answer = try await patiently(call, made: false) { show(first * $0) }
            guard (200...299).contains(answer.status) else { throw ModelLinkFailure.refused(words(answer.data, answer.status)) }
            guard let fresh = ModelLinkMade(answer.data, host: host) else { throw ModelLinkFailure.refused(words(Data(), 500)) }
            made = fresh
        }
        guard let link = made else { throw ModelLinkFailure.offline(made: false) }
        if !link.takesGLB || glb == nil { total = first }
        show(first)
        // Снимок — раньше GLB: он маленький, и страница сразу не пустая. Не дошёл — ссылка работает и без него.
        if !posterSent, let poster = files.poster {
            let call = ModelLinkCall(path: "v1/share/model/\(link.id)/poster", type: "image/jpeg", body: .data(poster))
            do {
                let answer = try await send(call) { _ in }
                posterSent = (200...299).contains(answer.status)
            } catch let error where !Self.isCancelled(error) {}
        }
        try Task.checkCancellation()
        guard link.takesGLB else { return .apple(.server) }
        guard let glb else { return .apple(files.glb == nil ? .missing : .heavy) }
        let call = ModelLinkCall(path: "v1/share/model/\(link.id)/glb", type: "model/gltf-binary", body: .file(glb.url))
        let answer = try await patiently(call, made: true) { show(first + second * $0) }
        switch answer.status {
        case 200...299:
            progress(1)
            return .everyone
        case 404, 410:
            startOver()
            throw ModelLinkFailure.closed
        case 413:
            return .apple(.heavy)
        default:
            return .apple(.server)
        }
    }

    /// Следующая отправка сделает новую ссылку.
    func startOver() {
        made = nil
        posterSent = false
        draft = UUID().uuidString
    }

    /// Связь мигнула или сервер перезапускается — ещё две попытки с паузой, прежде чем спрашивать человека.
    private func patiently(_ call: ModelLinkCall, made: Bool, sent: @escaping @MainActor (Double) -> Void) async throws -> (data: Data, status: Int) {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            attempt += 1
            do {
                let answer = try await send(call, sent)
                guard [502, 503, 504].contains(answer.status), attempt < 3 else { return answer }
            } catch {
                if Self.isCancelled(error) { throw CancellationError() }
                guard case ModelLinkFailure.offline = error else { throw error }
                if attempt >= 3 { throw ModelLinkFailure.offline(made: made) }
            }
            try await pause(attempt * 2)
        }
    }

    private static func isCancelled(_ error: Error) -> Bool { error is CancellationError || Task.isCancelled }
}
