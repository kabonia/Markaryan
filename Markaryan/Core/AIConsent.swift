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
// Подключение — модификатор `.aiConsentSheet()` на корне приложения (ставит, кто показывает окно: своё окно
// поверх всего, даже листов и панели помощника) и строка перед запросом с содержимым:
//     guard await AIConsent.require(forPath: path, body: body) else { throw AIConsentDeclined() }
// «Не сейчас» помнится `quietAfterDecline` секунд: остальные запросы того же действия (перевод запроса → рендер,
// кадры прогулки, досылка скана) не открывают окно снова, а сразу получают отказ. Окно не удалось показать
// (приложение в фоне, Siri поверх него) — `unshown`: запросы получают отказ, но человек не отказывался, и следующий
// запрос спросит сразу, без этой паузы.

/// Что уходит нейросети: от этого зависят слова в окне.
enum AIConsentKind: String, Codable, CaseIterable, Sendable {
    case photo, document, voice, text

    /// Русский ключ («мы передадим … нейросетям»), экран переводит.
    var what: String {
        switch self {
        case .photo: return "ваши фото"
        case .document: return "ваши документы"
        case .voice: return "текст вашей фразы"
        case .text: return "текст вашего запроса"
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
    /// Без слов «сеть», «доступ», «разреш»: по ним помощник принял бы отказ за обрыв связи или системное разрешение.
    static let key = "Нужно согласие на передачу данных ИИ‑сервисам: запрос не отправлен, кредиты не списаны. Дать согласие: Профиль → Голосовой помощник → Конфиденциальность."
    var errorDescription: String? { Bundle.main.localizedString(forKey: Self.key, value: Self.key, table: nil) }
}

@MainActor
final class AIConsent {
    static let shared = AIConsent()
    /// Версия текста согласия и списка стран. Поменялись — окно покажется снова.
    static let version = 1
    static let storageKey = "aiConsent.record"
    /// Сколько секунд после «Не сейчас» запросы не спрашивают снова, а сразу получают отказ: одно решение — на всё
    /// действие (цепочки и циклы запросов), но через несколько секунд человек может нажать ещё раз и увидеть окно.
    static let quietAfterDecline: TimeInterval = 10

    #if canImport(Combine)
    let objectWillChange = ObservableObjectPublisher()
    #endif

    private let defaults: UserDefaults
    private let now: () -> Date
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    /// Когда нажали «Не сейчас» (для `quietAfterDecline`).
    private var declinedAt: Date?

    /// Последний ответ (nil — ещё не спрашивали).
    private(set) var record: AIConsentRecord?
    /// Окно сейчас на экране (о чём спрашиваем).
    private(set) var asking: AIConsentKind?
    /// О чём спрашивали в последний раз: кнопка «Разрешить» в сообщении открывает окно с теми же словами.
    private(set) var lastAsked: AIConsentKind?
    /// Номер окна: растёт с каждым показом. Ответ старого окна (сторож, закрытие) не трогает новое.
    private(set) var prompt = 0
    /// Показать окно номер `prompt`; ответ — в любом случае: `answer(_:prompt:)` (кнопка) или `unshown(prompt:)`
    /// (не удалось показать, система убрала окно без ответа).
    /// Ставит `.aiConsentSheet()`; nil — спросить некому, запрос с содержимым не уходит.
    var present: ((AIConsentKind) -> Void)?
    /// Убрать окно: ответ получен (кнопка или согласие в настройках).
    var close: () -> Void = {}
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
    /// `askAgain` — человек сам включил функцию (переключатель): спросить и сразу после «Не сейчас».
    static func require(_ kind: AIConsentKind, askAgain: Bool = false) async -> Bool {
        await shared.require(kind, askAgain: askAgain)
    }

    /// То же по адресу запроса: цены, возможности сервера, озвучка ответа — без согласия (`kind(forPath:body:)`).
    nonisolated static func require(forPath path: String, body: [String: Any]? = nil) async -> Bool {
        guard let kind = kind(forPath: path, body: body) else { return true }
        return await shared.require(kind)
    }

    func require(_ kind: AIConsentKind, askAgain: Bool = false) async -> Bool {
        if isGranted { return true }
        lastAsked = kind
        // «Не сейчас» только что: остальные запросы того же действия не спрашивают снова (но не новое действие человека).
        if !askAgain, let declinedAt, now().timeIntervalSince(declinedAt) < Self.quietAfterDecline { return false }
        guard let present else { return false }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
            // Одно окно на все запросы, что ждут ответа.
            guard asking == nil else { return }
            asking = kind
            prompt += 1
            changed()
            present(kind)
        }
    }

    /// Ответ из окна: «Разрешить» — true (сохраняется всегда, даже из устаревшего окна), «Не сейчас» — false.
    /// `prompt` — номер окна: отказ старого окна новое не закрывает.
    func answer(_ granted: Bool, prompt id: Int? = nil) {
        if granted {
            grant()
            return
        }
        if let id, id != prompt { return }
        finish(false)
    }

    /// Окно номер `id` не показалось или его убрала система без ответа (нет сцены, Siri поверх приложения,
    /// закрылась сцена): ждущие запросы получают отказ, но это не «Не сейчас» — паузы `quietAfterDecline` нет.
    func unshown(prompt id: Int) {
        guard id == prompt else { return }
        finish(false, declined: false)
    }

    /// Отпустить все запросы, что ждут, и убрать окно. `declined` — человек сам нажал «Не сейчас».
    private func finish(_ granted: Bool, declined: Bool = true) {
        guard asking != nil || !waiters.isEmpty else { return }
        if granted { declinedAt = nil } else if declined { declinedAt = now() }
        asking = nil
        changed()
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume(returning: granted) }
        close()
    }

    // MARK: Дать и отозвать (Помощник → Конфиденциальность)

    /// Дать согласие (кнопка в окне или в настройках): запросы, что ждут, уходят.
    func grant() {
        declinedAt = nil
        store(AIConsentRecord(version: Self.version, granted: true, at: now()))
        finish(true)
    }

    /// Отозвать: следующий запрос с содержимым снова спросит.
    func revoke() {
        declinedAt = nil
        store(AIConsentRecord(version: Self.version, granted: false, at: now()))
    }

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
        // Смета по документам — «документы»; смета без файлов (только описание) — «текст вашего запроса».
        if starts("smeta") {
            if let docs = body?["docs"] as? [Any], docs.isEmpty { return .text }
            return .document
        }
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
