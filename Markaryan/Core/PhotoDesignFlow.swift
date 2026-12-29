import Foundation

// MARK: - «Дизайн по фото»: что выбрано, чего не хватает и чем станет главная кнопка
// Правила отдельно от экрана — Tests/PhotoDesign.

/// Всё, от чего зависит картинка.
struct PhotoDesignChoice: Equatable {
    var mode: PhotoDesignMode = .redesign
    /// Что на фото. Спрашивается для каждого нового снимка: прошлый ответ («Кухня») к спальне не подходит.
    var room: PhotoDesignRoom?
    var style: String?
    /// Сразу пять стилей на одном фото — листать и оставить любимый.
    var several = false
    var wishes = ""
    var keep: Set<String> = []
    /// Свои материалы: что и куда.
    var materials: [String] = []

    var cleanWishes: String { wishes.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Чего не хватает до запуска, русский ключ; nil — можно рисовать.
    var missing: String? {
        if room == nil { return "Выберите, что на фото" }
        if mode == .redesign, style == nil, !several { return "Выберите стиль" }
        if mode == .refine, style == nil, cleanWishes.isEmpty { return "Напишите, что изменить, или выберите стиль" }
        return nil
    }

    /// Что нарисует главная кнопка: пять стилей (у фото уже есть часть — только недостающие) или одна картинка.
    func styles(made: [String]) -> [String?] {
        guard mode == .redesign, several else { return [style] }
        let five = PhotoStyles.five(first: style), left = PhotoStyles.missing(five, made: made)
        // Все пять уже нарисованы, а выбор поменяли — рисуем заново.
        return left.isEmpty ? five : left
    }

    /// «Ещё вариант» — одна картинка в показанном стиле, а не все пять заново.
    mutating func oneMore(shown: String?) {
        several = false
        if mode == .redesign, let shown { style = shown }
    }

    /// Новый снимок: что на нём и что с ним сделать — заново, стиль остаётся (примеряют один стиль на разные комнаты).
    mutating func newPhoto(room known: PhotoDesignRoom? = nil) {
        room = known
        wishes = ""
        materials = []
    }
}

/// Одна картинка запуска — такой, какой её просили. Не вышла — лежит в записи дизайна: «Повторить», и после перезапуска тоже,
/// просит именно её, а готовый ответ сервера забирает без второй оплаты.
struct PhotoDesignAsk: Codable, Equatable {
    /// Что рисуем: «source», «source+» — осветлённое фото, «v2.jpg» — готовый вариант.
    var name: String
    var room: PhotoDesignRoom
    var mode: PhotoDesignMode
    var style: String?
    /// Стиль, под которым записать готовое: правка словами остаётся в стиле своей картинки.
    var label: String?
    /// Как написал человек.
    var wishes: String
    /// Что не трогать, по‑английски.
    var keep: [String]
    /// Свои материалы: что и куда.
    var samples: [String]

    /// По этим словам повтор узнаёт прежний запрос.
    var words: [String] { [name, room.rawValue, mode.rawValue, style ?? "", wishes] + keep + samples }
}

/// Какие варианты уйдут в ссылку для семьи: сервер берёт не больше пяти — любимый и последние, по порядку.
enum FamilyChoice {
    static let limit = 5
    static func pick(_ versions: [String], kept: String?) -> [String] {
        guard versions.count > limit else { return versions }
        let last = versions.suffix(limit)
        guard let kept, versions.contains(kept), !last.contains(kept) else { return Array(last) }
        return [kept] + last.dropFirst()
    }
}

extension PhotoDesignRoom {
    /// Комната уже известна (открыли из неё) — не спрашиваем. Для магазина, гаража и прочего — «Другое».
    init(_ kind: RoomKind) {
        switch kind {
        case .bathroom: self = .bathroom
        case .kitchen: self = .kitchen
        case .bedroom: self = .bedroom
        case .kids: self = .kids
        case .hall: self = .hall
        case .living: self = .living
        case .office, .garage, .shop, .cafe, .warehouse, .other: self = .other
        }
    }
}

/// Главная кнопка внизу: одна жёлтая, и она — следующее дело.
enum PhotoDesignStep: Equatable {
    /// Фото нет: снять или взять.
    case photo
    /// Фото есть, картинки ещё нет.
    case draw
    /// Вариантов несколько, любимый ещё не выбран: «Оставить «Лофт»».
    case keep
    /// Картинка готова: отправить; рядом белая «Ещё вариант».
    case send
    /// Картинка готова, но выбор поменяли: жёлтая — нарисовать по‑новому.
    case redraw
    /// Рисуем.
    case wait

    static func now(hasPhoto: Bool, drawing: Bool, results: Int, made: PhotoDesignChoice?, choice: PhotoDesignChoice, kept: Bool = true) -> PhotoDesignStep {
        guard hasPhoto else { return .photo }
        if drawing { return .wait }
        guard results > 0 else { return .draw }
        // `made` нет — дизайн открыт из прошлых: сравнивать не с чем, пока не тронули выбор.
        guard let made, made != choice else { return kept || results < 2 ? .send : .keep }
        return .redraw
    }
}
