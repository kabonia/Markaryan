import Foundation

// MARK: - «Все функции» живыми карточками
// Семь разделов, в каждом — главное картинками, остальное строками ниже. Имя и слова функции — из каталога (`AppCatalog`), здесь
// только раздел, картинка и то, что у этой функции уже готово в примере «Дом в соснах». Проверка — Tests/Search.

/// Раздел «Всех функций» — для чего человек пришёл, а не вкладка, где функция живёт.
enum LiveSection: String, CaseIterable, Identifiable, Sendable {
    case measure, design, house, money, materials, works, help

    var id: String { rawValue }
    /// Русский ключ.
    var title: String {
        switch self {
        case .measure: return "Измерить"
        case .design: return "Увидеть ремонт"
        case .house: return "Дом и участок"
        case .money: return "Деньги"
        case .materials: return "Материалы"
        case .works: return "Мастера"
        case .help: return "Помощь"
        }
    }
}

/// Живая карточка функции.
struct LiveCard: Identifiable, Sendable {
    /// Что на картинке: ролик `shelf-<имя>` или снимок из `DemoRenders`.
    enum Face: Hashable, Sendable { case clip(String), photo(String) }

    let place: AppPlace
    let section: LiveSection
    let face: Face
    /// Что уже готово в примере: крупное слово и пояснение (русские ключи).
    let value: String
    let line: String

    var id: String { place.key }
}

enum LiveCatalog {
    static let cards: [LiveCard] = measure + design + house + money + materials + works + help

    static func cards(_ section: LiveSection) -> [LiveCard] { cards.filter { $0.section == section } }
    static func card(_ place: AppPlace) -> LiveCard? { byPlace[place] }
    private static let byPlace = Dictionary(uniqueKeysWithValues: cards.map { ($0.place, $0) })

    private static func card(_ place: AppPlace, _ section: LiveSection, clip: String, _ value: String, _ line: String) -> LiveCard {
        LiveCard(place: place, section: section, face: .clip(clip), value: value, line: line)
    }
    private static func card(_ place: AppPlace, _ section: LiveSection, photo: String, _ value: String, _ line: String) -> LiveCard {
        LiveCard(place: place, section: section, face: .photo(photo), value: value, line: line)
    }

    private static let measure = [
        card(.scanRoom, .measure, clip: "scan", "48 м²", "гостиная, два окна и 14 предметов"),
        card(.ruler, .measure, clip: "ruler", "4,12 м", "стена в гостиной"),
        card(.planPhoto, .measure, clip: "planfoto", "8 комнат", "поднялись с одного листа"),
        card(.roomByPhotos, .measure, clip: "photomeasure", "3,6 × 4,2 м", "спальня, по одному снимку"),
        card(.drawRoom, .measure, clip: "draw", "12 м²", "кладовая, нарисована пальцем"),
        card(.objectMap, .measure, clip: "apartment", "432 м²", "два этажа, комнаты встали сами"),
        card(.item3D, .measure, clip: "photo3d", "220 × 95 см", "диван из гостиной"),
        card(.pile, .measure, clip: "pile", "6,4 м³", "песок, одна машина"),
        card(.bubbleLevel, .measure, clip: "shield", "0,3°", "полка почти ровная"),
        card(.yardScan, .measure, photo: "live-scan", "15 соток", "158 м забора и 19 деревьев"),
    ]
    private static let design = [
        card(.designPhoto, .design, clip: "dphoto", "5 стилей", "одной и той же гостиной"),
        card(.roomDesign, .design, clip: "render", "3 варианта", "для каждой комнаты, с ценой"),
        card(.tryFinish, .design, clip: "roller", "Дуб", "новый пол на старом фото"),
        card(.studio, .design, clip: "studio", "62 предмета", "расставлены по комнатам"),
        card(.walk, .design, clip: "tour", "19 комнат", "идите, как по настоящему дому"),
        card(.movie, .design, clip: "reel", "35 секунд", "фильм по дому с музыкой"),
    ]
    private static let house = [
        card(.liveHouse, .house, photo: "live-home", "4 погоды", "и три фасада, нажмите справа"),
        card(.buildWords, .house, photo: "live-bath", "3 слова", "и постройка стоит с ценой"),
        card(.xray, .house, photo: "live-xray", "327 м труб", "и 612 м кабеля, это расчёт"),
        card(.facade, .house, clip: "facade", "96 м²", "дерева на весь дом"),
        card(.houseOutside, .house, clip: "house", "11 × 9 м", "стены 5,8 м, крыша 124 м²"),
        card(.parcel, .house, clip: "facadesite", "3 м", "от бани до забора, так можно"),
        card(.networks, .house, clip: "rebar", "14 розеток", "расставлены по мебели"),
        card(.drawings, .house, clip: "template", "58 листов", "каждому мастеру свои"),
    ]
    private static let money = [
        card(.price, .money, clip: "smeta", "31,4 млн ₽", "работы и материалы на весь дом"),
        card(.quoteCheck, .money, clip: "quotecheck", "37 700 ₽", "переплата в двух строках"),
        card(.estimateDocs, .money, clip: "docs", "184 строки", "из двух чертежей и голосового"),
        card(.houseEstimate, .money, clip: "house", "6 этапов", "от фундамента до крыши"),
        card(.comparePrices, .money, clip: "crew", "−22 %", "третий мастер из пяти"),
        card(.scanReceipt, .money, clip: "receipt", "4 380 ₽", "плитка и клей, уже в тратах"),
        card(.payments, .money, clip: "pay", "120 000 ₽", "следующий платёж, с напоминанием"),
        card(.proposal, .money, clip: "send", "3 страницы", "с вашими реквизитами"),
    ]
    private static let materials = [
        card(.shopping, .materials, clip: "cart", "41 покупка", "сначала черновые материалы"),
        card(.compareShops, .materials, clip: "bag", "−8 700 ₽", "если взять в другом магазине"),
        card(.calculators, .materials, clip: "calc", "9 мешков", "клея на пол в санузле"),
        card(.barcode, .materials, clip: "box", "1 секунда", "и покупка отмечена"),
        card(.countPhoto, .materials, clip: "count", "36 досок", "на одном снимке"),
    ]
    private static let works = [
        card(.findMaster, .works, clip: "crew", "5 рядом", "задание уже готово"),
        card(.schedule, .works, clip: "cal", "12 недель", "опаздывает только плитка"),
        card(.tasks, .works, clip: "hammer", "7 дел", "на этой неделе"),
        card(.invite, .works, clip: "send", "3 фото", "прислал мастер сегодня"),
        card(.remarks, .works, clip: "remarks", "2 метки", "на стене в спальне"),
        card(.wallLens, .works, photo: "live-wall", "Кабель", "виден на фото до отделки"),
        card(.comparePlan, .works, clip: "template", "4 см", "стена ушла от проекта"),
        card(.acceptance, .works, clip: "shield", "9 из 12", "работ принято"),
        card(.contracts, .works, clip: "docs", "3 оплаты", "по этапам и с датами"),
        card(.handsFree, .works, clip: "voice", "Шаг 4 из 9", "читает вслух, руки свободны"),
    ]
    private static let help = [
        card(.nika, .help, clip: "nika", "1 фраза", "и открыла, посчитала, записала"),
        card(.passport, .help, clip: "passport", "1 наклейка", "на щиток, за ней весь дом"),
        card(.files, .help, clip: "photo", "214 фото", "найдёт по слову «труба»"),
        card(.whoSees, .help, clip: "team", "3 человека", "мастер не видит деньги"),
    ]

    /// Остальное раздела — строками под карточками. Каждая функция каталога стоит ровно в одном разделе.
    static func rest(_ section: LiveSection) -> [AppFunction] {
        AppCatalog.all.filter { $0.listed && card($0.spot) == nil && home($0) == section }
    }

    /// Раздел функции без своей карточки.
    private static func home(_ item: AppFunction) -> LiveSection {
        switch item.spot {
        case .houseFromRooms, .houseYard: return .house
        case .shopping, .stores, .roomMaterials, .materials, .furniture, .openings, .metalEstimate: return .materials
        default: break
        }
        switch item.section {
        case .measure: return .measure
        case .design: return .design
        case .money: return .money
        case .works: return .works
        case .more: return .help
        }
    }

    // MARK: Пример

    /// Что показать в «Объектах» под карточкой «Дом в соснах»: по одному из главного.
    static let taste: [AppPlace] = [.liveHouse, .xray, .designPhoto, .price, .scanRoom, .wallLens]
}

// MARK: - Главная историями

/// Один экран «Главной»: функция во весь экран, одна строчка и одна кнопка.
enum HomeShow: String, CaseIterable, Identifiable, Sendable {
    case house, scan, styles, seasons, build, check, wall, xray, crew, nika

    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .house: return "Что сделаем?"
        case .scan: return "Снять комнату"
        case .styles: return "Увидеть ремонт"
        case .seasons: return "Дом вживую"
        case .build: return "Сказали и стоит"
        case .check: return "Мастер завысил?"
        case .wall: return "Что внутри стены"
        case .xray: return "Рентген дома"
        case .crew: return "Мастер на связи"
        case .nika: return "Просто скажите"
        }
    }

    var note: String {
        switch self {
        case .house: return "Нажмите окно или листайте"
        case .scan: return "Обошли с телефоном, план готов"
        case .styles: return "Нажмите стиль справа"
        case .seasons: return "Крутите, меняйте фасад и погоду"
        case .build: return "Баня, беседка, бассейн, сразу с ценой"
        case .check: return "Сфотографируйте смету и увидите"
        case .wall: return "Ведите лупу пальцем"
        case .xray: return "Провода и трубы насквозь"
        case .crew: return "Фото работы приходят сами"
        case .nika: return "Ника откроет, посчитает, запишет"
        }
    }

    var button: String {
        switch self {
        case .house: return "Снять комнату"
        case .scan: return "Начать скан"
        case .styles: return "Снять мою комнату"
        case .seasons: return "Открыть студию"
        case .build: return "Сказать, что построить"
        case .check: return "Проверить смету"
        case .wall: return "Открыть лупу"
        case .xray: return "Включить рентген"
        case .crew: return "Позвать мастера"
        case .nika: return "Сказать"
        }
    }

    /// Что открывает кнопка. «Снять комнату» выбирает способ под этот iPhone сама (`FirstRun.advised`).
    var place: AppPlace {
        switch self {
        case .house, .scan: return .scanRoom
        case .styles: return .designPhoto
        case .seasons: return .liveHouse
        case .build: return .buildWords
        case .check: return .quoteCheck
        case .wall: return .wallLens
        case .xray: return .xray
        case .crew: return .findMaster
        case .nika: return .nika
        }
    }

    /// Раздел под кнопкой: «Измерить: ещё 9»; у дома — «Все функции».
    var section: LiveSection? {
        switch self {
        case .house: return nil
        case .scan: return .measure
        case .styles: return .design
        case .seasons, .build, .xray: return .house
        case .check: return .money
        case .wall, .crew: return .works
        case .nika: return .help
        }
    }

    /// За каким окном дома какой экран: порядок окон — `HomePanes.panes`.
    static let windows: [HomeShow] = [.scan, .check, .styles, .seasons, .build, .xray, .crew, .wall, .nika]

    /// Сколько стоит экран, пока человек сам не листает.
    var seconds: Double {
        switch self {
        case .house: return 9
        case .build, .nika: return 10
        default: return 7
        }
    }
}

/// Где мы в историях и листают ли они себя сами.
struct StoryReel: Equatable, Sendable {
    private(set) var index = 0
    /// Человек тронул экран — дальше листает только он.
    private(set) var byHand = false

    var story: HomeShow { HomeShow.allCases[index] }

    mutating func show(_ next: Int) { index = min(max(next, 0), HomeShow.allCases.count - 1) }
    mutating func show(_ story: HomeShow) { show(HomeShow.allCases.firstIndex(of: story) ?? 0) }
    /// Доиграла: следующая, после последней — снова дом.
    mutating func ended() { if !byHand { index = (index + 1) % HomeShow.allCases.count } }
    mutating func hold() { byHand = true }
}
