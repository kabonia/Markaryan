import Foundation
#if canImport(Combine)
import Combine
#endif

// MARK: - Согласие на обработку нейросетью (152-ФЗ, App Store 5.1.2(i))
//
// Перед первым запросом к ИИ с содержимым человека (фото, документ, текст фразы) — короткое окно: что уйдёт,
// куда (серверы нейросетей за пределами России), как отозвать. Ответ хранится на iPhone (версия текста и дата)
// и уходит на сервер приложения (POST /v1/consent) как подтверждение. Старый сервер отвечает 404 — молча, без
// повторов. Новая версия текста или списка стран (`version`) — окно снова. «Не сейчас» отменяет действие:
// запрос не уходит, кредиты не списываются; сметы, калькуляторы и проекты работают и без согласия.
//
// Подключение — модификатор `.aiConsentSheet()` на корне приложения (ставит, кто показывает окно: лист поверх
// верхнего экрана, даже если открыт другой лист) и строка перед запросом с содержимым:
//     guard await AIConsent.require(forPath: path, body: body) else { throw AIConsentDeclined() }

/// Что уходит нейросети: от этого зависят слова в окне.
enum AIConsentKind: String, Codable, CaseIterable, Sendable {
    case photo, document, voice, text

    /// Русский ключ («мы передадим … нейросетям»), экран переводит.
    var what: String {
        switch self {
        case .photo: return "фото"
        case .document: return "документ"
        case .voice: return "текст вашей фразы"
        case .text: return "текст запроса"
        }
    }
}

/// Ответ человека: версия текста, дал или отозвал, когда.
struct AIConsentRecord: Codable, Equatable, Sendable {
    var version: Int
    var granted: Bool
    var at: Date
}

/// Человек не дал согласия — действие отменено, запрос не ушёл.
struct AIConsentDeclined: LocalizedError {
    var errorDescription: String? {
        let key = "Нужно согласие на обработку нейросетью. Запрос не отправлен, кредиты не списаны."
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}

@MainActor
final class AIConsent {
    static let shared = AIConsent()
    /// Версия текста согласия и списка стран. Поменялись — окно покажется снова.
    static let version = 1
    static let storageKey = "aiConsent.record"

    #if canImport(Combine)
    let objectWillChange = ObservableObjectPublisher()
    #endif

    private let defaults: UserDefaults
    private let now: () -> Date
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    /// Последний ответ (nil — ещё не спрашивали).
    private(set) var record: AIConsentRecord?
    /// Окно сейчас на экране (о чём спрашиваем).
    private(set) var asking: AIConsentKind?
    /// Показать окно; ответ — `answer(_:)`, в любом случае (кнопка, смахнули, не удалось показать).
    /// Ставит `.aiConsentSheet()`; nil — спросить некому, запрос с содержимым не уходит.
    var present: ((AIConsentKind) -> Void)?
    /// Отправить ответ на сервер (приложение ставит POST /v1/consent; ошибки и 404 глотает).
    var report: (AIConsentRecord) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
        record = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(AIConsentRecord.self, from: $0) }
    }

    /// Согласие действует: дано и на нынешний текст.
    var isGranted: Bool { record.map { $0.granted && $0.version >= Self.version } ?? false }

    // MARK: Спросить

    /// Перед запросом к ИИ: true — можно отправлять. Согласия нет — окно (один раз на все запросы, что ждут).
    static func require(_ kind: AIConsentKind) async -> Bool { await shared.require(kind) }

    /// То же по адресу запроса: цены, возможности сервера, озвучка ответа — без согласия (`kind(forPath:body:)`).
    nonisolated static func require(forPath path: String, body: [String: Any]? = nil) async -> Bool {
        guard let kind = kind(forPath: path, body: body) else { return true }
        return await shared.require(kind)
    }

    func require(_ kind: AIConsentKind) async -> Bool {
        if isGranted { return true }
        guard let present else { return false }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
            // Одно окно на все запросы, что ждут ответа.
            guard asking == nil else { return }
            asking = kind
            changed()
            present(kind)
        }
    }

    /// Ответ из окна: «Согласен» — true, «Не сейчас» или закрыли лист — false.
    func answer(_ granted: Bool) {
        guard asking != nil || !waiters.isEmpty else { return }
        if granted { grant() }
        asking = nil
        changed()
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume(returning: granted) }
    }

    // MARK: Дать и отозвать (Помощник → Конфиденциальность)

    func grant() { store(AIConsentRecord(version: Self.version, granted: true, at: now())) }

    func revoke() { store(AIConsentRecord(version: Self.version, granted: false, at: now())) }

    private func store(_ value: AIConsentRecord) {
        record = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.storageKey) }
        changed()
        report(value)
    }

    private func changed() {
        #if canImport(Combine)
        objectWillChange.send()
        #endif
    }

    // MARK: Какие запросы несут содержимое человека

    /// Вид содержимого запроса к серверу приложения; nil — согласие не нужно: не ИИ, цены по списку работ,
    /// возможности сервера, подлинность приложения, озвучка ответа помощника.
    nonisolated static func kind(forPath path: String, body: [String: Any]? = nil) -> AIConsentKind? {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard clean.hasPrefix("v1/ai/") else { return nil }
        let name = String(clean.dropFirst("v1/ai/".count))
        func starts(_ prefix: String) -> Bool { name == prefix || name.hasPrefix(prefix + "/") }
        if ["price-estimate", "capabilities", "attest", "tts"].contains(where: starts) { return nil }
        if starts("smeta") { return .document }
        if ["image-edit", "material-identify", "scan-details", "house/scans"].contains(where: starts) { return .photo }
        if starts("assistant") { return .voice }
        if let body, hasImage(body) { return .photo }
        return .text
    }

    /// В теле есть картинка: непустое поле image/images/photo/photos/frames на любой глубине (до 4 уровней).
    nonisolated static func hasImage(_ value: Any, depth: Int = 0) -> Bool {
        guard depth <= 4 else { return false }
        if let dict = value as? [String: Any] {
            for (key, inner) in dict {
                if ["image", "images", "photo", "photos", "frames"].contains(key), nonEmpty(inner) { return true }
                if hasImage(inner, depth: depth + 1) { return true }
            }
        } else if let list = value as? [Any] {
            return list.contains { hasImage($0, depth: depth + 1) }
        }
        return false
    }

    nonisolated private static func nonEmpty(_ value: Any) -> Bool {
        if let text = value as? String { return !text.isEmpty }
        if let list = value as? [Any] { return !list.isEmpty }
        if let data = value as? Data { return !data.isEmpty }
        return !(value is NSNull)
    }

    // MARK: Сервер

    /// Тело POST /v1/consent.
    nonisolated static func payload(_ record: AIConsentRecord) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        // accepted — то же, что granted: его ждёт первая версия счётчика на сервере (сборка 160).
        return ["version": record.version, "granted": record.granted, "accepted": record.granted, "at": formatter.string(from: record.at)]
    }
}

#if canImport(Combine)
extension AIConsent: ObservableObject {}
#endif
