import Foundation

// MARK: - Карта приложения: что где лежит
// Одна таблица для всех, кто рассказывает о приложении или открывает экран без касания: инструменты и сводка Ники,
// помощник поддержки, разбор фраз без сети. Имя места — то же слово, что на плитке и в заголовке экрана за ней, поэтому
// переставили экран — правится одна строка здесь, а Ника, поддержка и голос узнают об этом вместе.
// Экранов здесь нет: чем открыть место — последняя часть файла. Проверка — Tests/AppGuide.

enum AppGuide {
    /// Место приложения: функция, список или настройка, у которой есть свой экран.
    struct Place: Equatable, Sendable {
        /// Постоянное имя. У функций витрины — `ShowcaseItem.id` (на него ведут ссылки и Siri), у остальных — своё.
        let id: String
        /// Вкладка, где место живёт (`search` и `profile` — «Поиск» и окно профиля).
        let tab: AssistantTab
        /// Русский ключ и английское имя.
        let ru: String
        let en: String
        /// Полка или окно внутри вкладки: «Измерить», «Добавить комнату». Пусто — видно на вкладке сразу.
        let shelf: String
        /// Что даёт, одной короткой фразой — для помощников: по имени это не всегда ясно.
        let note: String
        /// Как ещё это называют. Падежи и слова «открой», «мои», «раздел» перечислять не нужно (`find`).
        let also: [String]
        /// В открытой студии это слово — о самой студии («материалы», «смета», «рулетка»): место не открываем.
        let studioWord: Bool
    }

    static func place(_ id: String) -> Place? { byID[id] }

    static func place(named text: String) -> Place? { id(named: text).flatMap { byID[$0] } }

    /// id места или «tab.<вкладка>» по id, прежнему id или имени — как его назвал человек или прислал сервер.
    static func id(named text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hit = byID[raw] ?? byID[renamed[raw] ?? ""] { return hit.id }
        // Имя с экрана — раньше id без оглядки на регистр: «Level» — это «Уровень», а не «Ровность стен» (`level`).
        let named = lookup(AssistantVocabulary.words(raw))
        if let named, named.match == .name { return named.id }
        return places.first { $0.id.lowercased() == raw.lowercased() }?.id ?? named?.id
    }

    private static let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Имена тех же мест в каталоге функций и у экранов (`AppPlace`), если они отличаются от id витрины, и прежние id: место слили с другим —
    /// старая ссылка ведёт в то, где оно теперь.
    private static let renamed: [String: String] = [
        "scanRoom": "scan", "roomByPhotos": "photoRoom", "houseOutside": "house", "houseFromRooms": "houseRooms", "wholeFlat": "apartment",
        "objectMap": "apartment", "ruler": "ar", "designPhoto": "design", "tryFinish": "finish", "movie": "walk", "clientVideo": "reel",
        "item3D": "photoScan", "networks": "engineering", "price": "fullEstimate", "estimateDocs": "docs", "metalEstimate": "metal",
        "designPrice": "market", "shopping": "purchase", "receipts": "receipt", "countPhoto": "count", "comparePlan": "lidarAcceptance",
        "repairPath": "project", "nika": "helper",
    ]

    // MARK: Вкладки

    /// Имя вкладки на экране: русский ключ и по‑английски. «Дизайн» — уже не вкладка, но его просят: это дизайн последней комнаты.
    static func name(_ tab: AssistantTab) -> (ru: String, en: String) {
        switch tab {
        case .home: return ("Главная", "Home")
        case .design: return ("Дизайн", "Design")
        case .money: return ("Деньги", "Money")
        case .works: return ("Мастера", "Crew")
        case .search: return ("Чем помочь?", "How can I help?")
        case .profile: return ("Профиль", "Profile")
        case .objects: return ("Объекты", "Projects")
        }
    }

    /// Имя вкладки на языке приложения. У «Главной» и «Мастеров» могут быть свои переводы — ключом «Вкладка «…»».
    static func shown(_ tab: AssistantTab, _ tr: (String) -> String) -> String {
        let ru = name(tab).ru, own = "Вкладка «\(ru)»", translated = tr(own)
        return translated == own ? tr(ru) : translated
    }

    /// Как просят открыть вкладку. «Дом» в открытой студии — вид снаружи, а не главная (`homeInStudio`).
    private static let tabWords: [(AssistantTab, String)] = [
        (.home, "главный экран, на главную, домой, начало, main, main screen, home screen"),
        (.design, "дизайн, студия дизайна, design"),
        (.money, "деньги, финансы, money, finances"),
        (.works, "работы, стройка, работы на объекте, мои мастера, work, works, jobs, construction"),
        (.search, "поиск, поиск по приложению, search"),
        (.profile, "профиль, личный кабинет, кабинет профиля, profile, my profile"),
        (.objects, "мои объекты, мой объект, объект, проект, мой проект, мои проекты, продолжить, где остановился, my project, project, site, проекты, все объекты, список объектов, другой объект, другой проект, другая квартира, сменить объект, сменить проект, "
            + "выбрать объект, my projects, projects, objects, sites, switch project, change project, another project"),
    ]

    // MARK: Места

    /// Порядок: сначала то, что видно на вкладках сразу, потом полки. Им же перечисляем места помощникам и подсказываем имена
    /// распознаванию речи — там помещаются только первые.
    static let places: [Place] = {
        let all = home + design + money + works + search + profile
        return all.filter { $0.shelf.isEmpty } + all.filter { !$0.shelf.isEmpty }
    }()

    /// Полка со способами снять комнату и измерить.
    static let adding = "Добавить комнату"

    private static let home: [Place] = [
        p("apartment", .objects, "Вся квартира", "Whole apartment", "Ещё", "карточка объекта: все комнаты на плане и в 3D",
          "квартира, квартира целиком, весь дом, дом целиком, все помещение, помещение целиком, общий план, план квартиры, план дома, площадь квартиры, "
            + "вся квартира на одном плане, макет, макет объекта, макет квартиры, макет дома, макет во весь экран, apartment, flat, entire apartment, "
            + "apartment plan, whole flat, whole house, project model, apartment model, house model", studioWord: true),
        p("project", .objects, "Путь ремонта", "Renovation path", "Ещё", "шесть этапов, где вы сейчас",
          "этап, этапы, этапы ремонта, этап ремонта, этапы работ, что дальше, что делать дальше, stages, renovation stages, whats next, what's next"),
        p("example", .objects, "Пример: Дом в соснах", "Example: House in the Pines", "", "все функции на готовом доме, бесплатно", "дом в соснах, house in the pines"),
        p("morning", .profile, "Утро за 30 секунд", "Morning in 30 seconds", "Ника", "сводка дня",
          "утренняя сводка, сводка дня, план на день, daily summary, plan for today"),
        p("handsFree", .works, "Руки заняты", "Hands busy", "", "шаги вслух: плитка, краска, обои",
          "без рук, hands free, пошагово, шаги вслух, потекла вода, step by step"),
        p("allFunctions", .home, "Все функции", "All features", "", "каталог с ценами и роликами",
          "функции, что умеет приложение, возможности приложения, каталог функций, список функций, features, all functions, what can the app do"),

        p("addRoom", .objects, "Добавить комнату", "Add room", "Комнаты", "все способы в одном окне",
          "новая комната, еще комната, еще одна комната, добавить еще комнату, добавить еще одну комнату, добавить помещение, новое помещение, "
            + "new room, another room, add another room", studioWord: true),
        p("allRooms", .objects, "Все комнаты", "All rooms", "Комнаты", "найти, перенести, объединить",
          "комнаты, комната, список комнат, мои комнаты, сканы и планы, мои сканы, мои планы, rooms, room, my rooms, list of rooms, scans and plans, my scans",
          studioWord: true),
        p("houseRooms", .objects, "Дом из комнат", "House from rooms", "Все комнаты", "комнаты и этажи — в один дом", "собрать дом, собрать дом из комнат, assemble a house"),

        p("scan", .objects, "Скан комнаты", "Room scan", "Добавить комнату", "камерой, 2 минуты; на обычном iPhone — обвести пол",
          "скан, сканирование, снять комнату, снять комнату камерой, снять квартиру, обмер, обмер комнаты, обмер квартиры, scan, scan room"),
        p("ar", .objects, "Рулетка", "Tape measure", "Добавить комнату", "длина камерой", "ar рулетка, линейка, tape, ruler, ar tape", studioWord: true),
        p("area", .objects, "Площадь", "Area", "Добавить комнату", "рулетка: обвести пол или стену", "измерить площадь, площадь камерой, measure area, measure the area", studioWord: true),
        p("planPhoto", .objects, "План по фото", "Plan from photo", "Добавить комнату", "с бумаги, картинки или PDF",
          "фото плана, план с фото, план по фотографии, план из pdf, план бти, загрузить план, загрузить фото плана, снять план, сфотографировать план, распознать план, "
            + "floor plan photo, photo of a plan, photo of the plan, upload a plan, upload a floor plan, floor plan from photo"),
        p("pile", .objects, "Сколько кубов в куче", "Pile volume", "Добавить комнату", "песок, щебень, грунт: кубы, тонны, машины",
          "кубы в куче, объём кучи, объем кучи, сколько кубов, куча песка, куча щебня, гора песка, гора материала, сколько песка в куче, сверить с накладной, how much is in the pile, "
            + "volume of a pile, sand pile, gravel pile"),
        p("photoScan", .objects, "Предмет в 3D", "Object in 3D", "Добавить комнату", "снять мебель, деталь или двор и измерить",
          "3d копия предмета, 3d модель предмета, скан модели, скан предмета, скан предметов и участка, 3d copy of an object, 3d object, object scan"),
        p("house", .objects, "Дом снаружи", "House exterior", "Добавить комнату", "обойти дом с камерой: стены и крыша",
          "макет дома снаружи, house exterior model, house outside, outside of the house", studioWord: true),

        p("roomBySize", .objects, "По размерам", "By dimensions", "Добавить комнату", "длина, ширина, высота",
          "комната по размерам, ввести размеры, ввести размеры комнаты, ввести размеры вручную, размеры вручную, room by dimensions, "
            + "enter dimensions, enter room dimensions, enter sizes"),
        p("drawRoom", .objects, "Нарисовать комнату", "Draw a room", "Добавить комнату", "пальцем на плане",
          "нарисовать, нарисовать план, нарисовать план комнаты, нарисовать квартиру, нарисовать план квартиры, draw, draw a plan, draw a floor plan", studioWord: true),
        p("outlineFloor", .objects, "Обвести пол камерой", "Trace the floor with the camera", "Добавить комнату", "подойдёт любой iPhone",
          "обвести пол, контур пола, trace the floor, outline the floor"),
        p("photoRoom", .objects, "Размеры по фото", "Size from photo", "Добавить комнату", "по нескольким снимкам комнаты",
          "по фото комнаты, комната по фото, размеры комнаты по фото, измерить по фото, обмер по фото, room from photos, from photos of the room, "
            + "size from photos, measure from photos"),
        p("readyRoom", .objects, "Готовая комната", "Room template", "Добавить комнату", "типовая, уже с мебелью",
          "готовые комнаты, шаблон комнаты, шаблоны комнат, типовая комната, типовая планировка, ready room, room templates"),
        p("importRoom", .objects, "Из файла", "From a file", "Добавить комнату", "план, картинка или копия объекта",
          "комната из файла, загрузить файл, импорт, импорт файла, import, import a file"),

        p("files", .objects, "Фото и файлы", "Photos and files", "Ещё", "всё снятое и сделанное: фото, рендеры, ролики, скрытые работы",
          "фото, фотографии, файлы, файлы объекта, фото объекта, галерея, добавить фото, сделать фото, сфотографировать, снять фото, скрытые работы, photos, files, "
            + "project photos, project files, take a photo, hidden works", studioWord: true),
        p("documents", .objects, "Документы", "Documents", "Ещё", "чертежи, сметы, акты и договоры", "бумаги, мои документы, documents, papers"),
        p("passport", .objects, "Паспорт объекта", "Project profile", "Ещё", "адрес, площадь, погода, гарантия и копия",
          "паспорт, данные объекта, адрес объекта, погода, погода на объекте, гарантия, гарантии, резервная копия, копия объекта, сохранить копию, project passport, "
            + "project address, weather, warranty, backup"),
        p("send", .objects, "Отправить", "Send", "Ещё", "мастеру, заказчику или себе",
          "отправить файлы, отправить файл, отправить план, отправить чертежи, отправить смету, отправить мастеру, отправить чертежи мастеру, отправить мастеру чертежи, "
            + "отправить план мастеру, отправить смету мастеру, отправить мастеру файлы, поделиться, поделиться файлами, экспорт, export, share, share files, "
            + "send files, send a file, send drawings, send the plan, send the estimate", studioWord: true),
        p("contracts", .objects, "Договор с мастером", "Contract with your contractor", "Документы", "сроки, цена и платежи по этапам",
          "договор, договоры, договор подряда, договор на ремонт, добавить договор, составить договор, подписать договор, contract, contracts, make a contract"),
        p("wallSticker", .objects, "Наклейка на щиток", "Panel sticker", "Паспорт объекта", "код на дверцу: что внутри стен",
          "наклейка на щиток, наклейка на щит, код на щиток, qr код, наклейка для мастера, panel sticker, qr code, what is inside the walls"),
        p("diary", .objects, "Дневник", "Diary", "Паспорт объекта", "договорённости с датой",
          "дневник ремонта, журнал, журнал решений, журнал работ, заметки, договоренности, diary, journal, log, notes"),
        p("houseYard", .objects, "Дом и участок", "House and yard", "Ещё", "участок в 3D, фасад и дом снаружи",
          "дача, загородный дом, частный дом, двор, house and yard, country house, exterior"),
        p("parcel", .objects, "Участок", "Lot", "Ещё", "по кадастровому номеру: границы и можно ли строить",
          "участок по егрн, проверить участок, кадастр, кадастровый номер, land plot, parcel, plot, land registry"),
        p("cad", .objects, "Для программ (CAD)", "For CAD software", "Отправить", "DXF, IFC и 3D‑модель",
          "для программ, cad, dxf, ifc, dwg, автокад, экспорт в cad, экспорт в dxf, экспорт в автокад, autocad, export to cad, export to dxf", studioWord: true),

        p("newObject", .objects, "Новый объект", "New project", "Мои объекты", "квартира, дом или помещение",
          "новый проект, добавить объект, добавить проект, новая квартира, новый дом, новый ремонт, еще один объект, добавить еще один объект, добавить квартиру, "
            + "new object, new site, new apartment, new flat, new house, add a project, create a project"),
        p("joinByCode", .objects, "Открыть по коду", "Open by code", "Мои объекты", "объект, которым с вами поделились, или копия из файла",
          "код объекта, ввести код, код приглашения, войти по коду, меня пригласили, присоединиться к объекту, восстановить копию, восстановить объект, "
            + "открыть копию, join by code, enter code, invite code, restore a backup"),
        p("archive", .objects, "Архив", "Archive", "Мои объекты", "убранные объекты: вернуть или удалить",
          "архив объектов, архивные объекты, старые объекты, archive, archived projects, old projects"),

        p("roomMaterials", .objects, "Сколько купить", "How much to buy", "страница комнаты", "плитка, клей и краска",
          "материалы комнаты, сколько материалов, сколько купить материалов, сколько нужно материалов, расход материалов, room materials"),
        p("market", .objects, "Цена этого дизайна", "Price of this design", "страница комнаты", "по магазинам и мастерам города",
          "цена дизайна, стоимость дизайна, сколько стоит дизайн, сколько стоит этот дизайн"),
    ]

    private static let design: [Place] = [
        p("studio", .objects, "3D‑студия", "3D studio", "Ещё", "кнопка «Открыть в 3D»: мебель, стены и отделка",
          "студия, редактор, редактор комнаты, studio, 3d editor", studioWord: true),
        p("liveHouse", .home, "Дом вживую", "Live house", "Все функции", "фасад и погода",
          "живая студия, дом зимой, дом осенью, live house, house in seasons", studioWord: true),
        p("buildWords", .home, "Построить словами", "Build by words", "Все функции", "баня, беседка, бассейн",
          "построить баню, поставить беседку, построить постройку, build a sauna, build by words", studioWord: true),
        p("wallLens", .home, "Что внутри стены", "Inside the wall", "Все функции", "по фото до отделки",
          "заглянуть в стену, лупа, что в стене, look inside the wall, inside the wall"),
        p("xray", .home, "Рентген дома", "House X‑ray", "Все функции", "провода и трубы сквозь стены",
          "рентген, прозрачный дом, провода в стенах, трубы в стенах, покажи рентген, x ray, xray, house x ray, see through walls", studioWord: true),
        p("yardScan", .home, "Снять двор", "Scan the yard", "Все функции", "обойти участок вдоль забора",
          "снять участок, скан двора, скан участка, сканировать двор, сканировать участок, обойти участок, скан террасы, yard scan, scan yard, scan the garden", studioWord: true),
        p("live360", .objects, "Прогулка", "Walkthrough", "Ещё", "пройтись по дому, фото 360°",
          "прогулка по дому, прогулка по квартире, 3d тур, виртуальный тур, фото 360, walk, walk through, house walkthrough, walk through the house, virtual tour, 360 photo", studioWord: true),
        p("roomDesign", .objects, "Сделать дизайн", "Design it", "страница комнаты", "стиль, мебель и цвета по плану комнаты",
          "дизайн комнаты, дизайн квартиры, дизайн проект, дизайн по скану, дизайн по плану, сделать дизайн комнаты, room design, design a room, "
            + "design from scan, make a design", studioWord: true),
        p("variants", .objects, "Варианты", "Options", "страница комнаты", "сравнить дизайны комнаты",
          "варианты дизайна, сравнить варианты, сравнить дизайн, варианты комнаты, design options, variants, compare designs", studioWord: true),

        p("design", .home, "Дизайн по фото", "Design from a photo", "Все функции", "ваша комната в новом стиле",
          "комната в новом стиле, новый стиль, редизайн, сделать дизайн по фото, сфотографировать комнату, design from photo, redesign, restyle my room"),
        p("finish", .home, "Примерить отделку", "Try on finishes", "Все функции", "стены, пол и потолок на вашем фото",
          "примерка, примерка отделки, примерить обои, примерить краску, примерить плитку, try finishes, try paint, try wallpaper"),
        p("facade", .home, "Фасад дома", "House facade", "Все функции", "дом и участок после стройки",
          "фасадиучасток, дизайн фасада, ландшафт, facade, facade and yard, facade design", studioWord: true),
        p("pictures", .objects, "Мои рендеры", "My renders", "Ещё", "все рендеры объекта",
          "рендер, рендеры, последний рендер, готовые рендеры, картинки, готовые картинки, finished pictures, ready images, finished images, pictures, images, "
            + "renders, render", studioWord: true),

        p("materials", .objects, "Материалы", "Materials", "Ещё", "свои обои, плитка, пол и мебель в 3D",
          "мои материалы, свои материалы, своя отделка, свои обои, своя плитка, своя мебель, добавить свои обои, добавить свою мебель, каталог материалов, добавить материал, my materials, own materials", studioWord: true),
        p("furniture", .objects, "Мебель", "Furniture", "Ещё", "каталог и подбор в магазинах",
          "каталог мебели, подобрать мебель, выбрать мебель, furniture catalog, choose furniture", studioWord: true),
        p("openings", .objects, "Окна и двери", "Windows & doors", "Ещё", "виды, размеры и цены", "окна, двери, windows and doors, windows, doors", studioWord: true),
        p("ideas", .home, "Идеи", "Ideas", "Все функции", "интерьеры и стили",
          "идеи дизайна, идеи интерьера, идеи для ремонта, вдохновение, стили, design ideas, inspiration, styles"),

        p("drawings", .objects, "Чертежи", "Drawings", "Ещё", "планы, развёртки и размеры для мастеров",
          "рабочие чертежи, чертежи для мастеров, альбом чертежей, развертки, развертки стен, план с размерами, blueprints, working drawings, wall elevations"),
        p("engineering", .objects, "Электрика и трубы", "Wiring and pipes", "Ещё", "розетки, щиток, вода, отопление",
          "инженерные сети, инженерка, сети, utilities, engineering networks"),
        p("walk", .objects, "Видеоролик", "Video", "Ещё", "фильм по дому с новым дизайном",
          "видеоролик прогулки, видео, видео прогулки, ролик прогулки, фильм по дому, видео дома, видео квартиры, walk video, walkthrough video, video tour", studioWord: true),
        p("reel", .objects, "Видео для заказчика", "Client video", "Видеоролик", "кадры, голос и субтитры", "видео для клиента, ролик для заказчика, ролик для соцсетей"),
    ]

    private static let money: [Place] = [
        p("spending", .money, "На что ушло", "Where the money went", "Ещё", "сумма вверху: статьи, траты и остаток",
          "траты, расходы, потрачено, бюджет, остаток, перерасход, на что ушли деньги, куда ушли деньги, сколько потрачено, сколько уже потрачено, сколько денег потрачено, "
            + "сколько я потратил, сколько я уже потратил, сколько мы потратили, сколько мы уже потратили, сколько уже потратили, сколько потратили, сколько ушло, "
            + "сколько денег ушло, сколько осталось денег, сколько денег осталось, spending, expenses, budget, where did the money go, how much have i spent, "
            + "how much have we spent, how much did i spend"),
        p("estimate", .money, "Смета", "Estimate", "Ещё", "работы и материалы по комнатам, сохранённые сметы",
          "смета квартиры, смета объекта, смета ремонта, смета по комнатам, последняя смета, общая смета, сохраненная смета, сохраненные сметы, сравнить сметы, "
            + "сравнить две сметы, посчитать смету, посчитать смету ремонта, сделать смету, составить смету, make an estimate, calculate the estimate, quote, "
            + "latest estimate, last estimate, saved estimates", studioWord: true),
        p("purchase", .money, "Закупка", "Procurement", "Ещё", "что купить и что уже куплено",
          "список покупок, список закупки, покупки, что купить, что нужно купить, что осталось купить, shopping list, shopping, purchases, what to buy"),
        p("receipt", .money, "Чеки", "Receipts", "Ещё", "все снятые чеки", "сохраненные чеки, saved receipts"),
        p("payments", .money, "Платежи", "Payments", "Ещё", "кому, сколько и когда",
          "оплаты, оплата, график платежей, следующий платеж, ближайший платеж, когда следующий платеж, когда платить, кому платить, сколько осталось заплатить, "
            + "сколько еще платить, сколько еще заплатить, сколько я должен, сколько мы должны, payment schedule, next payment, how much is left to pay"),
        p("scanReceipt", .money, "Снять чек", "Photograph receipt", "Чеки", "фото чека — и трата записана",
          "фото чека, добавить чек, новый чек, сканировать чек, сфотографировать чек, scan a receipt, scan receipt, add a receipt, photograph a receipt, new receipt"),

        p("fullEstimate", .money, "Сколько стоит ремонт", "What the renovation costs", "Посчитать и проверить", "сумма от и до: мои комнаты или по площади",
          "сколько будет стоить ремонт, сколько стоит ремонт квартиры, стоимость ремонта, цена ремонта, посчитать ремонт, посчитать стоимость ремонта, "
            + "смета по площади, типовая смета, how much does a renovation cost, how much does renovation cost, renovation cost, renovation price, estimate by area"),
        p("quoteCheck", .money, "Проверить смету мастера", "Check a tradesman's quote", "Ещё", "где завышено и что забыли",
          "проверить смету, проверка сметы, проверить смету подрядчика, проверить смету бригады, смета мастера, check a quote, check the quote, "
            + "check an estimate, check the estimate"),
        p("comparePrices", .money, "Сравнить цены мастеров", "Compare tradesmen's prices", "Ещё", "запрос нескольким мастерам",
          "сравнить мастеров, сравнить цены, сравнить подрядчиков, сравнить бригады, тендер, тендеры, запросить цены, compare quotes, compare prices, "
            + "compare contractors, tender"),
        p("calculators", .money, "Калькуляторы", "Calculators", "Ещё", "плитка, краска, бетон", "калькулятор, calculator"),
        p("count", .money, "Посчитать штуки", "Count items", "Ещё", "по фото: трубы, доски, арматура",
          "посчитать штуки по фото, счет штук, счет по фото, посчитать по фото, count from photo, count items in a photo"),
        p("houseEstimate", .money, "Смета дома", "Home construction estimate", "Сколько стоит ремонт", "построить дом: фундамент, стены, кровля",
          "сколько стоит дом, сколько стоит построить дом, сколько будет стоить дом, стоимость дома, цена дома, построить дом, house estimate, house cost, cost of a house"),
        p("metal", .money, "Навес, ангар, забор", "Canopy, hangar, fence", "Сколько стоит ремонт", "по размерам",
          "навес, ангар, металлоконструкции, carport, hangar, steel structures"),
        p("docs", .money, "Смета по документам", "Estimate from documents", "Сколько стоит ремонт", "чертежи, ТЗ или Excel",
          "смета по чертежам, смета из excel, смета из pdf, загрузить чертежи, посчитать по чертежам, estimate from drawings, upload drawings"),

        p("barcode", .money, "Штрихкод", "Barcode", "Закупка", "ваше ли это и сколько взять", "сканер штрихкода, сканировать штрихкод, barcode scanner, scan a barcode"),
        p("stores", .money, "Магазины рядом", "Stores nearby", "Закупка", "на карте, с маршрутом", "магазины, строительные магазины, hardware stores"),
        p("compareShops", .money, "Сравнить магазины", "Compare stores", "Ещё", "где список выйдет дешевле",
          "где дешевле, где купить дешевле, где выгоднее, цены в магазинах, сравнить цены в магазинах, compare shops, store prices, where is it cheaper"),

        p("priceSources", .money, "Откуда цены", "Where prices come from", "Ещё", "город, источники и дата",
          "источники цен, откуда берутся цены, откуда вы берете цены, цены города, price sources, where do prices come from"),
        p("myCalculations", .money, "Мои расчёты", "My calculations", "Ещё", "всё, что вы посчитали",
          "расчеты, сохраненные расчеты, история расчетов, calculations, saved calculations"),
        p("priceList", .money, "Прайс работ", "Labor price list", "Ещё", "расценки и ваши цены", "прайс, расценки, цены на работы, цена работ, labor prices, price list"),
        p("proposal", .money, "Предложение заказчику", "Client proposal", "Ещё", "ссылка с ценой и подписью или PDF",
          "коммерческое предложение, кп, предложение клиенту, предложение для заказчика, proposal, commercial proposal"),
    ]

    private static let works: [Place] = [
        p("schedule", .works, "График", "Schedule", "", "сроки и порядок работ",
          "график работ, график ремонта, план работ, сроки, сроки ремонта, календарь, расписание, когда закончат, когда закончим, когда сдача, timeline, work schedule, "
            + "calendar"),
        p("inbox", .works, "Сообщения", "Messages", "Ещё", "что ждёт вас и что прислали мастера",
          "новости, что нового, входящие, что прислал мастер, ждут вас, inbox, news, what's new"),
        p("remarks", .works, "Замечания", "Issues", "Ещё", "что исправить: фото, место и срок",
          "дефекты, список дефектов, недоделки, недочеты, что исправить, remarks, snags"),
        p("acceptance", .works, "Приёмка", "Final walkthrough", "Ещё", "проверьте работу, потом подпишите акт",
          "приемка работ, приемка ремонта, приемка комнаты, начать приемку, принять работу, принять работы, принять ремонт, принять квартиру, проверить ремонт, "
            + "проверить работу, проверить качество, проверить ремонт по фото, найти дефекты, акт, акт приемки, подписать акт, подписать акт приемки, чек лист, "
            + "чек лист приемки, строительные нормы, acceptance, inspection, sign the act, checklist"),
        p("reports", .works, "Отчёты", "Reports", "Ещё", "что сделали за день", "отчет за день, отчет мастера, дневной отчет, фотоотчет, отчет за сегодня, daily report, report"),
        p("team", .works, "Команда", "Team", "Ещё", "мастера, семья и доступ к объекту", "участники, бригада, моя бригада, доступ к объекту, my team"),
        p("tasks", .works, "Задачи", "Tasks", "Ещё", "дела и кто отвечает",
          "дела, список дел, задачи на сегодня, дела на сегодня, задачи на завтра, to do list, todo list, my tasks"),
        p("findMaster", .works, "Найти мастера", "Find a tradesman", "Ещё", "контакты и вызов",
          "поиск мастера, найти бригаду, найти подрядчика, контакты, контакты мастеров, find a contractor, contractor, contractors, craftsman, craftsmen, tradesmen, contacts"),
        p("newRemark", .works, "Снять замечание", "Photograph an issue", "Замечания", "сразу камера, потом комната и слова голосом",
          "добавить замечание, новое замечание, записать замечание, замечание с фото, сфотографировать замечание, сфотографировать дефект, сфотографировать брак, "
            + "добавить дефект, add an issue, new issue, photograph a defect"),
        p("lidarAcceptance", .works, "Сравнить с планом", "Compare with the plan", "Приёмка", "готовая комната против проекта — камерой",
          "сверить с планом, сравнить с проектом, сверка с планом, сверка с проектом, сверить с проектом, отклонения от проекта, compare with the design"),
        p("level", .works, "Ровность стен", "Wall flatness", "Приёмка", "рейкой или камерой",
          "ровность, ровность пола, проверить стены, проверить ровность, проверить ровность стен, кривые стены, floor flatness, check the walls", studioWord: true),
        p("checklists", .works, "Что проверять по ходу ремонта", "What to check as the work goes on", "Приёмка", "до старта и во время работ",
          "что проверять, что проверить, чек листы контроля, контроль работ, what to check"),
        p("invite", .works, "Пригласить", "Invite", "Команда", "близкого, подрядчика или мастера",
          "пригласить мастера, пригласить в объект, пригласить жену, пригласить мужа, пригласить близкого, пригласить подрядчика, дать доступ, открыть доступ, "
            + "поделиться объектом, ссылка мастеру, ссылка для мастера, invite a contractor, invite family, give access, share the project, link for the contractor",
          studioWord: true),
        p("whoSees", .works, "Кто видит объект", "Who can see the project", "Команда", "люди и ссылки: закрыть доступ",
          "кто видит мой объект, кто имеет доступ, у кого есть доступ, кому открыт доступ, закрыть доступ, убрать доступ, who has access, close access, revoke access, "
            + "stop sharing"),
    ]

    private static let search: [Place] = [
        p("bubbleLevel", .objects, "Уровень", "Level", "Добавить комнату", "приложите телефон: ровно или нет",
          "строительный уровень, пузырьковый уровень, лазерный уровень, электронный уровень, spirit level, bubble level", studioWord: true),
    ]

    private static let profile: [Place] = [
        p("profileFace", .profile, "Ваше фото", "Your photo", "", "картинка профиля",
          "аватар, аватарка, фото профиля, сменить фото профиля, моё фото, поменять аватар, avatar, profile photo, profile picture, change my avatar"),
        p("credits", .profile, "Кредиты", "Credits", "", "значок справа вверху: остаток, пакеты, все цены",
          "баланс, пополнить, пополнить баланс, купить кредиты, сколько у меня кредитов, сколько осталось кредитов, сколько кредитов, остаток кредитов, "
            + "пакеты, подписка, тариф, тарифы, цены функций, восстановить покупки, balance, top up, top up balance, buy credits, subscription, plans, pricing, "
            + "how many credits do i have"),
        p("requisites", .profile, "Имя и реквизиты", "Name and company details", "", "для смет, актов и предложений",
          "реквизиты, мои реквизиты, реквизиты компании, логотип, company details, business details"),
        p("settings", .profile, "Настройки", "Settings", "", "единицы, оформление, крупный текст",
          "настройки приложения, единицы, единицы измерения, метры и футы, оформление, тема, темная тема, светлая тема, крупный текст, размер текста, язык, "
            + "язык приложения, units, dark mode, dark theme, appearance, text size, language", studioWord: true),
        p("help", .profile, "Помощь и видеоуроки", "Help and video lessons", "", "",
          "справка, раздел помощи, видеоуроки, видеоурок, уроки, инструкции, инструкция, частые вопросы, как пользоваться, video lessons, lessons, tutorials"),
        p("support", .profile, "Написать нам", "Contact us", "", "отвечает живой человек",
          "написать вам, связаться с вами, сообщить об ошибке, пожаловаться, contact us, report a problem"),
        p("myFiles", .profile, "Мои файлы", "My files", "", "рендеры, ролики и проверки всех объектов", "мои ролики, мои pdf, оплаченные файлы, история файлов, paid files"),
        p("siri", .profile, "Siri и виджеты", "Siri & Widgets", "", "", "сири, виджет, виджеты, быстрые команды, siri, siri and widgets, widgets, shortcuts"),
        p("account", .profile, "Аккаунт", "Account", "", "вход, номер, почта",
          "аккаунт, мой аккаунт, войти, вход, войти в аккаунт, выйти из аккаунта, регистрация, зарегистрироваться, account, sign in, log in, log out, sign out"),
        p("privacy", .profile, "Данные и аккаунт", "Data and account", "", "согласие на ИИ, копия и удаление",
          "удалить аккаунт, удалить данные, удалить мои данные, конфиденциальность, персональные данные, delete account, "
            + "delete my account, privacy"),
        p("about", .profile, "О приложении", "About", "", "версия и документы", "версия, версия приложения, о программе, политика, about the app, version"),
        p("helper", .profile, "Ника", "Nika", "", "шар справа внизу: говорить или написать", "помощник, голосовой помощник, assistant, voice assistant"),
        p("creditsHistory", .profile, "На что ушли кредиты", "Where my credits went", "Кредиты", "списания, возвраты и покупки",
          "история кредитов, списания кредитов, куда ушли кредиты, куда делись кредиты, credit history, where did my credits go"),
        p("city", .profile, "Город", "City", "Настройки", "от него зависят цены", "мой город, сменить город, выбрать город, город и цены, change city, my city"),
        p("nikaSettings", .profile, "Голос Ники", "Nika's voice", "Настройки", "голос, имя, что помнит и что видит",
          "настройки ники, настройки голоса, голос помощника, память ники, что ты помнишь, что ты обо мне помнишь, что ты видишь, voice settings, nika settings, "
            + "assistant settings"),
        p("notifications", .profile, "Уведомления", "Notifications", "Настройки", "", "напоминания, reminders"),
        p("aiConsent", .profile, "Согласие на ИИ", "AI consent", "Данные и аккаунт", "что видит ИИ и как его выключить",
          "отозвать согласие, выключить ии, отключить ии, запретить ии, turn off ai, disable ai"),
    ]

    private static func p(_ id: String, _ tab: AssistantTab, _ ru: String, _ en: String, _ shelf: String, _ note: String, _ also: String,
                          studioWord: Bool = false) -> Place {
        Place(id: id, tab: tab, ru: ru, en: en, shelf: shelf, note: note, also: list(also), studioWord: studioWord)
    }

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

// MARK: - Место словами: «где мои чеки», «открой график», «покажи замечания по кухне»

extension AppGuide {
    /// Насколько точно названо место: свои комнаты и объекты с тем же словом важнее всего, кроме имени на экране.
    enum Match: Equatable, Sendable {
        /// Имя, как оно стоит на экране: «Смета», «Сравнить магазины», «Дом».
        case name
        /// Как ещё это называют: «бюджет», «фото чека», «мои чеки».
        case word
        /// Место с хвостом после «открой»: «покажи чеки за август».
        case tail
    }

    /// Что открыть по словам фразы (`AssistantVocabulary.words`): id места или «tab.<вкладка>».
    static func find(_ words: [String], studio: Bool = false) -> String? { lookup(words, studio: studio)?.id }

    /// То же и насколько точно место названо. Оно должно быть названо целиком — «дизайн по фото», «дизайна по фото», «где дизайн
    /// по фото»; лишнее слово («дизайн по фото кухни») — уже не оно, кроме хвоста с предлогом после «открой»: «открой график на
    /// эту неделю».
    /// - Parameter studio: открыта студия: слова о ней самой («материалы», «смета») — не места.
    static func lookup(_ words: [String], studio: Bool = false) -> (id: String, match: Match)? {
        guard let hit = sought(words, studio: studio) else { return nil }
        // «Найди мастера по плитке» — искать нового, а не открыть вкладку «Мастера».
        return hit.id == tabID(.works) && words.contains(where: hiring.contains) ? ("findMaster", hit.match) : hit
    }

    private static let hiring: Set<String> = ["найди", "найти", "найдите", "ищу", "искать", "find"]

    private static func sought(_ words: [String], studio: Bool) -> (id: String, match: Match)? {
        guard let first = words.first, words.count <= 12 else { return nil }
        func exact(_ list: ArraySlice<String>) -> (id: String, match: Match)? {
            index[key(list)].flatMap { studio && isStudioWord($0.id) ? nil : ($0.id, $0.shown ? .name : .word) }
        }
        /// Как названо, а если такого имени нет — без «мои», «список», «раздел»: «мои файлы» и «файлы» — разные места, «мои чеки»
        /// и «чеки» — одно.
        func named(_ list: ArraySlice<String>) -> (id: String, match: Match)? {
            exact(list) ?? exact(list.filter { !quiet.contains($0) }[...]).map { ($0.id, .word) }
        }
        // «Это дом», «у меня магазин» — об объекте, а не просьба открыть; «у кого есть доступ» — имя места целиком.
        if ["это", "у", "this", "it", "it's", "its"].contains(first) { return exact(words[...]) }
        // Сколько слов «открой», «где», «в раздел» стоит впереди: пробуем с ними и без них.
        let lead = words.firstIndex { !leading.contains($0) } ?? words.count
        let asked = words[..<lead].contains(where: opening.contains)
        // «Как открыть чеки» — открываем; «как сканировать комнату» — вопрос, как это делается.
        if ["как", "how"].contains(first), !asked { return exact(words[...]) }
        for skip in 0...min(lead, words.count - 1) {
            if let hit = exact(words[skip...]) { return hit }
        }
        if let hit = named(words[...]) { return hit }
        // Хвост — только за прямой просьбой открыть и без чисел: «бюджет на кухню 500 тысяч» — это бюджет, а не экран. «Покажи дом
        // в 3D», «в студии» — просят вид, а не место.
        guard asked, !words.contains(where: { Double($0) != nil || views.contains($0) }) else { return nil }
        let rest = words[lead...]
        for end in rest.indices.dropFirst().reversed() where tails.contains(rest[end]) {
            if let hit = named(rest[..<end]) { return (hit.id, .tail) }
        }
        return nil
    }

    /// Это в открытой студии и так перед глазами: дом, комнаты, их размеры. Ради них её не закрываем и по прямой просьбе.
    static func isInStudio(_ id: String) -> Bool { [homeInStudio, tabID(.home), "apartment", "allRooms", "drawRoom", "area", "ar", "level", "bubbleLevel", "house"].contains(id) }

    private static func isStudioWord(_ id: String) -> Bool { [homeInStudio, tabID(.design), tabID(.search)].contains(id) || byID[id]?.studioWord == true }

    /// Ключ — основы слов по порядку, без служебных: «Фото и файлы» = «фото, файлы», «чеков» = «чеки».
    private static func key(_ words: ArraySlice<String>) -> String {
        words.filter { !glue.contains($0) }.map { word in
            let form = forms[word] ?? word
            // Английское множественное: «receipts» = «receipt».
            if form.count > 3, form.last == "s", form.dropLast().last != "s", form.allSatisfy(\.isASCII) { return String(form.dropLast()) }
            return AssistantVocabulary.stem(form)
        }.joined(separator: " ")
    }

    /// Имя → место; `shown` — это имя стоит на экране.
    private static let index: [String: (id: String, shown: Bool)] = {
        var map: [String: (id: String, shown: Bool)] = [:]
        func add(_ name: String, _ id: String, shown: Bool) {
            let key = key(plain(name)[...])
            if !key.isEmpty, map[key] == nil { map[key] = (id, shown) }
        }
        for tab in AssistantTab.allCases {
            add(name(tab).ru, tabID(tab), shown: true)
            add(name(tab).en, tabID(tab), shown: true)
        }
        for place in places { for name in [place.ru, place.en] { add(name, place.id, shown: true) } }
        for place in places { for name in place.also { add(name, place.id, shown: false) } }
        for (tab, names) in tabWords { for name in list(names) { add(name, tabID(tab), shown: false) } }
        // «Дом» и «house»: в студии — вид снаружи, вне её — главная.
        for word in ["дом", "house"] { add(word, homeInStudio, shown: false) }
        return map
    }()

    /// Слова имени — как их даёт разбор фразы (`AssistantVocabulary.words`), но без его правил для чисел и единиц: имён сотни, а
    /// указатель строится при первой просьбе и не должен её задержать.
    private static func plain(_ name: String) -> [String] {
        name.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map { cubes.contains(String($0)) ? "м3" : String($0) }
    }
    /// «Кубы» разбор фразы понимает как единицу — и в имени места они те же.
    private static let cubes: Set<String> = ["куб", "куба", "кубов", "кубометр", "кубометра", "кубометров"]

    static func tabID(_ tab: AssistantTab) -> String { "tab." + tab.rawValue }
    static func tab(_ id: String) -> AssistantTab? { id == homeInStudio ? .home : AssistantTab.allCases.first { tabID($0) == id } }
    /// «Дом»: вкладка, но в открытой студии — о самой студии.
    private static let homeInStudio = "tab.home.house"

    /// Прямая просьба открыть.
    private static let opening: Set<String> = [
        "открой", "открыть", "откройте", "открывай", "покажи", "показать", "покажите", "перейди", "перейти", "зайди", "зайти", "запусти", "включи", "посмотреть", "посмотри",
        "где", "найди", "найти", "попасть", "open", "show", "go", "view", "see", "where", "launch", "find",
    ]
    /// Слова перед названием места.
    private static let leading: Set<String> = opening.union([
        "иди", "вернись", "вернуться", "назад", "обратно", "глянуть", "увидеть", "как", "куда", "искать", "ищу", "нажать",
        "находится", "находятся", "лежит", "лежат", "мне", "нам", "меня", "в", "во", "на", "к", "до", "это", "тут", "здесь", "там", "у",
        "раздел", "разделе", "вкладка", "вкладку", "вкладке", "экран", "экране", "страница", "страницу", "странице", "окно", "меню", "кнопка", "кнопку",
        "take", "how", "can", "do", "i", "me", "to", "the", "a", "an", "is", "are", "in", "on", "back", "tab", "screen", "page", "section",
    ])
    /// Не меняют смысла где угодно: «открой мои чеки», «список задач», «вкладка „Дизайн“».
    private static let quiet: Set<String> = leading.union([
        "мой", "моя", "мое", "мою", "мои", "моей", "моих", "наш", "наша", "наши", "нашу", "свой", "свою", "свои", "все", "всех", "весь", "всю", "список", "этот", "эту", "эти",
        "my", "our", "all", "list", "this",
    ])
    /// Слово без своего смысла в просьбе открыть: «покажи мне смету кухни» — о смете и кухне.
    static func isService(_ word: String) -> Bool { quiet.contains(word) || glue.contains(word) || tails.contains(word) }

    private static let glue: Set<String> = ["и", "&", "and", "the", "a", "an"]
    private static let tails: Set<String> = ["на", "за", "по", "в", "во", "для", "у", "с", "со", "от", "до", "из", "о", "об", "for", "on", "in", "from", "of", "at", "by", "with", "to"]
    private static let views: Set<String> = ["3d", "2d", "студии", "студию", "редакторе", "внутри", "изнутри", "снаружи", "studio", "inside", "outside"]
    /// Слово → каким его ищем. Просят повелительно, а на плитке — неопределённая форма: «сравни цены мастеров» = «Сравнить цены
    /// мастеров». «Объекты» — список, а «объект» — открытый: основа у них одна, поэтому списку — своё слово.
    private static let forms: [String: String] = [
        "объекты": "многообъектов", "объектов": "многообъектов", "проекты": "многообъектов", "проектов": "многообъектов",
        "objects": "многообъектов", "projects": "многообъектов", "sites": "многообъектов",
        // «Сканы» — готовые, а «скан» — снять новый.
        "сканы": "многосканов", "сканов": "многосканов", "scans": "многосканов",
        // «Домой» — на главную, а «дом» в открытой студии — о самой студии.
        "домой": "главная",
        "вся": "весь", "всю": "весь", "всей": "весь",
        "открой": "открыть", "откройте": "открыть", "покажи": "показать", "покажите": "показать", "закрой": "закрыть", "закройте": "закрыть", "убери": "убрать",
        "найди": "найти", "найдите": "найти", "поищи": "найти", "ищу": "найти", "подбери": "подобрать", "проверь": "проверить", "проверьте": "проверить",
        "сравни": "сравнить", "сравните": "сравнить", "сверь": "сверить", "сверка": "сверить", "добавь": "добавить", "создай": "добавить", "создать": "добавить",
        "заведи": "добавить", "завести": "добавить", "нарисуй": "нарисовать", "начерти": "нарисовать", "начертить": "нарисовать", "посчитай": "посчитать",
        "подсчитай": "посчитать", "рассчитай": "посчитать", "рассчитать": "посчитать", "обведи": "обвести", "отправь": "отправить", "пошли": "отправить",
        "скинь": "отправить", "примерь": "примерить", "сделай": "сделать", "сними": "снять", "сфотографируй": "сфотографировать", "сфоткай": "сфотографировать",
        "отсканируй": "сканировать", "сканируй": "сканировать", "просканируй": "сканировать", "отсканировать": "сканировать", "начни": "начать", "начинай": "начать",
        "составь": "составить", "запиши": "записать", "сохрани": "сохранить", "восстанови": "восстановить", "отзови": "отозвать", "отключи": "отключить",
        "выключи": "выключить", "запрети": "запретить",
        "подпиши": "подписать", "введи": "ввести", "вбей": "ввести", "пополни": "пополнить", "купи": "купить", "смени": "сменить", "поменяй": "сменить",
        "поменять": "сменить", "измени": "сменить", "переключи": "сменить", "переключить": "сменить", "выбери": "выбрать", "загрузи": "загрузить", "напиши": "написать",
        "пригласи": "пригласить", "собери": "собрать", "прими": "принять", "измерь": "измерить", "запроси": "запросить", "поделись": "поделиться",
    ]
}

// MARK: - Место командой

extension AppGuide {
    /// Команда, которой открывается место: у съёмки, примера и вкладок — свои, у остальных — `openFeature`.
    static func command(_ id: String) -> AssistantCommand {
        switch id {
        case "scan": return .scan(.room)
        case "house": return .scan(.house)
        case "ar": return .scan(.ar)
        case "photoScan": return .scan(.photo)
        case "example": return .openDemo
        case "stores": return .stores(query: nil)
        case "support": return .support(operator: false)
        default: return tab(id).map { AssistantCommand.openTab($0) } ?? .openFeature(id)
        }
    }

    /// «Открываю «Смету»».
    static func title(_ id: String, english: Bool) -> String {
        guard let place = place(id) else { return english ? "Opening \(id)" : "Открываю «\(id)»" }
        return english ? "Opening \(place.en)" : "Открываю «\(accusative(place.ru))»"
    }

    /// Имя в винительном падеже: «Смету», «Готовую комнату», «3D‑студию», «Кухню‑гостиную». Имя‑фразу («По размерам», «Проверить
    /// смету мастера») не склоняем.
    static func accusative(_ name: String) -> String {
        func bend(_ word: String) -> String {
            if word.hasSuffix("ая") { return word.dropLast(2) + "ую" }
            if word.hasSuffix("я") { return word.dropLast() + "ю" }
            return word.hasSuffix("а") ? word.dropLast() + "у" : word
        }
        var words = name.components(separatedBy: " ")
        guard let first = words.first, first.count > 3, !kept.contains(first) else { return name }
        let hyphen: Character = first.contains("‑") ? "‑" : "-"
        words[0] = first.split(separator: hyphen, omittingEmptySubsequences: false).map { bend(String($0)) }.joined(separator: String(hyphen))
        // «Готовая комната»: у прилагательного меняется и его слово.
        if first.hasSuffix("ая"), words.count > 1 { words[1] = bend(words[1]) }
        return words.joined(separator: " ")
    }

    /// Кончается на «а», но не склоняется.
    private static let kept: Set<String> = ["Откуда"]
}

// MARK: - Где что лежит, словами

extension AppGuide {
    /// Места раздела по полкам — как видит человек: [(«Измерить», [Скан комнаты, Рулетка…])]; без полки — первыми.
    static func shelves(_ tab: AssistantTab) -> [(shelf: String, places: [Place])] {
        var out: [(shelf: String, places: [Place])] = []
        for place in places where place.tab == tab {
            if let i = out.firstIndex(where: { $0.shelf == place.shelf }) { out[i].places.append(place) } else { out.append((place.shelf, [place])) }
        }
        let first = out.filter { $0.shelf.isEmpty }
        return first + out.filter { !$0.shelf.isEmpty }
    }

    /// Имена мест и вкладок на языке приложения: id → имя, «tab.home» → «Дом».
    /// - Parameter whole: как на экране зовут весь объект — «Вся квартира», «Весь дом», «Всё помещение» (`ProjectKind.wholeTitle`).
    static func names(whole: String? = nil, _ tr: (String) -> String) -> [String: String] {
        var out = Dictionary(places.map { ($0.id, tr($0.id == "apartment" ? whole ?? $0.ru : $0.ru)) }, uniquingKeysWith: { first, _ in first })
        for tab in AssistantTab.allCases { out[tabID(tab)] = shown(tab, tr) }
        return out
    }

    /// Одной строкой — в сводку для Ники: описание вкладок у сервера обновляется отдельно от приложения, а эта строка верна для
    /// той версии, что у человека в руках.
    static func layout(_ tr: (String) -> String) -> String {
        func q(_ id: String) -> String { "«" + tr(place(id)?.ru ?? id) + "»" }
        func t(_ tab: AssistantTab) -> String { "«" + shown(tab, tr) + "»" }
        let bar = "Где что в этой версии приложения (верь этому, если выше описано иначе): внизу вкладки \(t(.home)), \(t(.objects)), \(t(.money)), \(t(.works)), справа шар Ники — \(t(.search)); "
            + "вкладок «Дизайн» и «Студия» нет."
        let top = " Вверху слева круглая картинка — \(t(.profile)), там же \(q("credits"))."
        let inside = " Начатое, комнаты, \(q("addRoom")), \(q("files")), \(q("documents")), \(q("drawings")) — \(t(.objects)); "
            + "\(q("estimate")), \(q("receipt")), \(q("fullEstimate")) — \(t(.money)); \(q("schedule")), \(q("remarks")), \(q("acceptance")), \(q("team")) — \(t(.works))."
        return bar + top + inside
    }
}

// MARK: - Комната или объект по названию

extension AppGuide {
    /// Что открыть по названию, которое сказал человек или прислал сервер.
    enum Named: Equatable, Sendable {
        /// Комната открытого объекта — номер в списке.
        case room(Int)
        /// Открытый объект и есть названный.
        case here
        /// Другой объект — номер в списке.
        case object(Int)
        /// Подходят несколько объектов («Квартира на Ленина», «Квартира на Лесной»): выберет человек. Открыть не тот — и траты с
        /// задачами запишутся в чужой.
        case several
        case none
    }

    /// - Parameters:
    ///   - rooms: комнаты открытого объекта. - objects: все объекты. - open: какой из них открыт.
    static func named(_ name: String, rooms: [String], objects: [String], open: Int?) -> Named {
        func pick(_ found: [Int]) -> Named? {
            if let open, found.contains(open) { return .here }
            return found.isEmpty ? nil : found.count == 1 ? .object(found[0]) : .several
        }
        if let room = AssistantNames.exact(name, in: rooms).first { return .room(room) }
        if let object = pick(AssistantNames.exact(name, in: objects)) { return object }
        if let room = AssistantNames.best(name, in: rooms).first { return .room(room) }
        return pick(AssistantNames.best(name, in: objects)) ?? .none
    }

    /// Раздел открытого объекта, который просили вместе с его именем: «смета дачи», «фото квартиры на Лесной».
    static func place(_ part: AssistantRoomPart) -> String {
        switch part {
        case .dims: return "apartment"
        case .design: return tabID(.design)
        case .estimate: return "estimate"
        case .works: return tabID(.works)
        case .photos: return "files"
        }
    }
}

// MARK: - Открыть место
// Только эта часть знает об экранах.

extension AppGuide {
    /// Место карты → место приложения. Новое место: строка в таблицах вверху файла и, если id другой, строка здесь.
    static func destination(_ id: String) -> AppPlace? {
        if let tab = tab(id) {
            switch tab {
            case .home: return .tab(.home)
            case .design: return .variants
            case .money: return .tab(.money)
            case .works: return .tab(.works)
            case .search: return .tab(.search)
            case .profile: return .profile
            case .objects: return .tab(.objects)
            }
        }
        return own[id] ?? AppPlace.old[id]
    }

    private static let own: [String: AppPlace] = [
        // «Открой чеки» — список, «сними чек» — камера; «вся квартира» — без окна выбора.
        "receipt": .receipts, "scanReceipt": .scanReceipt, "apartment": .objectMap, "objectMap": .objectMap,
        // Объект и комнаты
        "allRooms": .allRooms, "addRoom": .addRoom, "planPhoto": .planPhoto, "roomBySize": .roomBySize, "drawRoom": .drawRoom, "outlineFloor": .outlineFloor, "readyRoom": .readyRoom,
        "importRoom": .importRoom, "area": .area, "bubbleLevel": .bubbleLevel, "pile": .pile, "files": .files, "documents": .documents, "contracts": .contracts, "passport": .passport, "wallSticker": .wallSticker, "houseYard": .houseYard, "diary": .diary,
        "send": .send, "cad": .cad, "newObject": .newObject, "joinByCode": .joinByCode, "archive": .archive, "morning": .morning, "handsFree": .handsFree, "example": .example, "allFunctions": .allFunctions,
        // Дизайн
        "liveHouse": .liveHouse, "buildWords": .buildWords, "wallLens": .wallLens, "xray": .xray, "yardScan": .yardScan, "pictures": .pictures, "furniture": .furniture, "openings": .openings, "variants": .variants, "ideas": .ideas, "drawings": .drawings,
        // Деньги
        "spending": .spending, "estimate": .estimate, "payments": .payments, "comparePrices": .comparePrices, "compareShops": .compareShops, "barcode": .barcode, "stores": .stores,
        "priceSources": .priceSources, "myCalculations": .myCalculations, "priceList": .priceList, "proposal": .proposal,
        // Работы
        "schedule": .schedule, "inbox": .inbox, "remarks": .remarks, "newRemark": .newRemark(), "level": .level, "checklists": .checklists, "reports": .reports, "team": .team, "invite": .invite,
        "whoSees": .whoSees, "tasks": .tasks, "findMaster": .findMaster,
        // Профиль
        "profileFace": .profileFace, "credits": .credits, "creditsHistory": .creditsHistory, "requisites": .requisites, "settings": .settings, "city": .city, "notifications": .notifications, "nikaSettings": .nikaSettings,
        "help": .help, "support": .support, "myFiles": .myFiles, "privacy": .privacy, "account": .account, "aiConsent": .aiConsent, "about": .about,
    ]
}

#if canImport(UIKit)
extension AppGuide {
    /// Открыть место по id или имени; незнакомое — false. Открытый экран дождаться: `await AppNavigator.shared.go(…).value`.
    @MainActor @discardableResult static func open(_ id: String, in store: AppStore) -> Bool {
        guard let id = Self.id(named: id), let place = destination(id) else { return false }
        AppNavigator.shared.go(place)
        return true
    }

    @MainActor static func open(_ tab: AssistantTab, in store: AppStore) { open(tabID(tab), in: store) }

    /// Комната по названию в любом падеже: её страница или почему не вышло. Назвали другой объект — он становится открытым. `part` — вкладка
    /// страницы комнаты, а у объекта — его раздел: «покажи смету дачи». Ничего не открывает: это делает тот, кто спросил, — Ника через
    /// `NikaDoor`, остальные через `openRoom`.
    @MainActor static func roomPlace(_ name: String, part: AssistantRoomPart?, in store: AppStore) -> (place: AppPlace?, trouble: String?) {
        let rooms = store.floorPlans.map { $0.name.tr }
        // Объект из архива по имени не открываем: правки в нём не видно ни на одном экране.
        let objects = store.listedObjects
        let object: AppPlace = part.flatMap { destination(place($0)) } ?? .tab(.objects)
        func room(_ index: Int) -> (AppPlace?, String?) { (.room(store.floorPlans[index].id, part.flatMap { RoomTab(rawValue: $0.rawValue) }), nil) }
        switch named(name, rooms: rooms, objects: objects.map(\.displayName), open: objects.firstIndex { $0.id == store.activeProjectID }) {
        case .room(let index): return room(index)
        case .here: return (object, nil)
        case .object(let index):
            store.selectProject(objects[index].id)
            return (object, nil)
        case .several: return (.objects, nil)
        case .none:
            let old = store.objects.filter { item in !objects.contains { $0.id == item.id } }.map(\.displayName)
            if case .object(let index) = named(name, rooms: [], objects: old, open: nil) {
                return (nil, String(format: "Объект «%@» в архиве. Верните его: «Объекты», «Ещё», «Архив» — или назовите другой.".tr, old[index]))
            }
            // Оговорка или слово из середины названия: для комнаты это не страшно, а объект по догадке не меняем.
            if let index = AssistantScreenText.match(name, in: rooms) { return room(index) }
            if AssistantScreenText.match(name, in: [store.projectDisplayName]) != nil { return (object, nil) }
            if rooms.isEmpty { return (nil, "Комнат пока нет. Скажите «добавь комнату» — и начнём с неё.".tr) }
            return (nil, String(format: "Комнаты или объекта «%@» нет".tr, AssistantVocabulary.roomTitle(name) ?? name))
        }
    }

    @MainActor static func openRoom(_ name: String, part: AssistantRoomPart?, in store: AppStore) -> String? {
        let found = roomPlace(name, part: part, in: store)
        if let place = found.place { AppNavigator.shared.go(place) }
        return found.trouble
    }
}
#endif
