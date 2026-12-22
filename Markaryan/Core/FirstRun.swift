import Foundation

// MARK: - Первый запуск: кому показать знакомство, что спросить и с чего советовать начать
// Три экрана: ролик «Как это работает» → «Что у вас?» → «С чего начнём?» и город. Те же четыре способа — на пустом «Доме»: чего
// этот iPhone не умеет, среди них нет. Чистая логика (Tests/FirstRun); что умеет iPhone — FirstRun+Phone.swift.

enum FirstRun {
    /// Отметка прежних сборок — тот же ключ: кто проходил или пропустил любое знакомство, второй раз его не увидит.
    static let doneKey = "onboardingCompleted"

    /// Знакомство — только тем, кто открывает приложение впервые. `used` — в объектах уже что‑то есть (данные прежней сборки или
    /// из копии iCloud, а отметки нет).
    static func shows(done: Bool, used: Bool) -> Bool { !done && !used }

    /// Подсказка у названия объекта вверху (русский ключ) и её отметка «уже видели».
    static let movedHint = "Ваши объекты теперь здесь"
    static let movedHintKey = "hint.objectsInHeader"

    /// Один раз и только тем, кто пользовался прежней сборкой: новичку отметку ставит конец знакомства — для него ничего не переехало.
    static func showsMovedHint(done: Bool, used: Bool, seen: Bool) -> Bool { !seen && (done || used) }

    enum Page: Int, CaseIterable, Sendable { case film, home, start }

    // MARK: «Что у вас?»

    enum Home: String, CaseIterable, Identifiable, Sendable {
        case apartment, house, invited, browse

        var id: String { rawValue }

        /// Русские ключи (экран переводит `.tr`).
        var title: String {
            switch self {
            case .apartment: return "Квартира"
            case .house: return "Дом"
            case .invited: return "Меня пригласили"
            case .browse: return "Только посмотреть"
            }
        }

        var note: String {
            switch self {
            case .apartment: return "ремонт в квартире или комнате"
            case .house: return "строю или ремонтирую"
            case .invited: return "есть код от хозяина объекта"
            case .browse: return "откроем готовый дом с дизайном и сметой"
            }
        }

        var symbol: String {
            switch self {
            case .apartment: return "building.2.fill"
            case .house: return "house.fill"
            case .invited: return "person.2.fill"
            case .browse: return "eye.fill"
            }
        }

        enum Next: Equatable, Sendable {
            /// Третий экран — «С чего начнём?».
            case start
            /// Сразу «Открыть по коду».
            case code
            /// Сразу пример «Дом в соснах».
            case example
        }

        var next: Next {
            switch self {
            case .apartment, .house: return .start
            case .invited: return .code
            case .browse: return .example
            }
        }

        /// Цель, по которой распознаётся тип объекта (`OnboardingGoal`); nil — объект чужой, о своём ничего не узнали.
        var goal: String? {
            switch self {
            case .apartment, .house, .browse: return rawValue
            case .invited: return nil
            }
        }

        /// Тип первого объекта (`ProjectKind`): выбрали «Квартира» — участок, фасад и кровля не мешают. nil — не трогаем.
        var kind: String? { next == .start ? rawValue : nil }
    }

    // MARK: «С чего начнём?»

    /// Что умеет этот iPhone.
    struct Phone: Equatable, Sendable {
        /// Датчик глубины: комнату и дом снимает сама камера.
        var scans: Bool
        /// Видит пол: контур комнаты можно обвести по углам.
        var tracks: Bool
    }

    /// Первое дело. Имена случаев — как у мест приложения (`AppPlace`).
    enum Way: String, CaseIterable, Identifiable, Sendable {
        case scanRoom, planPhoto, drawRoom, designPhoto, houseOutside, facade, roomBySize

        var id: String { rawValue }

        /// Русские ключи (экран переводит `.tr`): название — то же, что в заголовке экрана за ним.
        var title: String {
            switch self {
            case .scanRoom: return "Скан комнаты"
            case .planPhoto: return "План по фото"
            case .drawRoom: return "Нарисовать комнату"
            case .designPhoto: return "Дизайн по фото"
            case .houseOutside: return "Дом снаружи"
            case .facade: return "Фасад дома"
            case .roomBySize: return "По размерам"
            }
        }

        /// Под названием. Скан на Pro и на обычном iPhone — разная работа руками, поэтому и слова разные.
        func note(_ phone: Phone) -> String {
            switch self {
            case .scanRoom: return phone.scans ? "камерой, 2 минуты" : "отметьте углы камерой"
            case .planPhoto: return "с бумаги или картинки"
            case .drawRoom: return "пальцем на плане"
            case .designPhoto: return "ваша комната в новом стиле"
            case .houseOutside: return "обойдите дом с камерой"
            case .facade: return "ваш дом с новой отделкой"
            case .roomBySize: return "длина, ширина и высота"
            }
        }

        /// Жёлтая кнопка, когда выбран этот способ.
        var button: String {
            switch self {
            case .scanRoom: return "Начать скан"
            case .planPhoto: return "Выбрать план"
            case .drawRoom: return "Нарисовать"
            case .designPhoto, .facade: return "Выбрать фото"
            case .houseOutside: return "Снять дом"
            case .roomBySize: return "Ввести размеры"
            }
        }

        /// Платная работа ИИ — её цена на плитке; nil — бесплатно.
        var work: AIWork? {
            switch self {
            case .planPhoto: return .planPhoto
            case .designPhoto: return .photoDesign
            case .houseOutside: return .houseOutside
            case .facade: return .facade
            case .scanRoom, .drawRoom, .roomBySize: return nil
            }
        }

        /// Нужна камера — разрешение спрашиваем после выбора, а не до.
        var needsCamera: Bool { self == .scanRoom || self == .houseOutside }
    }

    /// С чего начать, когда нужна комната. «Скан комнаты» — на любом iPhone: на Pro снимает датчик, на обычном сразу открывается
    /// «обвести пол» по углам. Пола камера не видит (Mac, симулятор) — «По размерам».
    static func advised(_ phone: Phone) -> Way { phone.tracks ? .scanRoom : .roomBySize }

    /// Четыре способа начать, первый советуем. Квартира и помещение — одинаково, у дома — ещё дом снаружи и фасад.
    static func ways(_ home: Home, phone: Phone) -> [Way] {
        switch home {
        case .house: return [advised(phone), .planPhoto, phone.scans ? .houseOutside : .drawRoom, .facade]
        case .apartment, .invited, .browse: return [advised(phone), .planPhoto, .drawRoom, .designPhoto]
        }
    }
}

// MARK: - Заставка

/// Ролик сборки комнаты — раз в день, в остальные запуски готовая картинка на полсекунды: ждать нечего, данные грузятся сами.
enum LaunchFilm {
    static let key = "splash.filmDay"
    static let still: TimeInterval = 0.5

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func plays(last: String?, now: Date, calendar: Calendar = .current) -> Bool { last != day(now, calendar: calendar) }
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
                String(format: "2. Нажмите название объекта вверху → «Открыть по коду» → введите код %@".tr, code)].joined(separator: "\n")
    }
}
