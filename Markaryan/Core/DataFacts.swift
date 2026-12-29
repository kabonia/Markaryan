import Foundation

// MARK: - Данные и разрешения: что лежит на iPhone, что — на сервере и сколько, кому видно; что приложение просит у iPhone
// Одна таблица на «Данные и аккаунт», «Как хранятся данные» и «Разрешения»: своих сроков и обещаний на экранах не писать.
// Сроки сверяет с кодом сервера Tests/FirstRun. Сервер стал хранить новое — строка здесь и на странице политики (server/src/pages.js).

enum DataFacts {
    enum Home: CaseIterable, Sendable {
        case phone, server
        /// Русский ключ заголовка.
        var title: String { self == .phone ? "На iPhone" : "На сервере, пока нужно" }
    }

    /// Кому видно; русский ключ.
    enum Seen: String, CaseIterable, Sendable {
        case me = "видите только вы"
        case members = "видят все, кому вы дали код"
        case link = "видит каждый, у кого есть ссылка"
        case operators = "видите вы и оператор"
    }

    struct Fact: Identifiable, Equatable, Sendable {
        let id: String
        let symbol: String
        /// Русские ключи: что это и что о нём важно знать.
        let title: String
        let note: String
        let home: Home
        var seen: Seen? = .me
        /// Сколько лежит на сервере, русский ключ; nil — на iPhone, пока сами не удалите.
        var kept: String? = nil
        /// Срок в днях, как в коде сервера; nil — срока нет.
        var days: Double? = nil

        /// «30 дней · видит каждый, у кого есть ссылка» — уже переведено.
        var line: String { [kept, seen?.rawValue].compactMap { $0?.tr }.joined(separator: " · ") }
    }

    static func facts(_ home: Home) -> [Fact] { all.filter { $0.home == home } }

    static let all: [Fact] = [
        Fact(id: "objects", symbol: "building.2.fill", title: "Объекты: комнаты, деньги, работы",
             note: "Войдёте в аккаунт или дадите код — копия без фото будет и на сервере.", home: .phone),
        Fact(id: "files", symbol: "photo.on.rectangle", title: "Фото, рендеры, прогулки и видео",
             note: "Уходят, только когда вы сами отправите их или дадите ИИ.", home: .phone),
        Fact(id: "contacts", symbol: "person.crop.rectangle.stack", title: "Мастера, магазины и их телефоны",
             note: "По коду видны только те, кого вы отметили «Видно участникам объекта».", home: .phone),
        Fact(id: "memory", symbol: "brain", title: "Память Ники",
             note: "Уходит вместе с вопросом, на сервере не остаётся. Попросите забыть — забудет.", home: .phone),

        Fact(id: "object", symbol: "person.2.fill", title: "Объект, открытый по коду",
             note: "Без фото. Закроете доступ — копия удалится, не менялась год — удалится сама.",
             home: .server, seen: .members, kept: "пока открыт доступ", days: 365),
        Fact(id: "copies", symbol: "person.crop.circle.badge.checkmark", title: "Копии объектов в аккаунте",
             note: "Комнаты, деньги, работы и команда — чтобы открыть их на другом телефоне. Без фото, файлов, смет, участка и «Моих мастеров». Выключается в «Аккаунте».",
             home: .server, kept: "пока вы не удалите аккаунт"),
        Fact(id: "login", symbol: "iphone", title: "Чем вы входите",
             note: "Номер и почту целиком не храним: только отпечаток и последние знаки. Apple и Google сообщают имя и почту.", home: .server, kept: "пока вы не удалите аккаунт"),
        Fact(id: "share", symbol: "link", title: "Ссылка мастеру или подрядчику",
             note: "Размеры, материалы и работы. Бюджета и трат в ней нет.", home: .server, seen: .link, kept: "30 дней", days: 30),
        Fact(id: "crew", symbol: "hammer.fill", title: "Ссылка мастеру: что он прислал",
             note: "Фото и сообщения забирает ваш iPhone, на сервере фото лежат ещё 7 дней. Закроете ссылку — удалится всё; не откроете приложение 60 дней — закроется сама.",
             home: .server, seen: .link, kept: "60 дней", days: 60),
        Fact(id: "people", symbol: "eye.fill", title: "Кто открывал объект и ссылки",
             note: "Имена вошедших по коду, когда они заходили, и сколько раз открывали ссылки. Кто именно открыл ссылку, сервер не знает.",
             home: .server, seen: .members, kept: "пока открыт доступ"),
        Fact(id: "model", symbol: "cube.transparent", title: "Ссылка на 3D‑модель",
             note: "Модель и её снимок.", home: .server, seen: .link, kept: "30 дней", days: 30),
        Fact(id: "proposal", symbol: "signature", title: "Ссылка на предложение",
             note: "Цена, сроки, снимок и подпись заказчика; сколько раз открывали и на чём задержались.", home: .server, seen: .link, kept: "60 дней", days: 60),
        Fact(id: "walk", symbol: "figure.walk", title: "Ссылка на прогулку",
             note: "Кадры, название и имена комнат.", home: .server, seen: .link, kept: "60 дней", days: 60),
        Fact(id: "together", symbol: "figure.2", title: "Гуляем вместе",
             note: "Комнаты с мебелью и отделкой — без денег, фото и адреса. Голос сервер только пересылает.", home: .server, seen: .link, kept: "3 часа", days: 3.0 / 24),
        Fact(id: "vote", symbol: "heart.fill", title: "Выбор семьи",
             note: "Картинки вариантов, примерная цена и сколько у каждого сердечек. Имён не спрашиваем.", home: .server, seen: .link, kept: "60 дней", days: 60),
        Fact(id: "sticker", symbol: "qrcode", title: "Наклейка на щиток",
             note: "Фото стен до отделки и чем отделано — без денег, адреса и телефонов. Закроете страницу — удалится.",
             home: .server, seen: .link, kept: "10 лет", days: 3650),
        Fact(id: "prices", symbol: "tag.fill", title: "Запрос цен мастерам",
             note: "Город, описание, список работ, план и фото, если вы их добавили. Рыночные цены мастерам не показываем.", home: .server, seen: .link, kept: "пока не удалите"),
        Fact(id: "works", symbol: "rectangle.split.2x1", title: "Принятая работа на странице мастера",
             note: "Название, срок, цена и фото «было — стало» — только если вы это отметили. Удалите запрос цен — исчезнет.", home: .server, seen: .link, kept: "пока не удалите"),
        Fact(id: "estimate", symbol: "doc.text.fill", title: "Смета по документам",
             note: "Сами документы удаляются, как только смета готова.", home: .server, kept: "14 дней", days: 14),
        Fact(id: "house", symbol: "house.lodge.fill", title: "Скан дома снаружи",
             note: "Макет — пока не удалите скан, снимки — 7 дней после готовности.", home: .server, kept: "пока не удалите", days: 7),
        Fact(id: "programs", symbol: "doc.zipper", title: "Файлы для программ: IFC и STEP",
             note: "Готовый файл остаётся у вас.", home: .server, kept: "7 дней", days: 7),
        Fact(id: "render", symbol: "photo.fill", title: "Рендер",
             note: "Чтобы повтор после обрыва связи был бесплатным.", home: .server, kept: "3 часа", days: 3.0 / 24),
        Fact(id: "account", symbol: "circle.hexagongrid.fill", title: "Кредиты, покупки и сообщения оператору",
             note: "Под номером установки. Имя и телефон — только если сами написали их оператору.", home: .server, seen: .operators, kept: "пока пользуетесь приложением"),
        Fact(id: "ask", symbol: "sparkles", title: "Вопросы Нике, фото и планы для ИИ",
             note: "Уходят ИИ, который отвечает. Каким — в «Согласии на ИИ».", home: .server, seen: nil, kept: "только на время ответа"),
    ]
}

// MARK: - Разрешения iPhone

/// Что приложение просит у iPhone и зачем — весь список экрана «Разрешения». Спрашиваем один раз, когда понадобилось.
/// Доступ ко всей фототеке не нужен: снимки человек выбирает сам, приложение только сохраняет туда готовое.
enum PhoneAccess: String, CaseIterable, Identifiable, Sendable {
    case camera, notifications, photos, microphone, speech, location

    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .camera: return "Камера"
        case .notifications: return "Уведомления"
        case .photos: return "Фото"
        case .microphone: return "Микрофон"
        case .speech: return "Распознавание речи"
        case .location: return "Геопозиция"
        }
    }

    var note: String {
        switch self {
        case .camera: return "скан, фото работ, чеки"
        case .notifications: return "платежи, сроки, закупка, готовое"
        case .photos: return "чтобы сохранять рендеры и видео в «Фото»"
        case .microphone: return "чтобы говорить с Никой"
        case .speech: return "чтобы Ника понимала вашу речь"
        case .location: return "по кнопке: город и место участка"
        }
    }

    var symbol: String {
        switch self {
        case .camera: return "camera"
        case .notifications: return "bell"
        case .photos: return "photo"
        case .microphone: return "mic"
        case .speech: return "waveform"
        case .location: return "location"
        }
    }

    /// Под этим именем в настройках проекта лежит пояснение для окна iOS. Нет пояснения — iOS закрывает приложение в момент
    /// запроса (проверяет Tests/FirstRun). Уведомлениям оно не нужно.
    var usageKey: String? {
        switch self {
        case .camera: return "NSCameraUsageDescription"
        case .notifications: return nil
        case .photos: return "NSPhotoLibraryAddUsageDescription"
        case .microphone: return "NSMicrophoneUsageDescription"
        case .speech: return "NSSpeechRecognitionUsageDescription"
        case .location: return "NSLocationWhenInUseUsageDescription"
        }
    }

    /// «Не просим»: русские ключи.
    static let never = ["Снимки выбираете сами — доступ ко всем фото не просим", "Контакты не нужны: мастеров зовём ссылкой"]
}
