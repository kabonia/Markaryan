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

    /// Новый снимок: что на нём и что с ним сделать — заново, стиль остаётся (примеряют один стиль на разные комнаты).
    mutating func newPhoto(room known: PhotoDesignRoom? = nil) {
        room = known
        wishes = ""
        materials = []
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
