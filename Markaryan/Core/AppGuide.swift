import Foundation

// MARK: - Карта приложения: что где лежит
// Одна таблица для всех, кто рассказывает о приложении или открывает экран без касания: инструменты и сводка Ники,
// помощник поддержки, разбор фраз без сети. Имя места — то же слово, что на плитке и в заголовке экрана за ней, поэтому
// переставили экран — правится одна строка здесь, а Ника, поддержка и голос узнают об этом вместе.
// Экранов здесь нет: чем открыть место — `Door` и последняя часть файла. Проверка — Tests/AppGuide.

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
        if let hit = places.first(where: { $0.id.lowercased() == raw.lowercased() }) { return hit.id }
        return find(AssistantVocabulary.words(raw))
    }

    private static let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Имена тех же мест в «Всех функциях» и поиске, если они отличаются от id витрины.
    private static let renamed: [String: String] = [
        "scanRoom": "scan", "roomByPhotos": "photoRoom", "houseOutside": "house", "houseFromRooms": "houseRooms", "wholeFlat": "apartment",
        "ruler": "ar", "designPhoto": "design", "tryFinish": "finish", "movie": "walk", "clientVideo": "reel", "item3D": "photoScan",
        "networks": "engineering", "price": "fullEstimate", "estimateDocs": "docs", "metalEstimate": "metal", "designPrice": "market",
        "shopping": "purchase", "receipts": "receipt", "countPhoto": "count", "comparePlan": "lidarAcceptance",
        "checklists": "acceptance", "repairPath": "project", "nika": "helper",
    ]

    // MARK: Вкладки

    /// Имя вкладки на экране: русский ключ и по‑английски. «Мои объекты» — не вкладка, а окно по названию объекта вверху.
    static func name(_ tab: AssistantTab) -> (ru: String, en: String) {
        switch tab {
        case .home: return ("Дом", "Home")
        case .design: return ("Дизайн", "Design")
        case .money: return ("Деньги", "Money")
        case .works: return ("Работы", "Works")
        case .search: return ("Поиск", "Search")
        case .profile: return ("Профиль", "Profile")
        case .objects: return ("Мои объекты", "My projects")
        }
    }

    /// Как просят открыть вкладку. «Дом» в открытой студии — вид снаружи, а не вкладка (`homeWords`).
    private static let tabWords: [(AssistantTab, String)] = [
        (.home, "главная, главный экран, домой, начало, мой объект, объект, проект, мой проект, home, main, main screen, home screen, my project, project, site"),
        (.design, "дизайн, студия дизайна, design"),
        (.money, "деньги, финансы, money, finances"),
        (.works, "работы, стройка, работы на объекте, works, jobs, construction"),
        (.search, "поиск, поиск по приложению, search"),
        (.profile, "профиль, личный кабинет, кабинет профиля, реквизиты, имя и реквизиты, profile, my profile, business details"),
        (.objects, "мои объекты, объекты, проекты, все объекты, новый объект, добавить объект, новый проект, добавить проект, другой объект, другой проект, "
            + "сменить объект, сменить проект, выбрать объект, архив, архив объектов, my projects, projects, objects, sites, new project, new object, "
            + "new site, switch project, change project, archive"),
    ]
    private static let homeWords = "дом, комнаты, мои комнаты, сканы и планы, house, rooms, my rooms"

    // MARK: Места

    /// Порядок — как на вкладках: сначала частое. Им же перечисляем места помощникам.
    static let places: [Place] = home + design + money + works + search + profile

    private static let home: [Place] = [
        p("addRoom", .home, "Добавить комнату", "Add room", "Комнаты", "все способы в одном листе",
          "новая комната, еще комната, еще одна комната, добавить еще комнату, добавить еще одну комнату, добавить помещение, новое помещение, "
            + "new room, another room, add another room", studioWord: true),
        p("scan", .home, "Скан комнаты", "Room scan", "Измерить", "камерой, 2 минуты, нужен iPhone Pro",
          "скан, сканирование, снять комнату, снять комнату камерой, обмер, обмер комнаты, обмер квартиры, scan, scan room"),
        p("ar", .home, "Рулетка", "Tape measure", "Измерить", "длина и площадь камерой", "ar рулетка, линейка, tape, ruler, ar tape", studioWord: true),
        p("planPhoto", .home, "План по фото", "Plan from photo", "Измерить", "с бумаги, картинки или PDF",
          "фото плана, план с фото, план по фотографии, план из pdf, план бти, загрузить план, загрузить фото плана, снять план, распознать план, "
            + "floor plan photo, photo of a plan, photo of the plan, upload a plan, upload a floor plan, floor plan from photo"),
        p("house", .home, "Дом снаружи", "House exterior", "Измерить", "обойти дом с камерой: стены и крыша",
          "макет дома снаружи, house exterior model, house outside, outside of the house", studioWord: true),
        p("roomBySize", .home, "По размерам", "By dimensions", "Добавить комнату", "длина, ширина, высота",
          "комната по размерам, ввести размеры, ввести размеры комнаты, ввести размеры вручную, размеры вручную, room by dimensions, "
            + "enter dimensions, enter room dimensions, enter sizes"),
        p("drawRoom", .home, "Нарисовать комнату", "Draw a room", "Добавить комнату", "пальцем на плане",
          "нарисовать, нарисовать план, нарисовать план комнаты, нарисовать квартиру, нарисовать план квартиры, draw, draw a plan, draw a floor plan"),
        p("outlineFloor", .home, "Обвести пол камерой", "Trace the floor with the camera", "Добавить комнату", "подойдёт любой iPhone",
          "обвести пол, контур пола, trace the floor, outline the floor"),
        p("photoRoom", .home, "По фото комнаты", "From photos of the room", "Добавить комнату", "размеры по нескольким снимкам",
          "размеры по фото, комната по фото, измерить по фото, room from photos, size from photos, measure from photos"),
        p("readyRoom", .home, "Готовая комната", "Room template", "Добавить комнату", "типовая, уже с мебелью",
          "готовые комнаты, шаблон комнаты, шаблоны комнат, типовая комната, типовая планировка, ready room, room templates"),
        p("importRoom", .home, "Из файла", "From a file", "Добавить комнату", "план, картинка или копия объекта",
          "комната из файла, загрузить файл, импорт, импорт файла, восстановить копию, import, import a file"),
        p("apartment", .home, "Квартира целиком", "Entire apartment", "Комнаты", "все комнаты одним планом",
          "вся квартира, общий план, план квартиры, площадь квартиры, вся квартира на одном плане, whole apartment, apartment plan, whole flat"),
        p("houseRooms", .home, "Дом из комнат", "House from rooms", "Комнаты", "комнаты и этажи — в один дом", "собрать дом, собрать дом из комнат, assemble a house"),
        p("objectMap", .home, "Макет объекта", "Project model", "", "касание карточки объекта: все комнаты на плане и в 3D",
          "макет, макет квартиры, макет дома, макет во весь экран, project model, apartment model, house model"),
        p("project", .home, "Путь ремонта", "Renovation path", "", "полоса этапов под макетом: шесть этапов, где вы сейчас",
          "этап, этапы, этапы ремонта, этап ремонта, этапы работ, что дальше, что делать дальше, stages, renovation stages, whats next, what's next"),
        p("files", .home, "Фото и файлы", "Photos and files", "Всё об объекте", "всё снятое и сохранённое по объекту",
          "фото, фотографии, файлы, файлы объекта, фото объекта, галерея, добавить фото, photos, files, project photos, project files", studioWord: true),
        p("documents", .home, "Документы", "Documents", "Всё об объекте", "договоры, акты, сметы",
          "договор, договоры, бумаги, договор с мастером, documents, contract, contracts, papers"),
        p("send", .home, "Отправить файлы", "Send files", "Всё об объекте", "мастеру, заказчику или себе",
          "отправить файл, отправить чертежи, отправить мастеру, отправить чертежи мастеру, отправить мастеру чертежи, отправить мастеру файлы, поделиться, "
            + "поделиться файлами, экспорт, export, share, share files, send a file, send drawings", studioWord: true),
        p("parcel", .home, "Участок", "Lot", "Все функции", "по кадастровому номеру: границы и можно ли строить",
          "участок по егрн, проверить участок, кадастр, кадастровый номер, land plot, parcel, plot, land registry"),
        p("joinByCode", .home, "Открыть по коду", "Open by code", "Мои объекты", "объект, которым с вами поделились",
          "код объекта, ввести код, код приглашения, войти по коду, меня пригласили, присоединиться к объекту, join by code, enter code, invite code"),
        p("example", .home, "Пример: Дом в соснах", "Example: House in the Pines", "", "готовый объект, бесплатно", "дом в соснах, house in the pines"),
    ]

    private static let design: [Place] = [
        p("studio", .design, "3D‑студия", "3D studio", "", "кнопка «Открыть в 3D»: мебель, стены и отделка",
          "студия, редактор, редактор комнаты, studio, 3d editor", studioWord: true),
        p("roomDesign", .design, "Сделать дизайн", "Design it", "", "стиль, мебель и цвета по плану комнаты",
          "дизайн комнаты, дизайн квартиры, дизайн проект, дизайн по скану, дизайн по плану, сделать дизайн комнаты, room design, design a room, "
            + "design from scan, make a design", studioWord: true),
        p("design", .design, "Дизайн по фото", "Design from a photo", "Увидеть", "ваша комната в новом стиле",
          "комната в новом стиле, новый стиль, редизайн, сделать дизайн по фото, design from photo, redesign, restyle my room"),
        p("finish", .design, "Примерить отделку", "Try on finishes", "Увидеть", "стены, пол и потолок на вашем фото",
          "примерка, примерка отделки, примерить обои, примерить краску, примерить плитку, try finishes, try paint, try wallpaper"),
        p("facade", .design, "Фасад дома", "House facade", "Увидеть", "дом и участок после стройки",
          "фасадиучасток, дизайн фасада, ландшафт, facade, facade and yard, facade design", studioWord: true),
        p("pictures", .design, "Готовые картинки", "Finished pictures", "Увидеть", "все рендеры объекта",
          "картинки, рендер, рендеры, готовые рендеры, ready images, finished images, pictures, images, renders, render", studioWord: true),
        p("materials", .design, "Материалы", "Materials", "Подобрать", "ваша плитка, обои и мебель — в рендер",
          "мои материалы, свои материалы, каталог материалов, добавить материал, my materials, own materials", studioWord: true),
        p("furniture", .design, "Мебель", "Furniture", "Подобрать", "каталог и подбор в магазинах",
          "каталог мебели, подобрать мебель, выбрать мебель, furniture catalog, choose furniture", studioWord: true),
        p("variants", .design, "Варианты", "Options", "Подобрать", "сравнить дизайны комнат",
          "варианты дизайна, сравнить варианты, сравнить дизайн, варианты комнаты, design options, variants, compare designs"),
        p("ideas", .design, "Идеи", "Ideas", "Подобрать", "интерьеры и стили",
          "идеи дизайна, идеи интерьера, идеи для ремонта, вдохновение, стили, design ideas, inspiration, styles"),
        p("live360", .design, "Прогулка", "Walkthrough", "Показать", "пройтись по дому, фото 360°",
          "прогулка по дому, прогулка по квартире, 3d тур, виртуальный тур, фото 360, walk, walk through, virtual tour, 360 photo", studioWord: true),
        p("walk", .design, "Видеоролик прогулки", "Walk video", "Показать", "фильм по дому с новым дизайном",
          "видеоролик, видео, видео прогулки, ролик прогулки, фильм по дому, видео дома, видео квартиры, walkthrough video, video tour, video", studioWord: true),
        p("panorama", .design, "Панорама", "Panorama", "Показать", "снять комнату вокруг себя",
          "панорама комнаты, снять панораму, панорама 360, take a panorama", studioWord: true),
        p("photoScan", .design, "3D‑копия предмета", "3D copy of an object", "Показать", "мебель, куча песка, двор",
          "предмет в 3d, скан предмета, скан предметов и участка, 3d object, object scan"),
        p("reel", .design, "Видео для заказчика", "Client video", "Все функции", "кадры, голос и субтитры", "видео для клиента, ролик для заказчика, ролик для соцсетей"),
        p("drawings", .design, "Чертежи", "Drawings", "Чертежи и сети", "планы, развёртки и размеры для мастеров",
          "рабочие чертежи, чертежи для мастеров, альбом чертежей, развертки, развертки стен, план с размерами, blueprints, working drawings, wall elevations"),
        p("engineering", .design, "Электрика и трубы", "Wiring and pipes", "Чертежи и сети", "розетки, щиток, вода, отопление",
          "инженерные сети, инженерка, сети, utilities, engineering networks"),
        p("openings", .design, "Окна и двери", "Windows & doors", "Чертежи и сети", "виды, размеры и цены", "окна, двери, windows and doors, windows, doors", studioWord: true),
        p("cad", .design, "Для программ (CAD)", "For CAD software", "Чертежи и сети", "DXF, IFC и 3D‑модель",
          "для программ, cad, dxf, ifc, dwg, автокад, экспорт в cad, экспорт в dxf, экспорт в автокад, autocad, export to cad, export to dxf", studioWord: true),
    ]

    private static let money: [Place] = [
        p("estimate", .money, "Смета", "Estimate", "", "работы и материалы по комнатам",
          "смета квартиры, смета объекта, смета ремонта, смета по комнатам, посчитать смету, посчитать смету ремонта, сделать смету, составить смету, "
            + "make an estimate, calculate the estimate, quote", studioWord: true),
        p("purchase", .money, "Закупка", "Procurement", "", "что купить и что уже куплено",
          "список покупок, список закупки, покупки, что купить, что нужно купить, что осталось купить, shopping list, shopping, purchases, what to buy"),
        p("receipt", .money, "Чеки", "Receipts", "", "фото чека — и трата записана", "фото чека, снять чек, добавить чек, scan a receipt, add a receipt"),
        p("payments", .money, "Платежи", "Payments", "", "кому, сколько и когда",
          "оплаты, оплата, график платежей, следующий платеж, ближайший платеж, когда следующий платеж, когда платить, кому платить, payment schedule, next payment"),
        p("spending", .money, "На что ушло", "Where the money went", "", "сумма вверху: статьи, траты и остаток",
          "траты, расходы, потрачено, бюджет, остаток, перерасход, на что ушли деньги, куда ушли деньги, сколько потрачено, сколько я потратил, сколько ушло, "
            + "сколько осталось денег, spending, expenses, budget, where did the money go, how much have i spent, how much did i spend"),
        p("fullEstimate", .money, "Сколько стоит ремонт", "What the renovation costs", "Посчитать", "сумма от и до: моя комната или по площади",
          "сколько будет стоить ремонт, сколько стоит ремонт квартиры, стоимость ремонта, цена ремонта, посчитать ремонт, посчитать стоимость ремонта, "
            + "смета по площади, типовая смета, how much does a renovation cost, how much does renovation cost, renovation cost, renovation price, estimate by area"),
        p("houseEstimate", .money, "Смета дома", "Home construction estimate", "Сколько стоит ремонт", "построить дом: фундамент, стены, кровля",
          "сколько стоит дом, сколько стоит построить дом, стоимость дома, цена дома, построить дом, house estimate, house cost, cost of a house"),
        p("metal", .money, "Навес, ангар, забор", "Canopy, hangar, fence", "Сколько стоит ремонт", "по размерам",
          "навес, ангар, металлоконструкции, carport, hangar, steel structures"),
        p("docs", .money, "Смета по документам", "Estimate from documents", "Сколько стоит ремонт", "чертежи, ТЗ или Excel",
          "смета по чертежам, смета из excel, смета из pdf, загрузить чертежи, посчитать по чертежам, estimate from drawings, upload drawings"),
        p("quoteCheck", .money, "Проверить смету мастера", "Check a tradesman's quote", "Посчитать", "где завышено и что забыли",
          "проверить смету, проверка сметы, проверить смету подрядчика, проверить смету бригады, смета мастера, check a quote, check the quote, "
            + "check an estimate, check the estimate"),
        p("comparePrices", .money, "Сравнить цены мастеров", "Compare tradesmen's prices", "Посчитать", "запрос нескольким мастерам",
          "сравнить мастеров, сравнить цены, сравнить подрядчиков, сравнить бригады, тендер, тендеры, запросить цены, compare quotes, compare prices, "
            + "compare contractors, tender"),
        p("calculators", .money, "Калькуляторы", "Calculators", "Посчитать", "плитка, краска, бетон", "калькулятор, calculator"),
        p("count", .money, "Посчитать штуки по фото", "Count items in a photo", "Посчитать", "трубы, доски, арматура",
          "счет по фото, посчитать по фото, посчитать штуки, count from photo, count items"),
        p("roomMaterials", .money, "Материалы комнаты", "Room materials", "страница комнаты", "сколько купить плитки, клея и краски", "сколько материалов, расход материалов"),
        p("market", .money, "Цена этого дизайна", "Price of this design", "страница комнаты", "по магазинам и мастерам города",
          "цена дизайна, стоимость дизайна, сколько стоит дизайн, сколько стоит этот дизайн"),
        p("stores", .money, "Магазины рядом", "Stores nearby", "Закупка", "на карте, с маршрутом", "магазины, строительные магазины, hardware stores"),
        p("priceSources", .money, "Откуда цены", "Where prices come from", "Справочно", "город, источники и дата",
          "источники цен, откуда берутся цены, откуда вы берете цены, цены города, price sources, where do prices come from"),
        p("myCalculations", .money, "Мои расчёты", "My calculations", "Справочно", "всё, что вы посчитали",
          "расчеты, сохраненные расчеты, история расчетов, сохраненные сметы, calculations, saved calculations, saved estimates"),
        p("priceList", .money, "Прайс работ", "Labor price list", "Справочно", "расценки и ваши цены", "прайс, расценки, цены на работы, цена работ, labor prices, price list"),
        p("proposal", .money, "Предложение заказчику", "Client proposal", "Справочно", "смета с вашими реквизитами, PDF",
          "коммерческое предложение, кп, предложение клиенту, предложение для заказчика, proposal, commercial proposal"),
    ]

    private static let works: [Place] = [
        p("schedule", .works, "График", "Schedule", "", "сроки и порядок работ",
          "график работ, график ремонта, план работ, сроки, сроки ремонта, календарь, расписание, когда закончат, timeline, work schedule, calendar"),
        p("remarks", .works, "Замечания", "Issues", "", "что исправить: фото, место и срок",
          "добавить замечание, новое замечание, дефекты, список дефектов, недоделки, недочеты, что исправить, remarks, snags, add an issue, new issue"),
        p("acceptance", .works, "Приёмка", "Final walkthrough", "", "проверьте работу, потом подпишите акт",
          "приемка работ, приемка ремонта, приемка комнаты, принять работу, принять работы, принять ремонт, принять квартиру, проверить ремонт, "
            + "проверить работу, проверить качество, проверить ремонт по фото, найти дефекты, акт, акт приемки, подписать акт, подписать акт приемки, чек лист, "
            + "чек лист приемки, строительные нормы, acceptance, inspection, sign the act, checklist"),
        p("lidarAcceptance", .works, "Сверить с планом", "Compare with the plan", "Приёмка", "готовая комната против проекта — камерой",
          "сравнить с планом, сравнить с проектом, сверка с планом, сверка с проектом, сверить с проектом, отклонения от проекта, compare with the plan, "
            + "compare with the design"),
        p("reports", .works, "Отчёты", "Reports", "", "что сделали за день", "отчет за день, отчет мастера, дневной отчет, фотоотчет, отчет за сегодня, daily report, report"),
        p("team", .works, "Команда", "Team", "", "мастера, семья и доступ к объекту",
          "участники, бригада, моя бригада, дать доступ, доступ к объекту, пригласить, пригласить мастера, пригласить в объект, crew, invite, my team"),
        p("tasks", .works, "Задачи", "Tasks", "", "дела и кто отвечает",
          "дела, список дел, задачи на сегодня, дела на сегодня, задачи на завтра, to do list, todo list, my tasks"),
        p("findMaster", .works, "Найти мастера", "Find a craftsman", "", "контакты и вызов",
          "мастера, мастер, поиск мастера, найти бригаду, найти подрядчика, контакты, контакты мастеров, find a contractor, contractors, craftsmen, contacts"),
        p("diary", .works, "Дневник и фото", "Diary and photos", "", "решения и скрытые работы",
          "дневник, дневник ремонта, журнал, журнал решений, журнал работ, заметки, скрытые работы, diary, journal, log, notes"),
        p("passport", .works, "Паспорт объекта", "Project profile", "", "адрес, площадь, гарантии и копия",
          "паспорт, данные объекта, адрес объекта, гарантия, гарантии, резервная копия, копия объекта, project passport, warranty, backup"),
    ]

    private static let search: [Place] = [
        p("allFunctions", .search, "Все функции", "All features", "", "каталог с ценами и роликами",
          "функции, что умеет приложение, возможности приложения, каталог функций, список функций, features, all functions, what can the app do"),
        p("area", .search, "Площадь", "Area", "Инструменты", "обвести пол или стену камерой", "измерить площадь, площадь камерой, measure area, measure the area", studioWord: true),
        p("level", .search, "Уровень", "Level", "Инструменты", "ровность пола и стен", "ровность, ровность пола, ровность стен, строительный уровень, spirit level", studioWord: true),
        p("barcode", .search, "Штрихкод", "Barcode", "Инструменты", "отметить покупку в магазине", "сканер штрихкода, сканировать штрихкод, barcode scanner, scan a barcode"),
    ]

    private static let profile: [Place] = [
        p("credits", .profile, "Кредиты", "Credits", "", "плитка справа вверху: остаток, пакеты, все цены, на что ушли",
          "баланс, пополнить, пополнить баланс, купить кредиты, сколько у меня кредитов, сколько осталось кредитов, сколько кредитов, остаток кредитов, "
            + "пакеты, подписка, тариф, тарифы, цены функций, история кредитов, на что ушли кредиты, восстановить покупки, balance, top up, top up balance, "
            + "buy credits, subscription, plans, pricing, how many credits do i have"),
        p("settings", .profile, "Настройки", "Settings", "", "единицы, оформление, крупный текст",
          "настройки приложения, единицы, единицы измерения, метры и футы, оформление, тема, темная тема, светлая тема, крупный текст, размер текста, язык, "
            + "язык приложения, units, dark mode, dark theme, appearance, text size, language", studioWord: true),
        p("city", .profile, "Город и цены", "City and prices", "Настройки", "", "город, мой город, сменить город, выбрать город, city, change city"),
        p("nikaSettings", .profile, "Голос Ники", "Nika's voice", "Настройки", "голос, имя, что помнит и что видит",
          "настройки ники, настройки голоса, память ники, что ты помнишь, что ты обо мне помнишь, что ты видишь, voice settings, nika settings, assistant settings"),
        p("notifications", .profile, "Уведомления", "Notifications", "Настройки", "", "напоминания, reminders"),
        p("help", .profile, "Помощь и видеоуроки", "Help and video lessons", "", "",
          "видеоуроки, видеоурок, уроки, инструкции, инструкция, частые вопросы, как пользоваться, video lessons, lessons, tutorials"),
        p("support", .profile, "Написать нам", "Contact us", "", "отвечает живой человек",
          "написать вам, связаться с вами, сообщить об ошибке, пожаловаться, contact us, report a problem"),
        p("myFiles", .profile, "Мои файлы", "My files", "", "рендеры, ролики и проверки",
          "мои рендеры, мои ролики, мои pdf, оплаченные файлы, история файлов, my renders, paid files"),
        p("siri", .profile, "Siri и виджеты", "Siri & Widgets", "", "", "сири, виджет, виджеты, быстрые команды, siri, siri and widgets, widgets, shortcuts"),
        p("privacy", .profile, "Данные и аккаунт", "Data and account", "", "согласие на ИИ, копия и удаление",
          "аккаунт, мой аккаунт, удалить аккаунт, удалить данные, удалить мои данные, конфиденциальность, персональные данные, согласие на ии, account, "
            + "delete account, delete my account, privacy"),
        p("about", .profile, "О приложении", "About", "", "версия и документы", "версия, версия приложения, о программе, политика, about the app, version"),
        p("helper", .profile, "Ника", "Nika", "", "шар справа внизу: говорить или написать", "помощник, голосовой помощник, assistant, voice assistant"),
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
    /// Что открыть по словам фразы (`AssistantVocabulary.words`): id места или «tab.<вкладка>». Место должно быть названо
    /// целиком — «дизайн по фото», «дизайна по фото», «где дизайн по фото»; лишнее слово («дизайн по фото кухни») — уже не
    /// оно, кроме хвоста с предлогом после «открой»: «открой график на эту неделю».
    /// - Parameter studio: открыта студия: слова о ней самой («материалы», «смета») — не места.
    static func find(_ words: [String], studio: Bool = false) -> String? {
        // «Это дом», «у меня магазин» — об объекте, а не просьба открыть.
        guard let first = words.first, words.count <= 12, !["это", "у", "this", "it", "it's", "its"].contains(first) else { return nil }
        func exact(_ list: ArraySlice<String>) -> String? { index[key(list)].flatMap { studio && isStudioWord($0) ? nil : $0 } }
        /// Как названо, а если такого имени нет — без «мои», «список», «раздел»: «мои файлы» и «файлы» — разные места, «мои чеки»
        /// и «чеки» — одно.
        func named(_ list: ArraySlice<String>) -> String? { exact(list) ?? exact(list.filter { !quiet.contains($0) }[...]) }
        // Сколько слов «открой», «где», «в раздел» стоит впереди: пробуем с ними и без них.
        let lead = words.firstIndex { !leading.contains($0) } ?? words.count
        let asked = words[..<lead].contains(where: opening.contains)
        // «Как открыть чеки» — открываем; «как сканировать комнату» — вопрос, как это делается.
        if ["как", "how"].contains(first), !asked { return exact(words[...]) }
        for skip in 0...min(lead, words.count - 1) {
            if let id = exact(words[skip...]) { return id }
        }
        if let id = named(words[...]) { return id }
        // Хвост — только за прямой просьбой открыть и без чисел: «бюджет на кухню 500 тысяч» — это бюджет, а не экран. «Покажи дом
        // в 3D», «в студии» — просят вид, а не место.
        guard asked, !words.contains(where: { Double($0) != nil || views.contains($0) }) else { return nil }
        let rest = words[lead...]
        for end in rest.indices.dropFirst().reversed() where tails.contains(rest[end]) {
            if let id = named(rest[..<end]) { return id }
        }
        return nil
    }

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

    private static let index: [String: String] = {
        var map: [String: String] = [:]
        func add(_ name: String, _ id: String) {
            let key = key(plain(name)[...])
            if !key.isEmpty, map[key] == nil { map[key] = id }
        }
        for place in places { for name in [place.ru, place.en] + place.also { add(name, place.id) } }
        for (tab, names) in tabWords { for name in list(names) { add(name, tabID(tab)) } }
        for name in list(homeWords) { add(name, homeInStudio) }
        return map
    }()

    /// Слова имени — как их даёт разбор фразы (`AssistantVocabulary.words`), но без его правил для чисел и единиц: имён сотни, а
    /// указатель строится при первой просьбе и не должен её задержать.
    private static func plain(_ name: String) -> [String] {
        name.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    static func tabID(_ tab: AssistantTab) -> String { "tab." + tab.rawValue }
    static func tab(_ id: String) -> AssistantTab? { id == homeInStudio ? .home : AssistantTab.allCases.first { tabID($0) == id } }
    /// «Дом», «комнаты»: вкладка «Дом», но в открытой студии — о самой студии.
    private static let homeInStudio = "tab.home.rooms"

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
        // «Домой» — на главную, а «дом» в открытой студии — о самой студии.
        "домой": "главная",
        "найди": "найти", "найдите": "найти", "поищи": "найти", "ищу": "найти", "подбери": "подобрать", "проверь": "проверить", "проверьте": "проверить",
        "сравни": "сравнить", "сравните": "сравнить", "сверь": "сверить", "сверка": "сверить", "добавь": "добавить", "создай": "добавить", "создать": "добавить",
        "заведи": "добавить", "завести": "добавить", "нарисуй": "нарисовать", "начерти": "нарисовать", "начертить": "нарисовать", "посчитай": "посчитать",
        "подсчитай": "посчитать", "рассчитай": "посчитать", "рассчитать": "посчитать", "обведи": "обвести", "отправь": "отправить", "пошли": "отправить",
        "скинь": "отправить", "примерь": "примерить", "сделай": "сделать", "сними": "снять", "сфотографируй": "снять", "сфотографировать": "снять",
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
        case "help": return .help(nil)
        case "support": return .support(operator: false)
        default: return tab(id).map { AssistantCommand.openTab($0) } ?? .openFeature(id)
        }
    }

    /// Чем место открывается сейчас.
    enum Door: Equatable, Sendable {
        /// Пульт функций «Дома» (`HelperCenter.pendingFeature`).
        case feature(String)
        /// «Деньги» сразу на разделе (`MoneyHubSection`).
        case money(String)
        /// Окно выбора города.
        case city
        /// Рулетка сразу в режиме «Площадь».
        case area
        /// Разговор с Никой — поверх открытого экрана.
        case nika
        /// Место внутри другого: открываем то («Штрихкод» — в «Закупке»).
        case inside(String)
        /// Своего входа снаружи нет — открываем вкладку, где место лежит.
        case tab(AssistantTab)
    }

    static func door(_ id: String) -> Door {
        switch id {
        case "photoRoom", "parcel", "houseRooms", "apartment", "project", "studio", "roomDesign", "design", "finish", "facade", "materials", "live360",
             "walk", "reel", "engineering", "receipt", "fullEstimate", "houseEstimate", "metal", "docs", "quoteCheck", "calculators", "count",
             "roomMaterials", "market", "acceptance", "lidarAcceptance", "siri", "scan", "house", "ar", "photoScan":
            return .feature(id)
        case "panorama": return .inside("photoScan")
        case "barcode": return .inside("purchase")
        case "area": return .area
        case "helper": return .nika
        case "planPhoto": return .feature("maket.planPhoto")
        case "roomBySize": return .feature("maket.manual")
        case "example": return .feature("maket.demo")
        case "estimate", "payments", "spending": return .money(id)
        case "purchase": return .money("shopping")
        case "city": return .city
        case "joinByCode": return .tab(.objects)
        default: return .tab(place(id)?.tab ?? .home)
        }
    }

    /// Экран, в котором лежит место без своего входа: «Работы» у «Графика», «Закупка» у «Штрихкода». nil — откроется само место.
    static func around(_ id: String) -> (ru: String, en: String)? {
        switch door(id) {
        case .tab(let tab): return name(tab)
        case .inside(let other): return place(other).map { ($0.ru, $0.en) }
        default: return nil
        }
    }

    /// «Открываю «Смету»»; своего входа нет — честно, куда попадём: «Открываю «Работы» — там «График»».
    static func title(_ id: String, english: Bool) -> String {
        guard let place = place(id) else { return english ? "Opening \(id)" : "Открываю «\(id)»" }
        guard let around = around(id) else { return english ? "Opening \(place.en)" : "Открываю «\(accusative(place.ru))»" }
        return english ? "Opening \(around.en) — “\(place.en)” is there" : "Открываю «\(accusative(around.ru))» — там «\(place.ru)»"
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
    static func names(_ tr: (String) -> String) -> [String: String] {
        var out = Dictionary(places.map { ($0.id, tr($0.ru)) }, uniquingKeysWith: { first, _ in first })
        for tab in AssistantTab.allCases { out[tabID(tab)] = tr(name(tab).ru) }
        return out
    }

    /// Одной строкой — в сводку для Ники: описание вкладок у сервера обновляется отдельно от приложения, а эта строка верна для
    /// той версии, что у человека в руках.
    static func layout(_ tr: (String) -> String) -> String {
        func q(_ id: String) -> String { "«" + tr(place(id)?.ru ?? id) + "»" }
        func t(_ tab: AssistantTab) -> String { "«" + tr(name(tab).ru) + "»" }
        let bar = "Где что в этой версии приложения (верь этому, если выше описано иначе): внизу вкладки \(t(.home)), \(t(.design)), \(t(.money)), \(t(.works)), справа \(t(.search)); "
            + "вкладок «Объекты» и «Студия» нет."
        let top = " Вверху: слева плитка с буквой — \(t(.profile)), название объекта — \(t(.objects)), справа \(q("credits"))."
        let inside = " \(q("addRoom")) — на \(t(.home)); 3D‑студия — \(t(.design)), кнопка «\(tr("Открыть в 3D"))»; \(q("estimate")), \(q("receipt")), \(q("fullEstimate")) — \(t(.money)); "
            + "\(q("schedule")), \(q("remarks")), \(q("acceptance")) — \(t(.works))."
        return bar + top + inside
    }
}

// MARK: - Открыть место
// Только эта часть знает об экранах. Появится новый способ открывать экраны — меняются тела функций ниже, а id мест, команды и слова — нет.

#if canImport(UIKit)
extension AppGuide {
    /// Открыть вкладку. Лист, студию или профиль поверх закрывает тот, кто просит.
    @MainActor static func open(_ tab: AssistantTab, in store: AppStore) {
        switch tab {
        case .home: store.tab = 0
        case .money: store.tab = 1
        case .design: store.tab = 2
        case .works: store.tab = 3
        case .profile: store.tab = 4
        case .objects: store.tab = 5
        case .search: feature("maket.search", in: store)
        }
    }

    /// Открыть место по id или имени; незнакомое — false.
    @MainActor @discardableResult static func open(_ id: String, in store: AppStore) -> Bool {
        guard let id = Self.id(named: id) else { return false }
        if let tab = tab(id) {
            open(tab, in: store)
            return true
        }
        switch door(id) {
        case .tab(let tab): open(tab, in: store)
        case .inside(let other): return open(other, in: store)
        case .city: store.showRegionPicker = true
        case .area:
            store.arStartsWithArea = true
            store.showAR = true
        case .nika: AssistantBus.shared.listen()
        case .money(let section): MoneyHubSection(rawValue: section)?.open(in: store)
        case .feature(let feature): self.feature(feature, in: store)
        }
        return true
    }

    /// Функции витрины и листы «Дома» открывает сам «Дом»: сначала он на экране, потом — что показать.
    @MainActor private static func feature(_ id: String, in store: AppStore) {
        store.tab = 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            HelperCenter.shared.pendingFeature = id
        }
    }

    /// Страница комнаты по названию в любом падеже; назвали другой объект — он становится открытым. Возвращает, почему не вышло;
    /// nil — открыли. `part` — вкладка страницы комнаты: сегодняшняя страница открывается на первой, новая — сразу на нужной.
    @MainActor static func openRoom(_ name: String, part: AssistantRoomPart?, in store: AppStore) -> String? {
        if let index = AssistantScreenText.match(name, in: store.floorPlans.map { $0.name.tr }) {
            store.planToOpen = store.floorPlans[index].id
            return nil
        }
        if AssistantScreenText.match(name, in: [store.projectDisplayName]) != nil {
            store.tab = 0
            return nil
        }
        let others = store.objects.filter { $0.id != store.activeProjectID }
        if let index = AssistantScreenText.match(name, in: others.map(\.displayName)) {
            store.selectProject(others[index].id)
            store.tab = 0
            return nil
        }
        if store.floorPlans.isEmpty { return "Комнат пока нет. Скажите «добавь комнату» — и начнём с неё.".tr }
        return String(format: "Не нашёл комнату «%@»".tr, AssistantVocabulary.roomTitle(name) ?? name)
    }
}
#endif
