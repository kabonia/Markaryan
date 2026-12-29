import Foundation

// MARK: - Пока ИИ работает: сколько ждать, можно ли уйти, где будет результат
//
// Одни слова на всё приложение: карточка ожидания, уведомление и «Что сейчас происходит» берут их отсюда. Раньше про одно
// и то же писали по‑разному («не сворачивайте» — а оно доделается и так), а у восьми запусков не говорили ничего.
//   AIWait.roomDesign.text(tr: { $0.tr }).lines → «Обычно 1–2 минуты.» · «Можно уйти с экрана — результат появится
//   в комнате.» · «Приложение можно свернуть — пришлём уведомление.»
// Имена работ — те же, что у цен (AIWork): `AIWait(rawValue: work.rawValue)`. Новая функция ИИ — новая строка здесь.
// Только Foundation (Tests/AIWait).

enum AIWait: String, CaseIterable, Sendable {
    // Дизайн
    case photoDesign, facade, roomDesign, render, photo360, house360, walkVideo, yardBuild
    // Обмер
    case planPhoto, roomSize, houseOutside, scanDetails, parcel
    // Деньги
    case smeta, quoteCheck, materialPrices, shopPrices, receipt, photoCount
    // Работы и материалы
    case defects, fixCheck, photoQuestion, ownMaterial, similar, picture
    // Свои у ожидания: в ценах это тоже «Рендер»
    case renderEdit, roomLook, presentation, housePhotos, stylePreview

    /// Где человек найдёт результат, если уйдёт с экрана.
    enum Place: Sendable {
        case room, files, money, shopping, designs, walk, house, parcel
        /// Останется на этом же экране: можно уйти и вернуться.
        case kept
        /// Результат есть, только пока открыт этот экран.
        case here
    }

    /// Что готово — для уведомления «%@: готово» (русский ключ).
    var title: String {
        switch self {
        case .photoDesign: return "Дизайн по фото"
        case .facade: return "Фасад дома"
        case .roomDesign: return "Дизайн комнаты"
        case .render: return "Рендер"
        case .renderEdit: return "Правка рендера"
        case .roomLook: return "Комната с отделкой"
        case .presentation: return "Дизайн‑презентация"
        case .photo360: return "Фото 360°"
        case .house360: return "Дом в 360°"
        case .housePhotos: return "Картинки дома"
        case .stylePreview: return "Ваша комната в этом стиле"
        case .walkVideo: return "Видеоролик прогулки"
        case .yardBuild: return "Постройка по словам"
        case .planPhoto: return "План по фото"
        case .roomSize: return "Размеры по фото"
        case .houseOutside: return "Макет дома"
        case .scanDetails: return "Детали комнаты по скану"
        case .parcel: return "Выписка на участок"
        case .smeta: return "Смета по документам"
        case .quoteCheck: return "Проверка сметы"
        case .materialPrices: return "Цены материалов"
        case .shopPrices: return "Цены в магазинах"
        case .receipt: return "Чек"
        case .photoCount: return "Счёт по фото"
        case .defects: return "Замечания по фото"
        case .ownMaterial: return "Свой материал"
        case .fixCheck: return "Проверка исправления"
        case .photoQuestion: return "Вопрос с фото"
        case .similar: return "Похожие вещи"
        case .picture: return "Картинка по описанию"
        }
    }

    /// Сколько обычно длится, русский ключ. У прогулки и 360° время зависит от числа комнат — его считает экран (`expected`).
    private var usual: String {
        switch self {
        case .roomSize, .receipt, .photoCount, .defects, .fixCheck, .photoQuestion, .ownMaterial, .scanDetails, .parcel, .photoDesign, .facade, .picture, .stylePreview: return "Обычно до минуты."
        case .planPhoto, .materialPrices, .similar, .yardBuild: return "Обычно до минуты, иногда две."
        case .roomDesign, .render, .renderEdit, .roomLook, .quoteCheck, .presentation, .housePhotos: return "Обычно 1–2 минуты."
        case .houseOutside, .shopPrices: return "Обычно 1–3 минуты."
        case .photo360, .house360, .walkVideo: return "Обычно несколько минут."
        case .smeta: return "Обычно 5–15 минут."
        }
    }

    var place: Place {
        switch self {
        case .roomDesign, .render, .renderEdit, .roomLook, .presentation, .scanDetails, .stylePreview: return .room
        case .quoteCheck, .photoCount, .roomSize, .materialPrices, .picture: return .files
        case .photoDesign, .facade: return .designs
        case .smeta: return .money
        case .shopPrices: return .shopping
        case .walkVideo, .photo360: return .walk
        case .house360, .housePhotos, .houseOutside, .yardBuild: return .house
        case .planPhoto, .defects, .fixCheck, .photoQuestion: return .kept
        case .receipt, .ownMaterial, .similar: return .here
        case .parcel: return .parcel
        }
    }

    /// Считает сервер, а ответ заберёт сам iPhone: приложение можно свернуть. Картинки рисуются кадр за кадром — им оно нужно.
    var worksInBackground: Bool {
        switch self {
        case .roomDesign, .planPhoto, .roomSize, .quoteCheck, .materialPrices, .shopPrices, .receipt, .photoCount, .defects, .fixCheck, .photoQuestion, .smeta, .houseOutside, .parcel, .yardBuild: return true
        default: return false
        }
    }

    /// Кнопка, которая убирает экран задачи: само приложение при этом сворачивать нельзя — и слово «Свернуть» путало.
    static let hideScreen = "Спрятать этот экран"

    // MARK: Слова

    typealias Translate = (String) -> String

    struct Text: Equatable, Sendable {
        /// «Обычно 1–2 минуты.»
        var time: String
        /// «Можно уйти с экрана — результат появится в комнате.»
        var leave: String
        /// «Приложение можно свернуть — пришлём уведомление.»
        var app: String
        var lines: [String] { [time, leave, app] }
        /// Одной строкой — для озвучивания экрана.
        var spoken: String { lines.joined(separator: " ") }
    }

    /// `expected` — сколько секунд займёт именно эта задача, если экран знает (RenderSpeed, `LiveProgress.start(expected:)`).
    /// `place` — если на этом экране результат ложится не туда, куда обычно (цены дома остаются у дома, а не в файлах).
    func text(expected: TimeInterval? = nil, place: Place? = nil, tr: Translate = { $0 }) -> Text {
        Text(time: expected.flatMap { Self.time($0, tr: tr) } ?? tr(usual), leave: tr(Self.leave(place ?? self.place)), app: tr(app))
    }

    private static func leave(_ place: Place) -> String {
        switch place {
        case .room: return "Можно уйти с экрана — результат появится в комнате."
        case .files: return "Можно уйти с экрана — результат появится в «Моих файлах»."
        case .money: return "Можно уйти с экрана — смета появится в «Деньгах»."
        case .shopping: return "Можно уйти с экрана — цены лягут в закупку."
        case .designs: return "Можно уйти с экрана — картинка сохранится здесь и в «Моих рендерах»."
        case .walk: return "Экран можно спрятать — готовое останется в этой прогулке."
        case .house: return "Экран можно спрятать — готовое останется у этого дома."
        case .kept: return "Можно уйти с экрана: вернётесь — результат будет здесь."
        case .parcel: return "Можно уйти с экрана — прочитанное появится в «Участке»."
        case .here: return "Побудьте на этом экране — результат появится здесь."
        }
    }

    private var app: String {
        if worksInBackground { return "Приложение можно свернуть — пришлём уведомление." }
        // Виды снимает сам iPhone, а кадры по ним рисуются и без приложения (Core/FrameCourier.swift).
        if place == .walk { return "Первые минуты не сворачивайте приложение: iPhone снимает виды. Дальше кадры рисуются и без него." }
        return "Не сворачивайте приложение: без него ИИ остановится и продолжит, когда вернётесь."
    }

    /// «Около 12 минут.» — по расчёту экрана; меньше полутора минут — «Около минуты.».
    static func time(_ seconds: TimeInterval, tr: Translate = { $0 }) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        guard seconds >= 90, minutes >= 2 else { return tr(seconds < 45 ? "Обычно до минуты." : "Около минуты.") }
        return String(format: tr("Около %lld мин."), minutes)
    }

    /// Сколько уже идёт: «0:24», «12:05».
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = seconds.isFinite ? max(0, Int(min(seconds, 360_000))) : 0
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    // MARK: Ход по времени — когда настоящего нет

    /// Сколько секунд обычно длится: по ним идёт линейка на карточке ожидания, пока сервер молчит.
    var typical: TimeInterval {
        switch self {
        case .fixCheck: return 10
        case .receipt: return 15
        case .defects, .planPhoto: return 25
        case .photoDesign, .facade, .picture, .stylePreview: return 30
        case .roomSize, .photoQuestion, .ownMaterial, .scanDetails, .parcel: return 40
        case .photoCount: return 45
        case .materialPrices, .similar, .yardBuild: return 60
        case .roomDesign, .render, .renderEdit, .roomLook, .quoteCheck, .presentation, .housePhotos: return 100
        case .houseOutside, .shopPrices: return 120
        case .photo360, .house360, .walkVideo: return 300
        case .smeta: return 600
        }
    }

    /// К обычному сроку линейка почти полная, дальше ползёт всё медленнее и до конца сама не доходит: «готово» скажет ответ.
    static func progress(elapsed: TimeInterval, expected: TimeInterval) -> Double {
        guard elapsed.isFinite, expected.isFinite, elapsed > 0, expected > 0 else { return 0 }
        let part = elapsed / expected
        return part <= 1 ? part * 0.85 : 0.85 + 0.12 * (1 - 1 / part)
    }

    /// Ждут вдвое дольше обычного — сказать, что ничего не сломалось.
    static func isLate(elapsed: TimeInterval, expected: TimeInterval) -> Bool { expected > 0 && elapsed > expected * 2 }
    static let late = "Дольше обычного, но ответ ещё идёт — нажимать заново не нужно."

    /// Живой ролик работы на карточке (`DemoRenders/shelf-<имя>.mp4`) — тот же, что на плитке функции.
    var clip: String {
        switch self {
        case .photoDesign: return "dphoto"
        case .facade: return "facade"
        case .roomDesign: return "magic"
        case .render, .renderEdit: return "render"
        case .roomLook: return "finish"
        case .presentation: return "variants"
        case .photo360: return "tour"
        case .walkVideo: return "reel"
        case .house360, .housePhotos: return "house"
        case .houseOutside: return "housescan"
        case .yardBuild: return "blank"
        case .planPhoto: return "planfoto"
        case .roomSize: return "photomeasure"
        case .scanDetails: return "scan"
        case .parcel: return "facadesite"
        case .smeta: return "smeta"
        case .quoteCheck: return "quotecheck"
        case .materialPrices, .ownMaterial: return "mats"
        case .similar: return "cart"
        case .shopPrices: return "cart"
        case .receipt: return "receipt"
        case .photoCount: return "count"
        case .defects, .fixCheck: return "remarks"
        case .photoQuestion: return "nika"
        case .picture: return "ai"
        case .stylePreview: return "variants"
        }
    }

    // MARK: Узнать работу

    /// По запросу к серверу: адрес и инструмент (`name` в теле `/v1/ai/json`).
    init?(path: String, tool: String?) {
        switch tool {
        case "design_proposal": self = .roomDesign
        case "floor_plan": self = .planPhoto
        case "room_size": self = .roomSize
        case "quote": self = .quoteCheck
        case "receipt": self = .receipt
        case "count_result": self = .photoCount
        case "defects": self = .defects
        case "land_plot": self = .parcel
        case "shop_prices": self = .shopPrices
        case "similar_goods": self = .similar
        case "remark_fix": self = .fixCheck
        case "trouble": self = .photoQuestion
        case "yard_model": self = .yardBuild
        default:
            guard path.hasSuffix("/price-estimate") else { return nil }
            self = .materialPrices
        }
    }

    /// По номеру задачи на плашке (`LiveProgress.start`).
    init?(task id: String) {
        let kinds: [(prefix: String, work: AIWait)] = [
            ("smeta-", .smeta), ("roomdesign-", .roomDesign), ("render-materials-", .roomLook), ("render-", .render), ("design-pres-", .presentation), ("photodesign-", .photoDesign), ("walk-", .walkVideo),
            ("live360-", .photo360), ("street360-", .photo360), ("house360-", .house360), ("housephotos-", .housePhotos),
            ("housepicture-", .housePhotos), ("housescan-", .houseOutside), ("shops-", .shopPrices),
        ]
        guard let found = kinds.first(where: { id.hasPrefix($0.prefix) }) else { return nil }
        self = found.work
    }
}
