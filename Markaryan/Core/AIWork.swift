import Foundation

// MARK: - Платные работы ИИ: одно слово на всё приложение
// Название здесь — то же, что на плитке и на кнопке, в списке цен и в «На что ушли кредиты». Новая платная функция — новая
// строка здесь: цена (Core/AIPrices.swift), история и подсказки возьмут её отсюда сами. Только Foundation.

enum AIWork: String, CaseIterable, Codable, Identifiable, Sendable {
    // Дизайн
    case photoDesign, facade, roomDesign, render, photo360, house360, walkVideo
    // Обмер
    case planPhoto, roomSize, houseOutside, scanDetails, parcel
    // Деньги
    case smeta, quoteCheck, materialPrices, receipt, photoCount
    // Работы и материалы
    case defects, fixCheck, ownMaterial, similar
    // Остальное
    case picture, photoQuestion, question
    /// «Построить словами» в живой студии.
    case yardBuild

    var id: String { rawValue }

    /// Русский ключ (экран переводит `.tr`) — слово с плитки и с кнопки.
    var title: String {
        switch self {
        case .photoDesign: return "Дизайн по фото"
        case .facade: return "Фасад дома"
        case .roomDesign: return "Дизайн комнаты"
        case .render: return "Рендер"
        case .photo360: return "Фото 360°"
        case .house360: return "Дом в 360°"
        case .walkVideo: return "Видеоролик прогулки"
        case .planPhoto: return "План по фото"
        case .roomSize: return "Размеры по фото"
        case .houseOutside: return "Дом снаружи"
        case .scanDetails: return "Детали комнаты по скану"
        case .parcel: return "Выписка на участок"
        case .smeta: return "Смета по документам"
        case .quoteCheck: return "Проверить смету мастера"
        case .materialPrices: return "Цены материалов"
        case .receipt: return "Снять чек"
        case .photoCount: return "Посчитать штуки"
        case .defects: return "Замечания по фото"
        case .ownMaterial: return "Свой материал"
        case .fixCheck: return "Проверка исправления"
        case .similar: return "Найти такую же"
        case .picture: return "Картинка по описанию"
        case .photoQuestion: return "Вопрос с фото"
        case .question: return "Вопросы Нике"
        case .yardBuild: return "Постройка по словам"
        }
    }

    /// Что получит человек — строкой под названием в списке цен (русский ключ).
    var note: String {
        switch self {
        case .photoDesign: return "одна картинка в выбранном стиле"
        case .facade: return "одна картинка дома с новым фасадом"
        case .roomDesign: return "мебель, отделка и цвета по размерам комнаты"
        case .render: return "одна картинка, похожая на фото"
        case .photo360: return "одно место, вид во все стороны"
        case .house360: return "вид дома со всех сторон"
        case .walkVideo: return "цена по длине — покажем до съёмки"
        case .planPhoto: return "комнаты, стены, двери и окна с картинки"
        case .roomSize: return "длина, ширина и высота по снимку"
        case .houseOutside: return "макет с размерами стен и крыши"
        case .scanDetails: return "плинтусы, трубы и розетки со снимков"
        case .parcel: return "площадь, вид использования и углы с фото выписки"
        case .smeta: return "цена по числу позиций — покажем до запуска"
        case .quoteCheck: return "каждая строка — с ценой рынка"
        case .materialPrices: return "до 25 позиций со ссылками"
        case .receipt: return "сумма и товары, если на чеке нет кода"
        case .photoCount: return "по фото: сколько штук на снимке"
        case .defects: return "что исправить — с местом на снимке"
        case .ownMaterial: return "плитка или обои с вашего фото"
        case .fixCheck: return "сравнить два фото: было и стало"
        case .similar: return "похожие вещи в магазинах с ценой и размером"
        case .picture: return "одна картинка по словам"
        case .photoQuestion: return "Ника посмотрит на снимок"
        case .question: return "голосом или текстом, с ответом вслух"
        case .yardBuild: return "модель и цена любой постройки для участка"
        }
    }

    /// SF Symbol строки в ценах и в истории.
    var symbol: String {
        switch self {
        case .photoDesign: return "camera.filters"
        case .facade: return "building.2.fill"
        case .roomDesign: return "paintpalette.fill"
        case .render, .picture: return "photo.fill"
        case .photo360: return "pano.fill"
        case .house360: return "house.fill"
        case .walkVideo: return "film.fill"
        case .planPhoto: return "doc.viewfinder"
        case .roomSize: return "ruler.fill"
        case .houseOutside: return "house.lodge.fill"
        case .scanDetails: return "viewfinder"
        case .parcel: return "map.fill"
        case .smeta: return "doc.text.fill"
        case .quoteCheck: return "doc.text.magnifyingglass"
        case .materialPrices: return "tag.fill"
        case .receipt: return "doc.plaintext.fill"
        case .photoCount: return "number"
        case .defects: return "exclamationmark.bubble.fill"
        case .ownMaterial: return "square.grid.3x3.fill"
        case .fixCheck: return "checkmark.seal.fill"
        case .similar: return "cart.fill"
        case .photoQuestion: return "camera.viewfinder"
        case .question: return "bubble.left.fill"
        case .yardBuild: return "hammer.fill"
        }
    }

    // MARK: За что платят

    /// Чем оплачивается работа. Виды (`kinds`) — ключи прайса сервера; кадры — картинки одного движка.
    enum Cost: Equatable, Sendable {
        case kinds([String])
        case frames(Int)
        /// Цена зависит от длины или размера — её покажет сам экран до запуска.
        case atLaunch
        /// Вопрос Нике: бесплатные в день, дальше кредит за ответ.
        case question
    }

    var cost: Cost {
        switch self {
        // По вашему фото — одна картинка без сверки со стенами; рендер комнаты сверяется и может перерисоваться.
        case .photoDesign, .facade: return .kinds(["imageEdit"])
        case .picture: return .kinds(["image"])
        case .render: return .frames(1)
        case .photo360: return .frames(Self.photo360Frames)
        case .house360, .walkVideo: return .atLaunch
        case .roomDesign, .planPhoto, .yardBuild: return .kinds(["json"])
        case .roomSize, .receipt, .photoCount, .defects, .fixCheck, .scanDetails, .parcel, .photoQuestion: return .kinds(["vision"])
        case .houseOutside: return .kinds(["houseScan"])
        case .smeta: return .kinds(["smeta"])
        case .quoteCheck: return .kinds(["vision", "priceEstimate25"])
        case .materialPrices: return .kinds(["priceEstimate25"])
        case .ownMaterial: return .kinds(["material"])
        // Узнать вещь по снимку, потом найти похожие: одна позиция поиска цен.
        case .similar: return .kinds(["material", "priceEstimate25"])
        case .question: return .question
        }
    }

    /// Одно место «Фото 360°» — шесть картинок: вперёд, назад, влево, вправо, вверх, вниз.
    static let photo360Frames = 6

    /// Что показывать в списке цен экрана «Кредиты» и в каком порядке: сначала то, с чего начинают. Служебное (детали скана,
    /// картинка по словам, вопрос с фото) — на своих экранах, не в списке.
    static let priceList: [AIWork] = [.photoDesign, .planPhoto, .roomDesign, .render, .photo360, .walkVideo, .facade, .houseOutside, .parcel,
                                      .smeta, .quoteCheck, .materialPrices, .receipt, .photoCount, .roomSize, .defects, .fixCheck, .ownMaterial, .yardBuild, .similar, .question]

    // MARK: Узнать работу по запросу и по истории

    /// Инструмент запроса (`toolName` в `AIEngine.structured`) → работа.
    init?(tool: String) {
        switch tool {
        case "floor_plan": self = .planPhoto
        case "design_proposal": self = .roomDesign
        case "count_result": self = .photoCount
        case "receipt": self = .receipt
        case "quote": self = .quoteCheck
        case "room_size": self = .roomSize
        case "defects": self = .defects
        case "remark_fix": self = .fixCheck
        case "land_plot": self = .parcel
        case "yard_model": self = .yardBuild
        case "trouble": self = .photoQuestion
        default: return nil
        }
    }

    /// Инструмент сервера, у которого своя модель и цена (`BillingMe.toolCredits`); nil — цена по виду запроса.
    var tool: String? {
        switch self {
        case .photoCount: return "count_result"
        case .planPhoto: return "floor_plan"
        case .receipt: return "receipt"
        case .quoteCheck: return "quote"
        case .defects: return "defects"
        case .fixCheck: return "remark_fix"
        case .yardBuild: return "yard_model"
        default: return nil
        }
    }
    /// Больше всего снимков в одном запросе: цена на кнопке — не меньше той, что спишется.
    var photos: Int { self == .quoteCheck || self == .defects ? 4 : self == .fixCheck ? 2 : 1 }

    /// Ключ задачи запроса («photodesign:…», «live360:…», «quote:…») → работа.
    init?(requestKey: String?) {
        switch requestKey?.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? "" {
        case "photodesign": self = .photoDesign
        case "facade": self = .facade
        case "live360", "street360": self = .photo360
        case "house", "house360", "housephotos": self = .house360
        case "walk": self = .walkVideo
        case "render", "design": self = .render
        // Сохранённые результаты: у поиска цен внутри проверки сметы ключ проверки — в истории это одна работа.
        case "quote": self = .quoteCheck
        case "count": self = .photoCount
        case "sizes": self = .roomSize
        case "parcel": self = .parcel
        case "prices": self = .materialPrices
        case "similar": self = .similar
        default: return nil
        }
    }

    /// Вид из прайса сервера → работа (для записей без подробностей); разбор фото без уточнения — nil.
    init?(kind: String) {
        switch kind {
        case "imageEdit": self = .render
        case "image": self = .picture
        case "json": self = .roomDesign
        case "smeta": self = .smeta
        case "houseScan": self = .houseOutside
        case "priceEstimate": self = .materialPrices
        case "material": self = .ownMaterial
        case "walk": self = .walkVideo
        case "helper", "assistant": self = .question
        default: return nil
        }
    }
}

// MARK: - Для чего запускали

/// Комната, дом, чек — строкой, и где это открыть.
struct AIPlace: Codable, Equatable, Hashable, Sendable {
    /// «Кухня», «Дом снаружи» — как назвал человек (не переводится).
    var title: String
    var planID: UUID? = nil
    var objectID: UUID? = nil
}

/// Запись о запуске (`AILaunchLog`): по ней «На что ушли кредиты» знает слово с кнопки и комнату.
struct AILaunchEntry: Codable, Equatable, Sendable {
    var key: String
    /// `AIWork.rawValue` — строкой: работу, которой эта сборка не знает, список переживёт.
    var work: String
    var place: AIPlace?
    var at: Date
}
