import Foundation

// MARK: - Первый запуск: кому показать знакомство, что спросить и с чего советовать начать
// Приветствие, линейка ремонта и четыре вопроса: что у вас, что с ремонтом, где он и с чего начнём. Те же способы — на пустом
// «Доме»: чего этот iPhone не умеет, среди них нет. Чистая логика (Tests/FirstRun); что умеет iPhone — FirstRun+Phone.swift.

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

    /// Приветствие → линейка ремонта → «Что у вас?» → «Что с ремонтом?» → «Где ремонт?» → «С чего начнём?».
    enum Page: Int, CaseIterable, Sendable {
        case hello, story, home, stage, city, start

        /// Доля пути на линейке вверху: четыре вопроса. nil — вопросов на странице нет.
        var progress: Double? { rawValue < Page.home.rawValue ? nil : Double(rawValue - Page.story.rawValue) / 4 }
    }

    // MARK: Линейка ремонта: одна комната от голых стен до готовой

    struct Stop: Identifiable, Sendable {
        let id: Int
        /// Русские ключи: под делением, крупно и одной строкой.
        let mark: String, title: String, note: String
    }

    static let stops: [Stop] = [
        ("Стены", "Голые стены", "Ведите пальцем по метру"),
        ("Размеры", "Размеры", "Камера снимает комнату, план готов за 2 минуты"),
        ("Дизайн", "Дизайн", "Та же комната, какой она станет"),
        ("Смета", "Смета", "Сколько стоит каждая вещь и всё вместе"),
        ("Закупка", "Закупка", "Что купить, где дешевле и куда ушли деньги"),
        ("Работы", "Работы", "Мастера, договор, сроки и оплата по этапам"),
        ("Готово", "Готово", "Приняли работу, всё сохранено в одном месте"),
    ].enumerated().map { Stop(id: $0.offset, mark: $0.element.0, title: $0.element.1, note: $0.element.2) }

    /// Насколько открылся слой между делениями `from` и `to`, 0…1, с мягкими краями.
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

        var symbol: String {
            switch self {
            case .apartment: return "building.2"
            case .house: return "house"
            case .premises: return "storefront"
            }
        }

        /// Цель, по которой распознаётся тип следующих объектов (`OnboardingGoal`); nil — подсказки нет.
        var goal: String? { self == .premises ? nil : rawValue }

        /// Тип первого объекта (`ProjectKind`): выбрали «Квартира» — участок, фасад и кровля не мешают.
        var kind: String { rawValue }
    }

    // MARK: «Что с ремонтом?»

    /// От ответа зависит, что предложить первым: до ремонта — комнату, в ремонте — чеки и сроки, под конец — приёмку.
    enum Stage: String, CaseIterable, Identifiable, Sendable {
        case planning, bare, going, finishing

        static let key = "onboarding.stage"
        static var saved: Stage { UserDefaults.standard.string(forKey: key).flatMap(Stage.init(rawValue:)) ?? .planning }
        func save() { UserDefaults.standard.set(rawValue, forKey: Self.key) }

        var id: String { rawValue }

        var title: String {
            switch self {
            case .planning: return "Только планирую"
            case .bare: return "Голые стены"
            case .going: return "Ремонт идёт"
            case .finishing: return "Почти готово"
            }
        }

        var note: String {
            switch self {
            case .planning: return "смета и дизайн"
            case .bare: return "новостройка или всё снято"
            case .going: return "работы и расходы"
            case .finishing: return "приёмка и мебель"
            }
        }

        var symbol: String {
            switch self {
            case .planning: return "pencil.and.ruler"
            case .bare: return "square.split.bottomrightquarter"
            case .going: return "paintbrush"
            case .finishing: return "sofa"
            }
        }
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
        case scanRoom, planPhoto, drawRoom, designPhoto, houseOutside, facade, roomBySize, scanReceipt, schedule, acceptance, newRemark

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
            case .scanReceipt: return "Снять чек"
            case .schedule: return "График"
            case .acceptance: return "Приёмка"
            case .newRemark: return "Снять замечание"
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
            case .scanReceipt: return "расход запишется сам"
            case .schedule: return "сроки и порядок работ"
            case .acceptance: return "проверьте работу и подпишите акт"
            case .newRemark: return "фото, место и срок"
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
            case .scanReceipt: return "Снять чек"
            case .schedule: return "Составить график"
            case .acceptance: return "Проверить работу"
            case .newRemark: return "Снять замечание"
            }
        }

        /// Платная работа ИИ — её цена на плитке; nil — бесплатно.
        var work: AIWork? {
            switch self {
            case .planPhoto: return .planPhoto
            case .designPhoto: return .photoDesign
            case .houseOutside: return .houseOutside
            case .facade: return .facade
            case .scanRoom, .drawRoom, .roomBySize, .scanReceipt, .schedule, .acceptance, .newRemark: return nil
            }
        }

        /// Нужна камера — разрешение спрашиваем после выбора, а не до.
        var needsCamera: Bool { self == .scanRoom || self == .houseOutside }
    }

    /// С чего начать, когда нужна комната. «Скан комнаты» — на любом iPhone: на Pro снимает датчик, на обычном сразу открывается
    /// «обвести пол» по углам. Пола камера не видит (Mac, симулятор) — «По размерам».
    static func advised(_ phone: Phone) -> Way { phone.tracks ? .scanRoom : .roomBySize }

    /// Четыре способа начать, первый советуем. До ремонта — комната; у дома ещё он сам снаружи и фасад. Ремонт уже идёт — рядом с
    /// комнатой чеки и график, под конец первой стоит приёмка.
    static func ways(_ home: Home, _ stage: Stage = .planning, phone: Phone) -> [Way] {
        switch (stage, home) {
        case (.going, _): return [advised(phone), .scanReceipt, .schedule, .planPhoto]
        case (.finishing, _): return [.acceptance, .newRemark, .scanReceipt, advised(phone)]
        case (_, .house): return [advised(phone), .planPhoto, phone.scans ? .houseOutside : .drawRoom, .facade]
        default: return [advised(phone), .planPhoto, .drawRoom, .designPhoto]
        }
    }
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
