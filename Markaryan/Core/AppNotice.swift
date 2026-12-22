import Foundation

// MARK: - Сообщения приложения: что случилось и что нажать
//
// Одно сообщение на экране: заголовок («Рендер HD: не получилось»), причина, строка о кредитах и кнопки по делу —
// «Повторить», «Пополнить», «Открыть настройки», «Написать в поддержку», «Спросить Нику». Само не исчезает: его убирает
// человек (крестик или кнопка) или само дело — его повторили и оно получилось, баланс пополнили, связь вернулась.
// Касание текста ничего не запускает. Здесь — правила и слова, без экрана (Tests/Notices); показывает HelperCenter
// (Core/Helper.swift).

/// Кнопка сообщения. Что она делает — `HelperCenter.press`.
enum NoticeButton: String, CaseIterable, Sendable {
    case retry, topUp, settings, allow, support, askNika

    /// Русский ключ, экран переводит.
    var title: String {
        switch self {
        case .retry: return "Повторить"
        case .topUp: return "Пополнить"
        case .settings: return "Открыть настройки"
        case .allow: return "Разрешить"
        case .support: return "Написать в поддержку"
        case .askNika: return "Спросить Нику"
        }
    }

    var symbol: String {
        switch self {
        case .retry: return "arrow.clockwise"
        case .topUp: return "plus.circle.fill"
        case .settings: return "gearshape.fill"
        case .allow: return "checkmark"
        case .support: return "bubble.left.and.bubble.right.fill"
        case .askNika: return "waveform"
        }
    }
}

struct AppNotice: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        /// Не получилось: сервер, ИИ, файл.
        case failure
        /// Нет связи.
        case offline
        /// Не хватает кредитов.
        case credits
        /// Нет системного разрешения (камера, фото, микрофон).
        case access
        /// Сегодняшний лимит ИИ.
        case limit
        /// Нет согласия на обработку нейросетью.
        case consent

        /// Беда одна на всё приложение: три дела встали без связи — одно сообщение, а не три.
        var isShared: Bool { self == .offline || self == .credits || self == .limit || self == .consent }

        var symbol: String {
            switch self {
            case .failure: return "exclamationmark.triangle.fill"
            case .offline: return "wifi.slash"
            case .credits: return "creditcard.fill"
            case .access: return "lock.fill"
            case .limit: return "hourglass"
            case .consent: return "hand.raised.fill"
            }
        }
    }

    var id = UUID()
    let kind: Kind
    /// Какое это дело: действие («Рендер HD») или номер задачи. По нему сообщение обновляется и уходит, когда дело получилось.
    var scope: String
    /// Тексты уже переведены.
    var title: String
    var text: String
    /// «Кредиты не списаны.» — отдельной строкой: это первое, что хочет знать тот, кто заплатил.
    var money: String?
    var buttons: [NoticeButton]
    var at: Date
    /// Сколько раз подряд случилось одно и то же (8 кадров прогулки без связи — одно сообщение).
    var count = 1

    /// Одной строкой: для озвучивания экрана и переписки с помощником.
    var spoken: String { Phrases.line([title, text, money]) }
}

/// Фразы в одну строку — уведомление, озвучивание экрана: у каждой в конце ровно один знак (слова сервера и имена задач бывают
/// уже с точкой); после иероглифов — «。» без пробела.
enum Phrases {
    static func line(_ parts: [String?]) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.reduce("") { line, next in
            guard let last = line.last else { return next }
            if ".!?…".contains(last) { return line + " " + next }
            if "。！？".contains(last) { return line + next }
            return line + (last.unicodeScalars.contains { $0.value >= 0x2E80 } ? "。" : ". ") + next
        }
    }
}

// MARK: - Из ошибки — сообщение

extension AppNotice {
    typealias Translate = (String) -> String

    /// Что сломалось — без типов приложения, чтобы правила проверялись тестами.
    struct Failure: Sendable {
        /// Текст ошибки (`localizedDescription`).
        var description: String
        /// Русский ключ действия: «Рендер HD».
        var action: String?
        /// Текст сервера или ИИ уже говорит, что случилось и что делать: показываем его, а не общий совет.
        var explained = false
        /// Сервер ответил 402.
        var needsTopUp = false
        /// Система сказала прямо: связи нет.
        var offline = false
        /// Есть чем повторить.
        var canRetry = false
        /// Номер задачи; nil — дело узнаём по действию.
        var task: String?
    }

    /// Остановили или отменили сами — не сообщение.
    static func isCancel(_ description: String) -> Bool {
        let lower = description.lowercased()
        return lower.contains("отмен") || lower.contains("cancel")
    }

    static func kind(of failure: Failure) -> Kind {
        let lower = failure.description.lowercased()
        let short = lower.contains("кредит") && ["недостаточно", "не хватает", "пополните"].contains(where: lower.contains)
        if failure.needsTopUp || short { return .credits }
        if failure.offline || looksOffline(lower) { return .offline }
        // Сервер объяснил сам: слова «доступ» или «лимит» в его тексте — часть объяснения, а не системный запрет.
        if failure.explained { return .failure }
        if lower.contains("лимит") || lower.contains("429") { return .limit }
        // «Доступ», но не «недоступен»: сервер, который не отвечает, настройками iPhone не включить.
        let access = lower.range(of: "(^|[^а-яё])доступ", options: .regularExpression) != nil
        if access || lower.contains("камер") || lower.contains("разреш") { return .access }
        return .failure
    }

    /// «Сеть», «сети», но не «нейросеть»: ошибка нейросети — не обрыв связи.
    private static func looksOffline(_ lower: String) -> Bool {
        if ["интернет", "нет связи", "offline", "connection", "timed out", "время ожидания"].contains(where: lower.contains) { return true }
        return lower.range(of: "(^|[^а-яё])сет(ь|и|ью)([^а-яё]|$)", options: .regularExpression) != nil
    }

    /// Кнопки по делу, главная — первая. Поддержке без связи не написать, а повтор без кредитов не поможет.
    static func buttons(_ kind: Kind, canRetry: Bool) -> [NoticeButton] {
        switch kind {
        case .credits: return [.topUp]
        case .offline: return canRetry ? [.retry] : []
        case .access: return [.settings]
        case .limit: return [.support]
        case .consent: return [.allow]
        case .failure: return (canRetry ? [.retry] : []) + [.support, .askNika]
        }
    }

    /// Сообщение об ошибке; nil — человек остановил сам.
    static func make(_ failure: Failure, at date: Date = Date(), tr: Translate = { $0 }) -> AppNotice? {
        guard !isCancel(failure.description) else { return nil }
        let kind = kind(of: failure)
        let action = failure.action.flatMap { $0.isEmpty ? nil : $0 }
        let split = splitMoney(failure.description, note: tr(notCharged))
        let title: String
        switch kind {
        case .credits: title = tr("Не хватает кредитов")
        default: title = action.map { String(format: tr("%@: не получилось"), tr($0)) } ?? tr(plainTitle(kind))
        }
        return AppNotice(kind: kind, scope: failure.task ?? action ?? kind.rawValue, title: title,
                         text: advice(kind, description: split.text, explained: failure.explained, tr: tr),
                         money: split.money, buttons: buttons(kind, canRetry: failure.canRetry), at: date)
    }

    /// Нет согласия на обработку нейросетью: не сбой — без извинений, с кнопкой «Разрешить».
    static func consent(action: String? = nil, at date: Date = Date(), tr: Translate = { $0 }) -> AppNotice {
        AppNotice(kind: .consent, scope: action ?? Kind.consent.rawValue, title: tr("Нужно ваше согласие"),
                  text: tr("Запрос к ИИ не отправлен: вы ещё не разрешили передавать данные ИИ‑сервисам."),
                  money: tr(notCharged), buttons: buttons(.consent, canRetry: true), at: date)
    }

    static let notCharged = "Кредиты не списаны."

    private static func plainTitle(_ kind: Kind) -> String {
        switch kind {
        case .offline: return "Нет интернета"
        case .access: return "Нужно разрешение"
        case .limit: return "Лимит ИИ на сегодня закончился"
        case .credits: return "Не хватает кредитов"
        case .consent: return "Нужно ваше согласие"
        case .failure: return "Что‑то пошло не так"
        }
    }

    private static func advice(_ kind: Kind, description: String, explained: Bool, tr: Translate) -> String {
        switch kind {
        case .credits:
            if let need = shortfall(description) {
                return String(format: tr("Нужно кредитов: %lld, на балансе: %lld."), need.need, need.have)
            }
            return tr("Пополните баланс и нажмите ещё раз — всё, что вы ввели, сохранилось.")
        case .offline:
            return tr("Похоже, пропал интернет. Проверьте связь и нажмите ещё раз — всё, что вы ввели, сохранилось.")
        case .limit:
            return tr("Сегодняшний лимит ИИ закончился. Калькуляторы и сметы работают как обычно, а ИИ снова будет доступен завтра.")
        case .access:
            return tr("Включите доступ в настройках iPhone, затем вернитесь сюда.")
        case .consent, .failure:
            if explained, !description.isEmpty { return description }
            return tr("Попробуйте ещё раз через минуту. Если повторится — мы уже получили отчёт и исправим это.")
        }
    }

    /// «Недостаточно кредитов: нужно 4, на балансе 1…» — числа из ответа сервера; адреса экранов из его текста не пишем:
    /// рядом кнопка «Пополнить».
    static func shortfall(_ text: String) -> (need: Int, have: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"нужно (\d+)[^\d]*на балансе (\d+)"#, options: .caseInsensitive) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges == 3,
              let need = Int(ns.substring(with: match.range(at: 1))), let have = Int(ns.substring(with: match.range(at: 2))) else { return nil }
        return (need, have)
    }

    /// «…Кредиты не списаны.» в конце ответа сервера — отдельной строкой.
    static func splitMoney(_ text: String, note: String) -> (text: String, money: String?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty, let range = clean.range(of: note) else { return (clean, nil) }
        let rest = clean.replacingCharacters(in: range, with: "").replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (rest, note)
    }
}

// MARK: - Стопка сообщений

/// Что показывать: новое сверху, под ним — ещё не закрытые прежние (не больше `limit`). Закрыли — видно следующее.
struct NoticeDeck: Equatable, Sendable {
    static let limit = 3
    private(set) var items: [AppNotice] = []

    var current: AppNotice? { items.first }
    /// Сколько ещё ждут под верхним.
    var more: Int { max(0, items.count - 1) }
    var isEmpty: Bool { items.isEmpty }

    /// Показать. То же дело с той же бедой (или общая беда: связь, кредиты) обновляет своё сообщение, а не копит одинаковые.
    /// Возвращает сообщение, как оно теперь лежит: у обновлённого прежний `id` — экран не моргает и не озвучивает его снова.
    @discardableResult
    mutating func show(_ notice: AppNotice) -> AppNotice {
        var shown = notice
        if let index = items.firstIndex(where: { $0.kind == notice.kind && ($0.kind.isShared || $0.scope == notice.scope) }) {
            let old = items.remove(at: index)
            shown.id = old.id
            shown.count = old.count + 1
            // «Кредиты не списаны» прошлого раза к новой ошибке не относится — берём только то, что сказано сейчас.
        }
        items.insert(shown, at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
        return shown
    }

    mutating func close(_ id: UUID) { items.removeAll { $0.id == id } }
    mutating func closeAll() { items.removeAll() }

    /// Дело получилось или его запустили снова — его ошибка больше не нужна.
    mutating func resolve(scope: String) { items.removeAll { $0.scope == scope } }
    /// Общая беда прошла: пополнили баланс, вернулась связь, дали согласие.
    mutating func resolve(_ kind: AppNotice.Kind) { items.removeAll { $0.kind == kind } }
}
