import Foundation

// Приложение без iPhone: картинка, экран и сервер ИИ — ровно столько, сколько нужно Core/PhotoCount+App.swift и
// Core/SavedResults+App.swift (строки import из них вырезает Tests/run.sh). Сервер ведёт себя как настоящий: списывает один
// раз на ключ, повтор с тем же ключом отдаёт прежний ответ, а связь можно оборвать до или после списания.

// MARK: Экран

protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
struct Animation { static let snappy = Animation() }
func withAnimation<Result>(_ animation: Animation, _ body: () throws -> Result) rethrows -> Result { try body() }
enum Haptics { static func success() {}; static func warning() {}; static func tap() {} }
enum UIApplication { static let didBecomeActiveNotification = Notification.Name("didBecomeActive") }
/// Своя доска сообщений: Foundation на Linux, рассылая сообщение главной очереди с неё же, ждёт сам себя.
final class NotificationCenter: @unchecked Sendable {
    static let `default` = NotificationCenter()
    private var observers: [(name: Notification.Name, block: (Notification) -> Void)] = []
    func addObserver(forName name: Notification.Name?, object: Any?, queue: OperationQueue?, using block: @escaping (Notification) -> Void) -> NSObjectProtocol {
        if let name { observers.append((name, block)) }
        return NSObject()
    }
    func post(name: Notification.Name, object: Any?) {
        for observer in observers where observer.name == name { observer.block(Notification(name: name, object: object)) }
    }
}
extension String { var tr: String { self } }
extension URL {
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}

final class UIImage: @unchecked Sendable {
    let size: CGSize
    private let content: Data
    init(_ content: String, size: CGSize = CGSize(width: 1000, height: 750)) { self.content = Data(content.utf8); self.size = size }
    init?(data: Data) { content = data; size = CGSize(width: 1000, height: 750) }
    convenience init?(contentsOfFile path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        self.init(data: data)
    }
    func jpegData(compressionQuality: Double) -> Data? { content.isEmpty ? nil : content }
    func draw(in rect: CGRect) {}
    var text: String { String(decoding: content, as: UTF8.self) }
}
struct UIColor { static let systemGray5 = UIColor(); func setFill() {} }
final class UIGraphicsImageRendererFormat { var scale: CGFloat = 1; static func `default`() -> UIGraphicsImageRendererFormat { UIGraphicsImageRendererFormat() } }
struct UIGraphicsImageRenderer {
    struct Context { func fill(_ rect: CGRect) {} }
    let size: CGSize
    init(size: CGSize, format: UIGraphicsImageRendererFormat = .default()) { self.size = size }
    func image(_ actions: (Context) -> Void) -> UIImage { actions(Context()); return UIImage("пустой лист", size: size) }
}

/// «PDF» теста — текстовый файл: «pdf:3» — три страницы, «pdf:замок» — под паролем.
final class PDFDocument {
    let pageCount: Int
    let isLocked: Bool
    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.hasPrefix("pdf:") else { return nil }
        pageCount = Int(text.dropFirst(4)) ?? 1
        isLocked = text.hasSuffix("замок")
    }
    func page(at index: Int) -> PDFPage? { index < pageCount ? PDFPage(index: index) : nil }
}
struct PDFPage {
    enum Box { case mediaBox }
    let index: Int
    func bounds(for box: Box) -> CGRect { CGRect(x: 0, y: 0, width: 595, height: 842) }
    func thumbnail(of size: CGSize, for box: Box) -> UIImage { UIImage("страница \(index + 1)", size: size) }
}

// MARK: Приложение

enum ClaudeError: LocalizedError {
    case api(String), credits(String), badResponse, unread(String, refunded: Bool)
    var errorDescription: String? {
        switch self {
        case .api(let text), .credits(let text), .unread(let text, _): return text
        case .badResponse: return "Неожиданный ответ"
        }
    }
    var needsTopUp: Bool { if case .credits = self { return true } else { return false } }
}
struct FloorPlan { var id: UUID; var name: String }
struct MaterialLine { var name: String; var quantity: Double; var unit: String; var packs: Int?; var pack: String? }
struct MaterialGroup { var title: String; var lines: [MaterialLine] }
struct MarketEstimateRequestItem { var name: String; var kind: String; var unit: String; var quantity: Double }
struct ClaudeTurn { enum Role { case user }; var role: Role; var text: String; var image: UIImage? = nil }

@MainActor final class HelperCenter {
    static let shared = HelperCenter()
    private(set) var told = 0
    func failed(_ error: Error, action: String? = nil) { told += 1 }
    /// Ошибка уже написана рядом с делом.
    func noted(_ error: Error, action: String? = nil) { told += 1 }
}
enum AppLanguage { static let code = "ru", isRussian = true }
struct AIPayNeeded: Error {}
@MainActor final class BillingCenter {
    static let shared = BillingCenter()
    func credits(for kind: String) -> Int? { 3 }
    func refreshBalance() async {}
    func priceEstimateCredits(items: Int) -> Int? { (items + 9) / 10 }
}
@MainActor final class AppStore {
    var plans: [FloorPlan] = []
    func planInAnyObject(_ id: UUID) -> FloorPlan? { plans.first { $0.id == id } }
    func track(_ event: String) {}
    func countObjectsOnPhoto(_ image: UIImage, object: String?, requestKey: String?) async throws -> CountAnswer {
        try JSONDecoder().decode(CountAnswer.self, from: await FakeServer.shared.ask(requestKey, about: object ?? "") { FakeServer.points(image.text) })
    }
}

// MARK: Сервер

enum AIServerConfig { static let baseURL = URL(string: "https://example.test"), marketURL = baseURL }

struct ServerAIClient {
    let base: URL
    var requestKey: String?
    init(base: URL) { self.base = base }

    func structured(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> Data {
        let pages = turns.compactMap(\.image?.text)
        return try await FakeServer.shared.ask(requestKey, about: toolName) { await FakeServer.shared.read(toolName, pages) }
    }

    func priceEstimate(city: String, items: [MarketEstimateRequestItem], requestKey: String?) async throws -> MarketEstimate {
        let data = try await FakeServer.shared.ask(requestKey, about: "prices " + String(items.count)) {
            let rows = items.map { MarketEstimateRow(name: $0.name, kind: $0.kind, unit: $0.unit, quantity: $0.quantity, typical: 100) }
            return (try? JSONEncoder().encode(MarketEstimate(city: city, updatedAt: "", items: rows))) ?? Data()
        }
        return try JSONDecoder().decode(MarketEstimate.self, from: data)
    }
}

@MainActor final class FakeServer {
    static let shared = FakeServer()
    enum Line { case works, breaksBefore, breaksAfter, noCredits, empty }

    /// Что со связью: обрывается до списания или уже после него — ответ готов, а до iPhone не дошёл. `empty` — связь есть, но ИИ
    /// ничего не прочитал, и сервер вернул кредиты.
    var line = Line.works
    /// true — ответы ждут `release()`: можно закрыть экран, пока ИИ считает.
    var holds = false
    /// Что ИИ прочитает со страниц сметы.
    var quote = #"{"lines":[{"name":"Плитка","kind":"work","unit":"м²","quantity":10,"price":1000}],"possiblyMissing":[]}"#
    /// Ключи, за которые списали: один ключ — одно списание.
    private(set) var paid: [String] = []
    /// О чём спрашивали — каждый запрос.
    private(set) var asked: [String] = []
    private var answers: [String: Data] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []

    var isHolding: Bool { !waiting.isEmpty }
    func release() { waiting.forEach { $0.resume() }; waiting = [] }

    func ask(_ key: String?, about what: String, make: () async -> Data) async throws -> Data {
        asked.append(what)
        let key = key ?? UUID().uuidString, line = line
        if line == .breaksBefore { throw URLError(.networkConnectionLost) }
        if line == .noCredits { throw ClaudeError.credits("Не хватает кредитов") }
        if line == .empty { throw ClaudeError.unread("", refunded: true) }
        if answers[key] == nil {
            answers[key] = await make()
            paid.append(key)
        }
        if holds { await withCheckedContinuation { waiting.append($0) } }
        if line == .breaksAfter { throw URLError(.networkConnectionLost) }
        return answers[key] ?? Data()
    }

    /// Снимок «3 трубы» → три метки; «каша» — ответ, который не читается.
    static func points(_ photo: String) -> Data {
        if photo == "каша" { return Data("{}".utf8) }
        let count = Int(photo.prefix { $0.isNumber }) ?? 0
        let points = (0..<count).map { "{\"x\":\(100 * ($0 + 1)),\"y\":500}" }.joined(separator: ",")
        return Data("{\"points\":[\(points)],\"kind\":\"pipe\",\"objectName\":\"Трубы\",\"note\":\"видно не всё\"}".utf8)
    }

    func read(_ tool: String, _ pages: [String]) -> Data {
        tool == "quote" ? Data(quote.utf8) : Data(#"{"room":"кухня","length":4.2,"width":3,"height":2.7}"#.utf8)
    }
}
