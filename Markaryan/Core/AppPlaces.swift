import Foundation
#if canImport(Combine)
import Combine
#else
// Тесты на Linux: Combine там нет, для цепочки страниц хватает пустых замен.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
#endif

// MARK: - Места приложения: что можно открыть, где оно живёт и чем открывается
// Чистая логика без SwiftUI: проверяется на Linux (Tests/AppPlaces). Экраны мест — в Views/PlaceScreen.swift.

/// Страницы нижней панели и их номера `store.tab`. 2 («Дизайн») страницей больше не бывает — `designLegacy`.
enum AppTab: Int, CaseIterable, Sendable {
    case home = 0, objects = 5, money = 1, works = 3, search = 6, profile = 4

    /// Порядок в панели: главная → объекты → деньги → мастера; «Чем помочь?» — шаром Ники справа.
    static let bar: [AppTab] = [.home, .objects, .money, .works]
    /// Старый номер вкладки «Дизайн»: её дело теперь в комнатах объекта. Номер всё ещё ставят ссылки и сохранённое состояние.
    static let designLegacy = 2

    /// Страница для любого номера: чужой номер — «Главная», профиль на узком экране — прежняя вкладка (он — окно).
    static func page(_ raw: Int, last: AppTab, compact: Bool) -> AppTab {
        if raw == designLegacy { return .objects }
        guard let tab = AppTab(rawValue: raw) else { return .home }
        return tab == .profile && compact ? last : tab
    }
}

/// Вкладки страницы комнаты — одно перечисление на приложение.
enum RoomTab: String, CaseIterable, Hashable, Sendable { case dims, design, estimate, works, photos }

/// Чем открывается место: страницей стека, окном снизу, во весь экран (камера, 3D) или сменой вкладки.
enum PlaceShape: Sendable { case page, window, cover, tab }

/// Всё, что можно открыть. Имена — как в каталоге функций (AppCatalog): каталог, слова Ники, адрес готового результата и
/// «Ждут вас» переводятся сюда один к одному. Экран места — в Views/PlaceScreen.swift.
enum AppPlace: Hashable, Sendable {
    /// Вкладка или «Поиск» — с начала.
    case tab(AppTab)

    // Объект и комнаты. `wall` — «Стена А»: комната и номер стены; `house` — номер обмера дома; `file` — ключ вещи из файлов.
    // Экраны одной комнаты: `materialsRoom` — «Сколько купить», `priceRoom` — «Цена этого дизайна», чертежи, электрика и трубы.
    case materialsRoom(UUID), priceRoom(UUID), drawingsRoom(UUID), networksRoom(UUID)
    case room(UUID, RoomTab? = nil), wall(UUID, Int), apartment(UUID), house(String), allRooms, objectMap, repairPath, stage(Int)
    case files, file(String), documents, contracts, contract(UUID), passport, wallSticker, diary, parcel, houseYard, example, allFunctions
    /// Готовый результат функции на примере «Дом в соснах»: ключ её места.
    case exampleResult(String)
    /// «Смотреть все ролики»: с чего начать — id примера (`AppFunction.showcase`); страница, поэтому «Назад» из функции ведёт на тот же ролик.
    case clips(String? = nil)
    // Измерить и добавить комнату. `bubbleLevel` — «Уровень» (горизонт), `level` в «Работах» — «Ровность стен».
    case scanRoom, planPhoto, roomBySize, drawRoom, outlineFloor, roomByPhotos, readyRoom, importRoom
    case houseOutside, houseFromRooms, ruler, area, bubbleLevel, item3D, pile, cameraAccess
    // Дизайн
    case designPhoto, tryFinish, facade, pictures, materials, furniture, openings, variants, ideas
    case studio, studioRoom(UUID), walk, walkRoom(UUID), movie, clientVideo, drawings, networks
    /// Живая студия: дом на участке, «Построить словами», «Рентген дома» и «Снять двор». `wallLens` — «Что внутри стены».
    case liveHouse, buildWords, xray, yardScan, wallLens
    // Деньги. `estimateNetworks` — «Что вошло» сметы, сразу «Электрика» и «Сантехника»: сюда ведёт «В смету» со схемы.
    case spending, estimate, estimateNetworks, savedEstimate(String), estimateDocs, houseEstimate, metalEstimate, price, comparePrices, priceRequest(String), quoteCheck
    case shopping, compareShops, barcode, stores, receipts, scanReceipt, payments, payment(UUID)
    /// `warranties` — «Гарантии», `contributions` — «Кто сколько внёс».
    case warranties, contributions
    case calculators, calculator(String), myCalculations, calculation(UUID), countPhoto, priceSources, priceList, proposal
    // Работы. `newRemark` — «Снять замечание»: комната, если её уже знаем; `contact` — карточка из книги мастеров.
    case schedule, work(UUID), remarks, remark(UUID), newRemark(UUID? = nil), acceptance, acceptRoom(UUID), act(UUID), comparePlan, level
    case reports, report(UUID), team, invite, crewLink(UUID), whoSees, tasks, task(UUID), findMaster, contact(UUID), checklists
    // Окна и их шаги. `object` — открыть объект, `objectCard` — его карточка: имя, копия, архив; `trash` — «Удалённое».
    // `sendTo` — «Отправить» человеку из команды, `sendFile` — один файл: «smeta», «act», «drawings», «report».
    case objects, object(UUID), objectCard(UUID), library(UUID), archive, trash, newObject, joinByCode
    case addRoom, send, sendRoom(UUID), sendTo(UUID), sendFile(String), cad
    /// `inbox` — «Сообщения»: что ждёт решения и что просто знать.
    case inbox
    /// `profileFace` — «Ваше фото»: картинка профиля.
    case profile, profileFace, account, credits, creditsHistory, requisites, settings, city, notifications, nikaSettings, help, support, ticket(String)
    /// `offline` — «Нет интернета», `space` — «Место на iPhone».
    case myFiles, siri, privacy, aiConsent, about, offline, space
    // Ника и ход задачи — поверх всего, прежними способами
    case nika, process(String)
    /// «Ника» — её страница, «Утро за 30 секунд», «Руки заняты», «Что сделала Ника».
    case nikaHome, morning, handsFree, nikaLog
    // Без названной вещи: её выберет навигатор (последняя комната, вся квартира)
    case roomDesign, designPrice, roomMaterials, wholeFlat
    /// Функция витрины по прежнему id: ссылки feature/<id>, голос, инструкции.
    case feature(String)
}

extension AppPlace {
    /// Родная вкладка и чем открывается — вся таблица здесь. Окно ложится на ту вкладку, где человек; вкладка у окна
    /// названа, только если без неё не обойтись («Снять замечание» — в «Работах»).
    var spec: (home: AppTab, shape: PlaceShape) {
        switch self {
        case .tab(let tab): return (tab, .tab)
        // Во весь экран: камера и 3D (обложки уже висят на RootView)
        case .scanRoom, .outlineFloor, .houseOutside, .ruler, .area, .process: return (.home, .cover)
        case .studio, .studioRoom, .walk, .walkRoom, .liveHouse, .buildWords, .xray, .yardScan: return (.objects, .cover)
        // Окна
        case .inbox, .offline, .objects, .objectCard, .library, .archive, .trash, .newObject, .joinByCode, .addRoom, .send, .sendRoom, .sendTo, .sendFile, .cad:
            return (.home, .window)
        case .profile, .profileFace, .account, .credits, .creditsHistory, .requisites, .settings, .city, .notifications, .nikaSettings, .help, .support, .ticket,
             .myFiles, .siri, .privacy, .aiConsent, .about, .space, .nikaHome, .nikaLog: return (.home, .window)
        case .newRemark: return (.works, .window)
        // Страницы. Начатое — над «Объектами», примерить и попробовать — над «Главной».
        case .pictures, .materials, .furniture, .openings, .variants, .movie, .clientVideo, .drawings, .networks, .wallLens: return (.objects, .page)
        case .spending, .estimate, .estimateNetworks, .savedEstimate, .estimateDocs, .houseEstimate, .metalEstimate, .price, .comparePrices, .priceRequest, .quoteCheck,
             .shopping, .compareShops, .barcode, .stores, .receipts, .scanReceipt, .payments, .payment, .warranties, .contributions, .calculators, .calculator, .myCalculations,
             .calculation, .countPhoto, .priceSources, .priceList, .proposal: return (.money, .page)
        case .schedule, .work, .remarks, .remark, .acceptance, .acceptRoom, .act, .comparePlan, .level, .reports, .report, .team, .invite,
             .crewLink, .whoSees, .tasks, .task, .findMaster, .contact, .checklists: return (.works, .page)
        case .materialsRoom, .priceRoom, .drawingsRoom, .networksRoom, .room, .wall, .apartment, .house, .allRooms, .objectMap, .repairPath, .stage,
             .files, .file, .documents, .contracts, .contract, .passport, .wallSticker, .diary, .parcel, .houseYard, .houseFromRooms, .object, .roomDesign, .designPrice,
             .roomMaterials, .wholeFlat: return (.objects, .page)
        case .designPhoto, .tryFinish, .facade, .ideas, .example, .exampleResult, .allFunctions, .clips, .planPhoto, .roomBySize, .drawRoom, .roomByPhotos, .readyRoom,
             .importRoom, .bubbleLevel, .item3D, .pile, .cameraAccess, .nika, .morning, .handsFree, .feature: return (.home, .page)
        }
    }
    /// Родная вкладка: сюда приводят ссылка, Siri, голос и уведомление.
    var home: AppTab { spec.home }
    var shape: PlaceShape { spec.shape }

    /// Окно, шагом которого бывает это место: внутри него — переходом, снаружи — своим окном.
    var partOf: AppPlace? {
        switch self {
        case .objectCard, .library, .archive, .trash, .newObject, .joinByCode: return .objects
        case .cad: return .send
        case .profileFace, .account, .credits, .creditsHistory, .requisites, .settings, .city, .notifications, .nikaSettings, .help, .support, .ticket, .myFiles,
             .siri, .privacy, .aiConsent, .about, .space, .nikaHome, .nikaLog: return .profile
        default: return nil
        }
    }
    /// Следующий шаг окна — внутри него; всё остальное окно закрывает. «Отправить» из комнаты и человеку — то же окно.
    func stays(in window: AppPlace) -> Bool {
        guard let partOf else { return false }
        return partOf == window || partOf == window.partOf || partOf == .send && window.sends
    }
    private var sends: Bool {
        switch self {
        case .send, .sendRoom, .sendTo, .sendFile: return true
        default: return false
        }
    }

    /// Что кладут под место, когда на него прыгают снаружи (ссылка, голос): «Назад» ведёт в комнату, о которой речь, а не
    /// на голую вкладку. Касанию это не нужно — под ним экран, где человек.
    var under: AppPlace? {
        switch self {
        case .materialsRoom(let id), .priceRoom(let id): return .room(id, .estimate)
        case .networksRoom(let id), .wall(let id, _): return .room(id, .dims)
        case .drawingsRoom(let id): return .room(id)
        case .estimateNetworks: return .estimate
        default: return nil
        }
    }

    /// Одно и то же место: комната на другой вкладке — та же комната, второй страницы не нужно.
    var key: String {
        switch self {
        case .room(let id, _): return "room-" + id.uuidString
        case .clips: return "clips"
        default: return String(describing: self)
        }
    }

    /// Страница сверху может показать другую вещь сама, без перехода (комната ⌄ другая комната, стена → соседняя стена).
    func swaps(into other: AppPlace) -> Bool {
        switch (self, other) {
        case (.room, .room), (.apartment, .apartment), (.apartment, .objectMap), (.objectMap, .apartment): return true
        // «Цена этого дизайна», «Сколько купить» ⌄ другая комната.
        case (.priceRoom, .priceRoom), (.materialsRoom, .materialsRoom): return true
        case (.wall(let a, _), .wall(let b, _)): return a == b
        default: return false
        }
    }

    /// Что показать, если просят `wanted`, а открыто это же место: комната без вкладки — остаётся на своей.
    func showing(_ wanted: AppPlace) -> AppPlace {
        if case .room(_, nil) = wanted, case .room = self { return self }
        return wanted
    }

    /// Прежний id — в место, место «последней комнаты» — в саму комнату; нет комнат — «Добавить комнату».
    func resolved(room: UUID?) -> AppPlace {
        switch self {
        // Варианты дизайна живут в самой комнате.
        case .roomDesign, .variants: return room.map { .room($0, .design) } ?? .addRoom
        case .designPrice: return room.map { .priceRoom($0) } ?? .addRoom
        case .roomMaterials: return room.map { .materialsRoom($0) } ?? .addRoom
        case .wholeFlat: return .objectMap
        case .feature(let id): return (Self.old[id] ?? .allFunctions).resolved(room: room)
        default: return self
        }
    }

    /// Прежние id: 34 функции витрины (ссылки, Siri, голос, инструкции) и «maket.…» из знакомства, скана и поиска.
    static let old: [String: AppPlace] = [
        "scan": .scanRoom, "photoRoom": .roomByPhotos, "house": .houseOutside, "ar": .ruler, "photoScan": .item3D, "parcel": .parcel,
        "apartment": .wholeFlat, "houseRooms": .houseFromRooms, "design": .designPhoto, "roomDesign": .roomDesign, "studio": .studio,
        "live360": .walk, "walk": .movie, "reel": .clientVideo, "finish": .tryFinish, "facade": .facade, "materials": .materials,
        "docs": .estimateDocs, "houseEstimate": .houseEstimate, "fullEstimate": .price, "metal": .metalEstimate, "market": .designPrice,
        "calculators": .calculators, "roomMaterials": .roomMaterials, "count": .countPhoto, "purchase": .shopping, "project": .repairPath,
        "receipt": .scanReceipt, "quoteCheck": .quoteCheck, "acceptance": .acceptance, "lidarAcceptance": .comparePlan, "siri": .siri,
        "helper": .nika, "engineering": .networks,
        "maket.search": .tab(.search), "maket.camera": .scanRoom, "maket.planPhoto": .planPhoto, "maket.manual": .roomBySize,
        "maket.demo": .example,
    ]
}

extension AppPlace: Identifiable { var id: String { key } }

// MARK: - Цепочка страниц

/// Страница стека: корень вкладки (`place == nil`), корень окна или открытый экран. Следующий экран — `next`: его держит
/// `navigationDestination(item:)` этой страницы, «Назад» сам обнуляет `next`. Пути (NavigationPath) нет.
@MainActor final class PlacePage: ObservableObject, Hashable, Identifiable {
    enum Step { case pushed, returned, changed, stayed }

    @Published var place: AppPlace?
    @Published var next: PlacePage?
    private(set) weak var below: PlacePage?

    init(_ place: AppPlace? = nil, below: PlacePage? = nil) {
        self.place = place
        self.below = below
    }

    nonisolated static func == (a: PlacePage, b: PlacePage) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// Верхняя страница: её видит человек.
    var top: PlacePage {
        var page = self
        while let next = page.next { page = next }
        return page
    }
    /// Сколько страниц от этой до верхней (вместе с ней).
    var count: Int {
        var n = 1, page = self
        while let next = page.next { page = next; n += 1 }
        return n
    }

    /// Есть ли это место в цепочке, начиная с этой страницы.
    func has(_ wanted: AppPlace) -> Bool {
        var page: PlacePage? = self
        while let found = page {
            if found.place?.key == wanted.key { return true }
            page = found.next
        }
        return false
    }

    /// Открыть место поверх этой страницы. Уже открыто здесь или ниже — вернуться к нему, а не класть копию; «Комната»
    /// сверху показывает другую комнату на месте.
    @discardableResult func open(_ wanted: AppPlace) -> Step {
        var page: PlacePage? = self
        while let found = page {
            if let place = found.place, place.key == wanted.key {
                let here = found.next == nil
                if !here { found.next = nil }
                let shown = place.showing(wanted)
                if shown != place { found.place = shown }
                return here ? (shown == place ? .stayed : .changed) : .returned
            }
            page = found.below
        }
        if let place, place.swaps(into: wanted) {
            next = nil
            self.place = wanted
            return .changed
        }
        next = PlacePage(wanted, below: self)
        return .pushed
    }

    /// Начало этой цепочки: по нему видно, чья страница — вкладки, окна или листа со своим стеком.
    var start: PlacePage {
        var page = self
        while let below = page.below { page = below }
        return page
    }

    /// Закрыть страницы вещей, которых больше нет (сменили объект, удалили комнату): всё от первой такой и выше.
    func close(where gone: (AppPlace) -> Bool) {
        var page = self
        while let next = page.next {
            if let place = next.place, gone(place) { page.next = nil; return }
            page = next
        }
    }
}

// MARK: - Закрыть чужой лист

/// Когда просить UIKit закрыть лист самого экрана (`AppNavigator.closeWindows`). Пока лист выезжает или уезжает, такая
/// просьба теряется молча, поэтому ждём конца движения и, если лист остался, просим ещё раз — а не один раз наугад.
struct SheetCloser {
    /// Шагов ждём, пока лист уйдёт сам — по снятым флагам.
    static let patience = 6
    /// Шагов между просьбами.
    static let pause = 10
    /// Шагов всего (по 40 мс — около трёх секунд).
    static let steps = 75
    private var next = patience

    mutating func asks(step: Int, arriving: Bool, leaving: Bool) -> Bool {
        guard step >= next, !arriving, !leaving else { return false }
        next = step + Self.pause
        return true
    }
}
