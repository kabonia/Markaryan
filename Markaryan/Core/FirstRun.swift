import Foundation

// MARK: - Первый запуск: кому показать знакомство и что в нём
// Вход, одна комната за десять секунд и вопрос «Что у вас?». Чистая логика (Tests/FirstRun); что умеет iPhone — FirstRun+Phone.swift.

enum FirstRun {
    /// Отметка прежних сборок — тот же ключ: кто проходил или пропустил любое знакомство, второй раз его не увидит.
    static let doneKey = "onboardingCompleted"

    /// Знакомство — только тем, кто открывает приложение впервые. `used` — в объектах уже что‑то есть (данные прежней сборки или
    /// из копии iCloud, а отметки нет).
    static func shows(done: Bool, used: Bool) -> Bool { !done && !used }

    enum Page: Sendable { case signIn, show, home }

    // MARK: Одна комната от голых стен до новоселья

    struct Stop: Identifiable, Sendable {
        let id: Int
        /// Русские ключи.
        let title: String, note: String
    }

    static let stops: [Stop] = [
        ("Снимите комнату", "Размеры узнает камера"),
        ("Увидьте её готовой", "Дизайн на фото вашей комнаты"),
        ("Узнайте цену", "Каждая вещь и всё вместе"),
        ("Ведите ремонт", "Мастера, сроки и деньги"),
        ("Живите", "Всё о доме в одном телефоне"),
    ].enumerated().map { Stop(id: $0.offset + 1, title: $0.element.0, note: $0.element.1) }

    /// Секунд на каждый шаг, пока человек не листает сам.
    static let pace = 1.9

    /// Насколько открылся слой между шагами `from` и `to`, 0…1, с мягкими краями.
    static func reveal(_ value: Double, _ from: Double, _ to: Double) -> Double {
        guard to > from else { return value >= to ? 1 : 0 }
        let t = min(max((value - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: «Что у вас?»

    enum Home: String, CaseIterable, Identifiable, Sendable {
        case apartment, house, premises

        var id: String { rawValue }

        /// Русские ключи (экран переводит `.tr`).
        var title: String {
            switch self {
            case .apartment: return "Квартира"
            case .house: return "Дом"
            case .premises: return "Помещение"
            }
        }

        var note: String {
            switch self {
            case .apartment: return "ремонт в квартире или комнате"
            case .house: return "строю или ремонтирую"
            case .premises: return "магазин, офис, мастерская"
            }
        }

        /// Снимок из каталога.
        var picture: String {
            switch self {
            case .apartment: return "home-kitchen"
            case .house: return "house-lit"
            case .premises: return "home-shop"
            }
        }

        /// Цель, по которой распознаётся тип следующих объектов (`OnboardingGoal`); nil — подсказки нет.
        var goal: String? { self == .premises ? nil : rawValue }

        /// Тип первого объекта (`ProjectKind`): выбрали «Квартира» — участок, фасад и кровля не мешают.
        var kind: String { rawValue }
    }

    // MARK: Как снять первую комнату

    /// Что умеет этот iPhone.
    struct Phone: Equatable, Sendable {
        /// Датчик глубины: комнату и дом снимает сама камера.
        var scans: Bool
        /// Видит пол: контур комнаты можно обвести по углам.
        var tracks: Bool
    }

    /// Имена случаев — как у мест приложения (`AppPlace`).
    enum Way: String, CaseIterable, Sendable {
        case scanRoom, roomBySize

        /// Русский ключ.
        var button: String { self == .scanRoom ? "Начать скан" : "Ввести размеры" }
    }

    /// «Скан комнаты» — на любом iPhone: на Pro снимает датчик, на обычном сразу открывается «обвести пол» по углам. Пола камера
    /// не видит (Mac, симулятор) — «По размерам».
    static func advised(_ phone: Phone) -> Way { phone.tracks ? .scanRoom : .roomBySize }
}

// MARK: - Ссылка на приложение

/// Страница приложения в App Store — для приглашений и «Поделиться приложением». Номер берётся из Info.plist (`AppStoreID`);
/// не вписан — ссылки нет, в тексте остаётся «в App Store».
enum AppLink {
    static var store: URL? { url(id: Bundle.main.object(forInfoDictionaryKey: "AppStoreID") as? String) }

    static func url(id: String?) -> URL? {
        let digits = (id ?? "").trimmingCharacters(in: .whitespaces)
        guard digits.count >= 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id" + digits)
    }
}

// MARK: - Приглашение по коду

/// Код совместного доступа: 8 знаков без похожих (0 и O, 1 и I) — такие даёт сервер (server/src/object-sync.js).
enum ObjectCode {
    static let length = 8
    private static let letters = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    /// Русская буква, которая выглядит как латинская: её набирают, не сменив раскладку.
    private static let twins: [Character: Character] = ["А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "Р": "P", "С": "C", "Т": "T", "У": "Y", "Х": "X"]

    /// Что набрали или вставили — знаками кода: прописные, без пробелов и дефисов, не длиннее кода.
    static func typed(_ text: String) -> String {
        String(text.uppercased().map { twins[$0] ?? $0 }.filter(letters.contains).prefix(length))
    }

    static func isWhole(_ code: String) -> Bool { code.count == length && code.allSatisfy(letters.contains) }

    /// Код из скопированного сообщения: «… и введите код AB12CD34». nil — кода в тексте нет.
    static func find(in text: String) -> String? {
        // Скопировали один код, пусть и с пробелом посередине или строчными.
        let bare = text.filter { !$0.isWhitespace && $0 != "-" && $0 != "–" && $0 != "—" }
        if bare.count == length, isWhole(typed(bare)) { return typed(bare) }
        // В письме код — отдельное слово прописными; слово с цифрой вернее (их почти всегда хотя бы одна).
        let words = text.split { !($0.isLetter || $0.isNumber) }.map(String.init).filter(isWhole)
        return words.last { $0.contains(where: \.isNumber) } ?? words.last
    }

    /// Приглашение в объект: где взять приложение, куда нажать и код.
    static func invitation(object: String, code: String, app: String, link: URL? = AppLink.store) -> String {
        let get = link.map { String(format: "1. Скачайте %1$@: %2$@".tr, app, $0.absoluteString) } ?? String(format: "1. Скачайте %@ в App Store.".tr, app)
        return [String(format: "Приглашаю вас в объект «%@».".tr, object), get,
                String(format: "2. На первом экране нажмите «По приглашению». Уже пользуетесь — «Объекты» → «Ещё» → «Мои объекты» → «Открыть по коду». Код: %@".tr, code)].joined(separator: "\n")
    }
}

// MARK: - Переносы в заголовках

extension String {
    /// Предлог, союз и число не остаются в конце строки одни: после них неразрывный пробел.
    var held: String {
        let words = components(separatedBy: " ")
        guard words.count > 2 else { return self }
        var out = ""
        for (index, word) in words.enumerated() {
            out += word
            guard index < words.count - 1 else { break }
            let bare = word.trimmingCharacters(in: .punctuationCharacters)
            let ends = word.last.map { ",.:;!?—–".contains($0) } ?? false
            // Последнее короткое слово тоже не висит одно: «минут пять» держатся вместе.
            let last = index == words.count - 2 && words[index + 1].count <= 5 && word.count <= 8
            let next = words[index + 1]
            let small = !ends && !bare.isEmpty && (bare.count <= 2 || bare.allSatisfy { $0.isNumber || ",.×".contains($0) })
            out += small || last || next == "—" ? "\u{00A0}" : " "
        }
        return out
    }
}
