import Foundation

// MARK: - Мастера и магазины: книга контактов, запрос мастеру, проверка, поиск рядом
//
// Чистый Foundation: собирается и проверяется на Linux (Tests/Contacts). Экраны — Views/ContactsViews.swift
// («Мои мастера и магазины», меню связи, итог разговора), Views/CallMasterSheet.swift («Вызвать мастера»),
// Views/NearbyStoresView.swift («Магазины рядом», Apple MapKit).
//
// Правила: ничего не выдумываем — контакт появляется только от человека, из Контактов iOS, из предложения бригады
// (тендер) или из результата Apple Карт. Книга хранится только на этом iPhone. В сообщение мастеру рыночная цена
// не попадает (чтобы не задавать «якорь» цены): её видит только пользователь. WhatsApp в России ограничен —
// основные каналы: звонок, SMS, Telegram, «Поделиться».

// MARK: - Тексты и числа

/// Тексты ядра — русские ключи каталога строк. Экран подставляет перевод (`CraftText.localize = { $0.tr }`),
/// язык чисел и дат (`locale`) и формат денег; тесты на Linux работают с русским.
enum CraftText {
    typealias Translate = (String) -> String
    /// Перевод русского ключа: каталог строк приложения (как `.tr`), а где его нет (тесты на Linux) — как есть.
    /// Так подписи специальностей переведены и на экранах, которые не вызывали `CraftUI.prepare()`.
    static var localize: Translate = { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) }
    /// Язык чисел и дат («4,2», «15 декабря»).
    static var locale = Locale(identifier: "ru_RU")
    /// Деньги целыми: «38 000 ₽».
    static var money: (Double) -> String = { CraftText.defaultMoney($0) }

    static func t(_ key: String) -> String { localize(key) }

    /// Перевод шаблона и подстановка строк по порядку («%@») или по номеру («%1$@»).
    static func f(_ key: String, _ args: String...) -> String { fill(localize(key), args) }

    /// Подстановка без String(format:): неверный перевод не уронит приложение — лишние места останутся пустыми.
    static func fill(_ template: String, _ args: [String]) -> String {
        var out = ""
        var next = 0
        var i = template.startIndex
        while i < template.endIndex {
            let ch = template[i]
            let after = template.index(after: i)
            if ch == "%", after < template.endIndex {
                let c = template[after]
                if c == "@" {
                    if next < args.count { out += args[next] }
                    next += 1
                    i = template.index(after: after)
                    continue
                }
                if c == "%" {
                    out += "%"
                    i = template.index(after: after)
                    continue
                }
                if let n = c.wholeNumberValue, n >= 1 {
                    let dollar = template.index(after: after)
                    if dollar < template.endIndex, template[dollar] == "$" {
                        let at = template.index(after: dollar)
                        if at < template.endIndex, template[at] == "@" {
                            if n - 1 < args.count { out += args[n - 1] }
                            i = template.index(after: at)
                            continue
                        }
                    }
                }
            }
            out.append(ch)
            i = after
        }
        return out
    }

    /// Русское множественное: 1 работа, 2 работы, 5 работ, 11 работ, 21 работа.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let hundred = abs(n) % 100
        let ten = hundred % 10
        if hundred >= 11 && hundred <= 14 { return many }
        if ten == 1 { return one }
        if ten >= 2 && ten <= 4 { return few }
        return many
    }

    private static let formatters = NSCache<NSString, NumberFormatter>()

    /// Число в формате языка («4,2», «1 250»): до `digits` знаков после запятой, без лишних нулей.
    static func number(_ value: Double, digits: Int = 1) -> String {
        let key = "\(locale.identifier) \(digits)" as NSString
        let formatter = formatters.object(forKey: key) ?? {
            let made = NumberFormatter()
            made.locale = locale
            made.numberStyle = .decimal
            made.minimumFractionDigits = 0
            made.maximumFractionDigits = max(0, digits)
            formatters.setObject(made, forKey: key)
            return made
        }()
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func defaultMoney(_ value: Double) -> String { number(value.rounded(), digits: 0) + " ₽" }

    /// Для сравнения слов: нижний регистр, «ё» → «е».
    static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// Слова текста (буквы и цифры), нормализованные.
    static func tokens(_ s: String) -> [String] {
        normalized(s).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// «15 декабря».
    static func dayMonth(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        return formatter.string(from: date)
    }

    /// «15 декабря, 18:30» — там, где договорились о часе.
    static func dayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return dayMonth(date) + ", " + formatter.string(from: date)
    }

    /// Расстояние: «650 м», «1,8 км», «24 км».
    static func distance(_ meters: Double) -> String {
        if meters < 950 { return number((meters / 10).rounded() * 10, digits: 0) + " " + t("м") }
        let km = meters / 1000
        return number(km, digits: km < 10 ? 1 : 0) + " " + t("км")
    }
}

// MARK: - Специальности

/// Специальность мастера. Порядок вариантов — как в контракте; порядок работ на объекте — `workOrder`.
enum Trade: String, Codable, CaseIterable, Identifiable {
    case general, demolition, mason, concrete, plasterer, drywall, tiler, painter, floorer, electrician, plumber, windows, doors, carpenter, roofer, facade, heating, furniture, cleaning

    var id: String { rawValue }

    /// Название специальности (русский ключ каталога).
    var title: String {
        switch self {
        case .general: return "Ремонт под ключ"
        case .demolition: return "Демонтаж"
        case .mason: return "Каменщик"
        case .concrete: return "Фундамент и бетон"
        case .plasterer: return "Штукатур"
        case .drywall: return "Гипсокартон и потолки"
        case .tiler: return "Плиточник"
        case .painter: return "Маляр (шпаклёвка, покраска, обои)"
        case .floorer: return "Полы: стяжка, ламинат, паркет"
        case .electrician: return "Электрик"
        case .plumber: return "Сантехник"
        case .windows: return "Окна и балконы"
        case .doors: return "Двери"
        case .carpenter: return "Плотник, лестницы"
        case .roofer: return "Кровельщик"
        case .facade: return "Фасадчик"
        case .heating: return "Отопление и кондиционеры"
        case .furniture: return "Сборка мебели и кухонь"
        case .cleaning: return "Уборка, вывоз мусора, грузчики"
        }
    }

    /// Кто нужен — для сообщения «Нужен плиточник: …» (мужской род, единственное число).
    var who: String {
        switch self {
        case .general: return "мастер по ремонту"
        case .demolition: return "мастер по демонтажу"
        case .mason: return "каменщик"
        case .concrete: return "бетонщик"
        case .plasterer: return "штукатур"
        case .drywall: return "мастер по гипсокартону и потолкам"
        case .tiler: return "плиточник"
        case .painter: return "маляр"
        case .floorer: return "мастер по полам"
        case .electrician: return "электрик"
        case .plumber: return "сантехник"
        case .windows: return "мастер по окнам"
        case .doors: return "мастер по дверям"
        case .carpenter: return "плотник"
        case .roofer: return "кровельщик"
        case .facade: return "фасадчик"
        case .heating: return "мастер по отоплению"
        case .furniture: return "сборщик мебели"
        case .cleaning: return "разнорабочий"
        }
    }

    /// SF Symbol.
    var icon: String {
        switch self {
        case .general: return "wrench.and.screwdriver.fill"
        case .demolition: return "hammer.fill"
        case .mason: return "square.stack.3d.up.fill"
        case .concrete: return "cube.fill"
        case .plasterer: return "square.3.layers.3d"
        case .drywall: return "rectangle.split.3x1.fill"
        case .tiler: return "square.grid.3x3.fill"
        case .painter: return "paintbrush.fill"
        case .floorer: return "rectangle.grid.1x2.fill"
        case .electrician: return "bolt.fill"
        case .plumber: return "drop.fill"
        case .windows: return "window.vertical.closed"
        case .doors: return "door.left.hand.closed"
        case .carpenter: return "ruler.fill"
        case .roofer: return "house.fill"
        case .facade: return "building.2.fill"
        case .heating: return "flame.fill"
        case .furniture: return "sofa.fill"
        case .cleaning: return "sparkles"
        }
    }

    /// Запрос для поиска компаний на карте (Apple Карты, Яндекс Карты, 2ГИС).
    var mapQuery: String {
        switch self {
        case .general: return "ремонт квартир под ключ"
        case .demolition: return "демонтажные работы"
        case .mason: return "кладочные работы"
        case .concrete: return "бетонные работы фундамент"
        case .plasterer: return "штукатурные работы"
        case .drywall: return "натяжные потолки гипсокартон"
        case .tiler: return "укладка плитки"
        case .painter: return "малярные работы"
        case .floorer: return "монтаж напольных покрытий"
        case .electrician: return "электромонтажные работы"
        case .plumber: return "сантехнические работы"
        case .windows: return "установка пластиковых окон"
        case .doors: return "установка дверей"
        case .carpenter: return "плотницкие работы"
        case .roofer: return "кровельные работы"
        case .facade: return "фасадные работы"
        case .heating: return "монтаж отопления"
        case .furniture: return "сборка мебели"
        case .cleaning: return "вывоз строительного мусора"
        }
    }

    /// Запрос для поиска частных мастеров (Авито Услуги, Яндекс Услуги, Профи).
    var searchQuery: String {
        switch self {
        case .general: return "ремонт квартир"
        case .cleaning: return "уборка после ремонта"
        default: return who
        }
    }

    /// Порядок работ на объекте: от демонтажа и коробки к чистовой отделке и уборке.
    static let workOrder: [Trade] = [
        .demolition, .concrete, .mason, .roofer, .facade, .windows, .electrician, .plumber, .heating,
        .plasterer, .drywall, .floorer, .tiler, .painter, .carpenter, .doors, .furniture, .cleaning, .general
    ]

    /// Специальность по названию работы; не распознали — «Ремонт под ключ».
    static func classify(_ workName: String) -> Trade { match(workName) ?? .general }

    /// Специальность по тексту или nil, если слов специальности нет («Сергей сантехник» → сантехник, «Иван» → nil).
    static func match(_ text: String) -> Trade? {
        let norm = CraftText.normalized(text)
        let words = Set(CraftText.tokens(text))
        guard !words.isEmpty else { return nil }
        // Стем: «abc» — подстрока; «^abc» — начало слова; «=abc» — слово целиком.
        func has(_ stem: String) -> Bool {
            if stem.hasPrefix("=") { return words.contains(String(stem.dropFirst())) }
            if stem.hasPrefix("^") {
                let p = String(stem.dropFirst())
                return words.contains { $0.hasPrefix(p) }
            }
            return norm.contains(stem)
        }
        for rule in rules {
            if rule.all.allSatisfy(has) && (rule.any.isEmpty || rule.any.contains(where: has)) { return rule.trade }
        }
        return nil
    }

    private struct Rule {
        let trade: Trade
        var all: [String] = []
        var any: [String] = []
    }

    /// Правила по порядку: частные раньше общих (электрический тёплый пол — электрик, гидроизоляция фундамента — бетон,
    /// плитка на балконе — плиточник, перегородка из газобетона — каменщик).
    private static let rules: [Rule] = [
        Rule(trade: .heating, all: ["водян", "^пол"]),
        Rule(trade: .electrician, all: ["^тепл", "^пол"]),
        Rule(trade: .electrician, any: ["электр", "розет", "выключател", "кабел", "проводк", "щиток", "щитк", "освещ", "подсвет",
                                        "светильник", "люстр", "=узо", "дифавтомат", "слаботоч", "заземл", "^автомат"]),
        Rule(trade: .demolition, any: ["демонтаж", "снос", "разборк", "^вскрыт", "^отбив"]),
        Rule(trade: .floorer, any: ["стяжк", "наливн", "самовыравн"]),
        Rule(trade: .concrete, any: ["фундамент", "котлован", "ростверк", "^свай", "^сваи", "^свая", "опалубк", "арматур", "монолит",
                                     "отмостк", "армопояс", "^бетон", "земляны"]),
        Rule(trade: .roofer, any: ["кровл", "кровел", "стропил", "черепиц", "водосток", "водосточ", "снегозадерж", "мансардн"]),
        Rule(trade: .furniture, all: ["фасад", "кухн"]),
        Rule(trade: .facade, any: ["фасад", "сайдинг", "короед"]),
        Rule(trade: .tiler, any: ["плитк", "плиточн", "керамогранит", "мозаик", "затирк", "кафел", "гидроизоляц"]),
        Rule(trade: .windows, any: ["окн", "окон", "откос", "^отлив", "остеклен", "балкон", "лоджи", "стеклопакет", "витраж", "москитн"]),
        Rule(trade: .doors, any: ["двер", "наличник", "добор", "^порог"]),
        Rule(trade: .heating, any: ["отоплен", "радиатор", "батаре", "=котел", "^котла", "^котлу", "^котлом", "кондиционер", "^сплит",
                                    "вентиляц", "дымоход", "^печ", "камин"]),
        Rule(trade: .plumber, any: ["сантехн", "унитаз", "смесител", "раковин", "=ванна", "=ванны", "=ванну", "канализац", "водоснабж",
                                    "водопровод", "водоотвед", "полотенцесуш", "инсталляц", "^душ", "бойлер", "водонагрев", "^мойк",
                                    "сифон", "=трап", "стиральн", "посудомоечн", "септик", "скважин", "^биде", "коллектор"]),
        Rule(trade: .mason, any: ["кирпич", "^кладк", "газобетон", "газоблок", "пеноблок", "^блок", "керамзитоблок", "перемычк", "^камен"]),
        Rule(trade: .drywall, any: ["гипсокартон", "гкл", "перегородк", "натяжн", "^подвесн", "армстронг"]),
        Rule(trade: .furniture, any: ["мебел", "кухонн", "гарнитур", "шкаф", "^полк", "^полоч", "гардероб", "столешниц"]),
        Rule(trade: .painter, any: ["покраск", "окрашив", "краск", "шпаклев", "шпатлев", "^обои", "^обоев", "^обоям", "поклейк", "малярн",
                                    "декоратив"]),
        Rule(trade: .floorer, any: ["стяжк", "наливн", "самовыравн", "ламинат", "паркет", "кварцвинил", "линолеум", "плинтус", "напольн",
                                    "ковролин", "=пол", "=пола", "=полу", "=полы", "=полов", "=полом"]),
        Rule(trade: .plasterer, any: ["штукатур", "^маяк", "^выравнив"]),
        Rule(trade: .painter, any: ["грунтовк"]),
        Rule(trade: .carpenter, any: ["лестниц", "деревян", "^брус", "плотник", "плотниц", "террас", "беседк", "вагонк", "^сруб", "настил"]),
        Rule(trade: .cleaning, any: ["уборк", "клининг", "вывоз", "мусор", "грузчик", "^подъем", "погрузк", "разгрузк"])
    ]

    /// Специальность по коду строки прайса (PriceBook): survey, excavation, block, roof, windows, electric, water…
    static func forPriceCode(_ code: String) -> Trade? {
        let c = code.lowercased()
        if c.hasPrefix("gazebo") { return .carpenter }
        if c.hasPrefix("metal") { return .general }
        if c == "floor" { return .concrete }   // «Перекрытия и армопояса»
        // Коды окон и дверей прайса: winPvc, winSill, windows; doorInterior, doorInstall («outdoor» — не двери).
        if c.hasPrefix("win") { return .windows }
        if c.hasPrefix("door") { return .doors }
        if c.hasPrefix("el.") { return .electrician }
        if c.hasPrefix("pl.") { return .plumber }
        if c.hasPrefix("log.") { return .cleaning }
        let table: [(String, Trade)] = [
            ("waterproofing", .concrete), ("excavation", .concrete), ("formwork", .concrete), ("rebar", .concrete),
            ("concrete", .concrete), ("pump", .concrete), ("sand", .concrete), ("foundation", .concrete),
            ("block", .mason), ("brick", .mason), ("wall", .mason),
            ("roof", .roofer), ("covering", .roofer),
            ("facade", .facade),
            ("electric", .electrician), ("water", .plumber), ("septic", .plumber), ("sewer", .plumber), ("plumb", .plumber),
            ("heating", .heating),
            ("floor", .floorer), ("tile", .tiler), ("paint", .painter), ("plaster", .plasterer), ("drywall", .drywall),
            ("delivery", .cleaning), ("waste", .cleaning), ("finish", .general), ("survey", .general), ("temporary", .general)
        ]
        return table.first { c.contains($0.0) }?.1
    }

    /// Специальность по категории партнёров сервера (finishing, foundation, walls, roof, outdoor, house, gazebo, metal).
    static func forPartnerCategory(_ category: String) -> Trade {
        switch category.lowercased() {
        case "foundation": return .concrete
        case "walls": return .mason
        case "roof": return .roofer
        case "gazebo": return .carpenter
        case "windows": return .windows
        case "doors": return .doors
        default: return .general
        }
    }

    /// Что спросить у мастера этой специальности до найма (русские ключи каталога).
    var questions: [String] {
        switch self {
        case .general: return ["Смета по позициям и график по этапам", "Кто прораб и как часто фотоотчёт"]
        case .demolition: return ["Несущие стены и вентканалы не трогать без проекта", "Вывоз мусора и уборка в цене"]
        case .mason: return ["Армирование кладки и перемычки над проёмами", "Проверка вертикали и диагоналей при вас"]
        case .concrete: return ["Марка бетона и документы на поставку", "Армирование и защитный слой бетона", "Уход за бетоном и сроки набора прочности"]
        case .plasterer: return ["Гипсовая или цементная штукатурка — что и почему", "Штукатурка по маякам, допуски по СП 71.13330"]
        case .drywall: return ["Шаг профиля и крепежа", "Звукоизоляция в перегородках", "Закладные под тяжёлые полки и технику"]
        case .tiler: return ["Раскладка плитки до начала работ", "Система выравнивания плитки (СВП) и запилы", "Чем затирка и герметик в мокрых зонах"]
        case .painter: return ["Сколько слоёв шпаклёвки и грунта", "Проверка стен лампой под углом", "Чья краска и сколько слоёв"]
        case .floorer: return ["Толщина стяжки и демпферная лента", "Влажность основания перед укладкой", "Подложка и зазор у стен"]
        case .electrician: return ["Марка и сечение кабеля: медь, ВВГнг(А)-LS", "УЗО или дифавтоматы на ванную и кухню", "Схема щита и исполнительная схема трасс по ПУЭ"]
        case .plumber: return ["Опрессовка системы при вас", "Доступ к кранам и коллектору после отделки", "Гидроизоляция под ванной и в душе"]
        case .windows: return ["Монтаж по ГОСТ 30971-2012: три слоя шва (ПСУЛ, пена, пароизоляция)", "Что входит в цену: демонтаж, откосы, отлив, подоконник, вывоз", "Гарантия на монтаж отдельно от гарантии на окно"]
        case .doors: return ["Короб в уровень, ровные зазоры", "Доборы и наличники в цене", "Порог: нужен или нет"]
        case .carpenter: return ["Порода и влажность древесины", "Антисептик и огнезащита"]
        case .roofer: return ["Шаг обрешётки по инструкции производителя покрытия", "Вентзазор и примыкания", "Водосток и снегозадержание в цене"]
        case .facade: return ["Фасадная система целиком, а не отдельные материалы", "Утеплитель: толщина и плотность", "Примыкания к окнам и отливам"]
        case .heating: return ["Опрессовка и пробный запуск при вас", "Расчёт мощности радиаторов по комнатам"]
        case .furniture: return ["Сборка и навеска по уровню", "Вырезы под мойку и технику в цене", "Кто подключает технику"]
        case .cleaning: return ["Что входит: окна, пыль, вывоз мешков", "Подъём и спуск без лифта — цена"]
        }
    }
}

// MARK: - Роли контактов

enum ContactRole: String, Codable, CaseIterable, Identifiable {
    case master, brigade, foreman, designer, store, supplier, management, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .master: return "Мастер"
        case .brigade: return "Бригада"
        case .foreman: return "Прораб / технадзор"
        case .designer: return "Дизайнер"
        case .store: return "Магазин"
        case .supplier: return "Поставщик"
        case .management: return "УК / ТСЖ"
        case .other: return "Другое"
        }
    }

    var icon: String {
        switch self {
        case .master: return "person.fill"
        case .brigade: return "person.3.fill"
        case .foreman: return "checkmark.shield.fill"
        case .designer: return "paintpalette.fill"
        case .store: return "cart.fill"
        case .supplier: return "shippingbox.fill"
        case .management: return "building.2.fill"
        case .other: return "person.crop.circle"
        }
    }

    var group: ContactGroup {
        switch self {
        case .master, .brigade: return .masters
        case .store, .supplier: return .stores
        case .foreman, .designer: return .pros
        case .management, .other: return .others
        }
    }

    /// Мастер или бригада — у них есть специальность и «Что спросить».
    var isCraft: Bool { group == .masters }
}

/// Разделы книги.
enum ContactGroup: String, CaseIterable, Identifiable {
    case masters, stores, pros, others
    var id: String { rawValue }
    var title: String {
        switch self {
        case .masters: return "Мастера и бригады"
        case .stores: return "Магазины и поставщики"
        case .pros: return "Прорабы и дизайнеры"
        case .others: return "Другие"
        }
    }
}

// MARK: - Телефоны и ссылки

/// Российские номера: «8 (918) 123-45-67», «9181234567», «+7 918 123 45 67» → «+79181234567». Одна нормализация
/// для tel:, sms:, wa.me и t.me/+.
enum PhoneRU {
    /// «+7XXXXXXXXXX»; иностранный номер с «+» (8–15 цифр) — «+цифры»; иначе nil.
    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Буквы в номере (в том числе добавочный «доб.») — это не номер для ссылки tel:.
        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if !letters.isEmpty { return nil }
        let digits = String(trimmed.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.map(Character.init))
        let plus = trimmed.hasPrefix("+")
        if plus {
            if digits.hasPrefix("7") { return digits.count == 11 ? "+" + digits : nil }
            return (8...15).contains(digits.count) ? "+" + digits : nil
        }
        if digits.count == 11, digits.hasPrefix("8") || digits.hasPrefix("7") { return "+7" + digits.dropFirst() }
        // 10 цифр: мобильный (9…) или городской с кодом (3…, 4…, 8xx: «(862) 262-00-00» — Сочи, 800 — бесплатный).
        // «89…» и «88…» из 10 цифр — скорее недописанный номер с восьмёркой.
        if digits.count == 10 {
            let chars = Array(digits)
            if "349".contains(chars[0]) { return "+7" + digits }
            if chars[0] == "8", "01234567".contains(chars[1]) { return "+7" + digits }
        }
        return nil
    }

    /// «+7 918 123-45-67»; иностранный — как есть; не номер — исходная строка.
    static func display(_ e164: String) -> String {
        guard let n = normalize(e164) else { return e164 }
        guard n.hasPrefix("+7"), n.count == 12 else { return n }
        let d = Array(n.dropFirst(2))
        return "+7 \(String(d[0..<3])) \(String(d[3..<6]))-\(String(d[6..<8]))-\(String(d[8..<10]))"
    }

    /// Цифры номера без «+» (для wa.me).
    static func digits(_ raw: String) -> String? { normalize(raw).map { String($0.dropFirst()) } }

    static func telURL(_ raw: String) -> URL? {
        guard let n = normalize(raw) else { return nil }
        return URL(string: "tel:" + n)
    }

    /// sms:+79181234567&body=… (формат, который понимает iOS).
    static func smsURL(_ raw: String, body: String?) -> URL? {
        guard let n = normalize(raw) else { return nil }
        var text = "sms:" + n
        if let body, !body.isEmpty, let encoded = encode(body) { text += "&body=" + encoded }
        return URL(string: text)
    }

    /// https://wa.me/79181234567?text=…
    static func whatsAppURL(_ raw: String, text: String?) -> URL? {
        guard let d = digits(raw) else { return nil }
        var link = "https://wa.me/" + d
        if let text, !text.isEmpty, let encoded = encode(text) { link += "?text=" + encoded }
        return URL(string: link)
    }

    /// «@name», «name», «t.me/name», «https://t.me/name» → https://t.me/name; номер телефона → https://t.me/+79181234567.
    static func telegramURL(_ handle: String) -> URL? {
        var h = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return nil }
        for prefix in ["https://", "http://"] where h.lowercased().hasPrefix(prefix) { h = String(h.dropFirst(prefix.count)) }
        for prefix in ["www.", "t.me/", "telegram.me/", "telegram.dog/"] where h.lowercased().hasPrefix(prefix) { h = String(h.dropFirst(prefix.count)) }
        if h.hasPrefix("@") { h.removeFirst() }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if let query = h.firstIndex(of: "?") { h = String(h[..<query]) }
        if h.hasPrefix("+") || h.allSatisfy({ $0.isNumber || " -()".contains($0) }) {
            guard let n = normalize(h) else { return nil }
            return URL(string: "https://t.me/" + n)
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        guard (4...32).contains(h.count), h.allSatisfy({ allowed.contains($0) }), let first = h.first, first.isLetter else { return nil }
        return URL(string: "https://t.me/" + h)
    }

    /// Поделиться ссылкой в Telegram: https://t.me/share/url?url=…&text=…
    static func telegramShareURL(url: String, text: String?) -> URL? {
        guard let u = encode(url) else { return nil }
        var link = "https://t.me/share/url?url=" + u
        if let text, !text.isEmpty, let t = encode(text) { link += "&text=" + t }
        return URL(string: link)
    }

    /// Процентное кодирование для параметров ссылок (всё, кроме букв, цифр и «-._~»).
    static func encode(_ s: String) -> String? {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}

// MARK: - Контакт

/// Цена, которую назвал мастер (из разговора или предложения).
struct CraftQuote: Codable, Hashable {
    var amount: Double
    var trade: Trade? = nil
    var scope: String = ""
    var days: Int? = nil
    var date: Date = Date()
}

/// Мастер, бригада, магазин или поставщик в книге пользователя. Новые поля — только Optional: старые файлы читаются.
struct CraftContact: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var role: ContactRole = .master
    var trades: [Trade] = []
    /// Номер в виде «+7XXXXXXXXXX» (PhoneRU.normalize) или как ввели, если номер не российский.
    var phone: String? = nil
    var telegram: String? = nil
    var email: String? = nil
    var company: String? = nil
    var site: String? = nil
    var address: String? = nil
    /// Заметки — видит только пользователь.
    var note: String? = nil
    /// Моя оценка 1–5 (личная, никуда не отправляется).
    var rating: Int? = nil
    var createdAt: Date = Date()
    /// На этом номере есть WhatsApp.
    var whatsapp: Bool? = nil
    /// Профиль MAX (https://max.ru/u/…): у MAX нет ссылки по номеру телефона.
    var maxProfile: String? = nil
    /// ИНН для проверки (самозанятый, ИП, организация).
    var inn: String? = nil
    /// «Цены и условия» своими словами.
    var priceNote: String? = nil
    /// Пункты «Что спросить у мастера», о которых уже договорились (русские ключи).
    var checked: [String]? = nil
    /// Названные цены.
    var quotes: [CraftQuote]? = nil
    /// Откуда контакт: manual | iosContacts | tender | map | partner.
    var source: String? = nil
    var sourceRef: String? = nil
    /// Точка магазина (из Apple Карт).
    var latitude: Double? = nil
    var longitude: Double? = nil
    var lastContactAt: Date? = nil
    var updatedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, role, trades, phone, telegram, email, company, site, address, note, rating, createdAt
        case whatsapp, maxProfile, inn, priceNote, checked, quotes, source, sourceRef, latitude, longitude, lastContactAt, updatedAt
    }

    /// Ключ для поиска дубля по номеру.
    var phoneKey: String? { phone.flatMap(PhoneRU.normalize) }

    /// Подпись под именем: «Плиточник · ООО Ремонт» или роль.
    var subtitle: String {
        var parts: [String] = []
        if role.isCraft, !trades.isEmpty {
            parts.append(trades.map { CraftText.t($0.title) }.joined(separator: ", "))
        } else {
            parts.append(CraftText.t(role.title))
        }
        if let company = company?.trimmingCharacters(in: .whitespacesAndNewlines), !company.isEmpty, company != name { parts.append(company) }
        return parts.joined(separator: " · ")
    }

    /// Главная специальность (для запроса мастеру и «Что спросить»).
    var mainTrade: Trade? { trades.first }

    /// Слитый контакт: этот плюс недостающее из другого (тот же человек из другого источника).
    func merged(with other: CraftContact) -> CraftContact {
        var c = self
        func fill(_ a: String?, _ b: String?) -> String? {
            if let a, !a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return a }
            return b
        }
        if c.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { c.name = other.name }
        for t in other.trades where !c.trades.contains(t) { c.trades.append(t) }
        c.phone = fill(c.phone, other.phone)
        c.telegram = fill(c.telegram, other.telegram)
        c.email = fill(c.email, other.email)
        c.company = fill(c.company, other.company)
        c.site = fill(c.site, other.site)
        c.address = fill(c.address, other.address)
        c.maxProfile = fill(c.maxProfile, other.maxProfile)
        c.inn = fill(c.inn, other.inn)
        c.priceNote = fill(c.priceNote, other.priceNote)
        if let extra = other.note?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty, c.note?.contains(extra) != true {
            c.note = [c.note, extra].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        c.rating = c.rating ?? other.rating
        c.whatsapp = c.whatsapp ?? other.whatsapp
        c.latitude = c.latitude ?? other.latitude
        c.longitude = c.longitude ?? other.longitude
        c.source = c.source ?? other.source
        c.sourceRef = c.sourceRef ?? other.sourceRef
        let quotes = (c.quotes ?? []) + (other.quotes ?? []).filter { q in !(c.quotes ?? []).contains(q) }
        c.quotes = quotes.isEmpty ? nil : quotes
        let checked = Array(Set((c.checked ?? []) + (other.checked ?? []))).sorted()
        c.checked = checked.isEmpty ? nil : checked
        if let a = other.lastContactAt, a > (c.lastContactAt ?? .distantPast) { c.lastContactAt = a }
        return c
    }
}

extension CraftContact {
    /// Терпимое чтение: неизвестная специальность или роль, неверный тип поля — не ошибка всего файла.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        func optional<T: Decodable>(_ key: CodingKeys, _ type: T.Type) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        id = value(.id, UUID())
        name = value(.name, "")
        role = optional(.role, String.self).flatMap(ContactRole.init(rawValue:)) ?? .other
        var seen = Set<Trade>()
        trades = value(.trades, [String]()).compactMap(Trade.init(rawValue:)).filter { seen.insert($0).inserted }
        phone = optional(.phone, String.self)
        telegram = optional(.telegram, String.self)
        email = optional(.email, String.self)
        company = optional(.company, String.self)
        site = optional(.site, String.self)
        address = optional(.address, String.self)
        note = optional(.note, String.self)
        rating = optional(.rating, Int.self).map { min(5, max(1, $0)) }
        createdAt = value(.createdAt, Date())
        whatsapp = optional(.whatsapp, Bool.self)
        maxProfile = optional(.maxProfile, String.self)
        inn = optional(.inn, String.self)
        priceNote = optional(.priceNote, String.self)
        checked = optional(.checked, [String].self)
        let quoteList = value(.quotes, [CraftTolerant<CraftQuote>]()).compactMap(\.value)
        quotes = quoteList.isEmpty ? nil : quoteList
        source = optional(.source, String.self)
        sourceRef = optional(.sourceRef, String.self)
        latitude = optional(.latitude, Double.self)
        longitude = optional(.longitude, Double.self)
        lastContactAt = optional(.lastContactAt, Date.self)
        updatedAt = optional(.updatedAt, Date.self)
    }
}

/// Элемент массива, который не роняет весь массив при ошибке.
struct CraftTolerant<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

// MARK: - Книга (чистые операции и файл)

enum CraftBook {
    /// Добавить или обновить: тот же id — замена; тот же номер — слияние с уже записанным (id старого сохраняется).
    /// Возвращает id записанного контакта.
    @discardableResult
    static func upsert(_ contact: CraftContact, into list: inout [CraftContact], now: Date = Date()) -> UUID {
        var c = contact
        if let p = c.phone, let n = PhoneRU.normalize(p) { c.phone = n }
        c.updatedAt = now
        if let i = list.firstIndex(where: { $0.id == c.id }) {
            list[i] = c
            return c.id
        }
        if let key = c.phoneKey, let i = list.firstIndex(where: { $0.phoneKey == key }) {
            var merged = list[i].merged(with: c)
            merged.updatedAt = now
            list[i] = merged
            return merged.id
        }
        list.append(c)
        return c.id
    }

    /// Контакт с тем же номером (другой записью), чтобы спросить «объединить?».
    static func duplicate(of contact: CraftContact, in list: [CraftContact]) -> CraftContact? {
        guard let key = contact.phoneKey else { return nil }
        return list.first { $0.id != contact.id && $0.phoneKey == key }
    }

    /// Поиск по имени, компании, номеру, специальности и заметкам; фильтры по специальности и разделу.
    static func filter(_ list: [CraftContact], text: String, trade: Trade? = nil, group: ContactGroup? = nil) -> [CraftContact] {
        let words = CraftText.tokens(text)
        let digits = text.filter(\.isNumber)
        return list.filter { c in
            if let trade, !c.trades.contains(trade) { return false }
            if let group, c.role.group != group { return false }
            guard !words.isEmpty else { return true }
            if digits.count >= 3, let phone = c.phone, phone.filter(\.isNumber).contains(digits) { return true }
            let hay = CraftText.normalized([c.name, c.company ?? "", c.note ?? "", c.priceNote ?? "", c.address ?? "",
                                            c.trades.map { CraftText.t($0.title) }.joined(separator: " "), CraftText.t(c.role.title)].joined(separator: " "))
            return words.allSatisfy { hay.contains($0) }
        }
        .sorted { a, b in
            let la = a.lastContactAt ?? a.createdAt, lb = b.lastContactAt ?? b.createdAt
            if la != lb { return la > lb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Мастера этой специальности: сначала с ней первой, потом остальные с ней.
    static func masters(for trade: Trade, in list: [CraftContact]) -> [CraftContact] {
        list.filter { $0.trades.contains(trade) }.sorted { a, b in
            let fa = a.trades.first == trade, fb = b.trades.first == trade
            if fa != fb { return fa }
            return (a.lastContactAt ?? a.createdAt) > (b.lastContactAt ?? b.createdAt)
        }
    }
}

// MARK: - Названные цены: исправить, удалить, сравнить

extension CraftContact {
    /// Названные цены, свежие сверху. `index` — место в `quotes`: по нему цену исправляют и удаляют.
    var datedQuotes: [(index: Int, quote: CraftQuote)] {
        (quotes ?? []).enumerated().map { (index: $0.offset, quote: $0.element) }
            .sorted { $0.quote.date != $1.quote.date ? $0.quote.date > $1.quote.date : $0.index > $1.index }
    }

    /// Исправили цену (лишний ноль, не та работа). false — такой уже нет.
    @discardableResult
    mutating func setQuote(_ quote: CraftQuote, at index: Int) -> Bool {
        guard var list = quotes, list.indices.contains(index) else { return false }
        list[index] = quote
        quotes = list
        return true
    }

    /// Удалить цену; возвращает её — для «Отменить» (`insertQuote` на то же место).
    @discardableResult
    mutating func removeQuote(at index: Int) -> CraftQuote? {
        guard var list = quotes, list.indices.contains(index) else { return nil }
        let removed = list.remove(at: index)
        quotes = list.isEmpty ? nil : list
        return removed
    }

    mutating func insertQuote(_ quote: CraftQuote, at index: Int) {
        var list = quotes ?? []
        list.insert(quote, at: min(max(0, index), list.count))
        quotes = list
    }
}

/// Строка в сравнении цен: названная по телефону или присланная в ответ на запрос.
struct MasterPrice: Identifiable, Equatable {
    enum Source: Equatable {
        /// Карточка в «Моих мастерах» и место цены в ней.
        case call(contact: UUID, index: Int)
        /// Предложение по ссылке: запрос и номер предложения.
        case offer(tender: String, bid: String)
    }

    var source: Source
    var name: String
    var phone: String?
    var amount: Double
    /// За что: «плитка в санузле», название запроса.
    var scope: String
    var days: Int?
    var date: Date?
    var trades: [Trade]

    var id: String {
        switch source {
        case .call(let contact, let index): return "call-\(contact.uuidString)-\(index)"
        case .offer(let tender, let bid): return "offer-\(tender)-\(bid)"
        }
    }
}

/// Цены на одну специальность, дешёвые сверху.
struct PriceGroup: Identifiable, Equatable {
    /// nil — специальность не указана.
    var trade: Trade?
    var rows: [MasterPrice]
    var id: String { trade?.rawValue ?? "other" }
}

enum PriceBoard {
    /// Все цены, названные мастерами из книги.
    static func calls(_ contacts: [CraftContact]) -> [MasterPrice] {
        contacts.flatMap { contact in
            (contact.quotes ?? []).enumerated().compactMap { index, quote -> MasterPrice? in
                guard quote.amount > 0, quote.amount.isFinite else { return nil }
                return MasterPrice(source: .call(contact: contact.id, index: index), name: contact.name, phone: contact.phone, amount: quote.amount,
                                scope: quote.scope, days: quote.days, date: quote.date, trades: (quote.trade ?? contact.mainTrade).map { [$0] } ?? [])
            }
        }
    }

    /// По специальностям в порядке работ; строка с двумя специальностями — в обеих. Присланное по ссылке и сохранённое потом
    /// в карточку мастера — одна строка: человек, сумма и работа те же.
    static func groups(_ rows: [MasterPrice]) -> [PriceGroup] {
        func same(_ a: MasterPrice, _ b: MasterPrice) -> Bool {
            guard let phone = a.phone.flatMap(PhoneRU.normalize), phone == b.phone.flatMap(PhoneRU.normalize) else { return false }
            return a.amount == b.amount && CraftText.normalized(a.scope) == CraftText.normalized(b.scope)
        }
        var unique: [MasterPrice] = []
        for row in rows {
            if let at = unique.firstIndex(where: { same($0, row) }) {
                // Из двух записей об одном и том же оставляем живую — ту, что по ссылке.
                if case .offer = row.source, case .call = unique[at].source { unique[at] = row }
            } else {
                unique.append(row)
            }
        }
        func sorted(_ list: [MasterPrice]) -> [MasterPrice] {
            list.enumerated().sorted { a, b in
                if a.element.amount != b.element.amount { return a.element.amount < b.element.amount }
                let x = a.element.date ?? .distantPast, y = b.element.date ?? .distantPast
                return x != y ? x > y : a.offset < b.offset
            }.map(\.element)
        }
        var out = Trade.workOrder.compactMap { trade -> PriceGroup? in
            let list = unique.filter { $0.trades.contains(trade) }
            return list.isEmpty ? nil : PriceGroup(trade: trade, rows: sorted(list))
        }
        let other = unique.filter { $0.trades.isEmpty }
        if !other.isEmpty { out.append(PriceGroup(trade: nil, rows: sorted(other))) }
        return out
    }
}

// MARK: - Карточку поправили: копии имени и номера в объектах

/// Карточка в книге до и после правки. В команду объекта и в задачу кладутся копии имени, номера и Telegram: сменили номер
/// в карточке, а «Команда» звонила на прежний.
struct ContactChange: Equatable {
    var old: CraftContact
    var new: CraftContact

    /// Что изменилось в книге из того, что копируется в объекты. Карточку слили с другой по номеру — копии переходят к
    /// оставшейся; удалили — остаются как есть.
    static func list(from before: [CraftContact], to after: [CraftContact]) -> [ContactChange] {
        let byID = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return before.compactMap { old in
            let next = byID[old.id] ?? old.phoneKey.flatMap { key in after.first { $0.phoneKey == key } }
            guard let new = next, new.id != old.id || new.name != old.name || new.phone != old.phone || new.telegram != old.telegram else { return nil }
            return ContactChange(old: old, new: new)
        }
    }

    /// Копия этой карточки: взята из неё или, у записей без ссылки на карточку, с тем же номером либо Telegram.
    func concerns(contact id: UUID?, phone: String?, telegram: String?) -> Bool {
        if let id { return id == old.id }
        if let key = Self.phoneKey(phone) { return key == Self.phoneKey(old.phone) }
        return Self.handle(telegram).map { $0 == Self.handle(old.telegram) } ?? false
    }

    /// Что совпадало с прежней карточкой, становится новым; вписанное отдельно остаётся.
    func applied(name: String, phone: String?, telegram: String?) -> (name: String, phone: String?, telegram: String?) {
        let sameName = Self.word(name) == Self.word(old.name) && !Self.word(new.name).isEmpty
        return (sameName ? new.name : name,
                Self.phoneKey(phone) == Self.phoneKey(old.phone) ? new.phone : phone,
                Self.handle(telegram) == Self.handle(old.telegram) ? new.telegram : telegram)
    }

    private static func word(_ text: String) -> String { CraftText.normalized(text.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private static func phoneKey(_ phone: String?) -> String? {
        guard let text = phone?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return PhoneRU.normalize(text) ?? text
    }

    /// «@master», «t.me/master» и «Master» — одно имя.
    private static func handle(_ telegram: String?) -> String? {
        let text = (telegram ?? "").lowercased().components(separatedBy: "/").last { !$0.isEmpty } ?? ""
        let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "@ \n\t"))
        return clean.isEmpty ? nil : clean
    }
}

/// Файл книги: {"version":1,"contacts":[…]}. Одна испорченная запись не обнуляет книгу.
enum CraftBookCodec {
    static let version = 1

    private struct File: Codable {
        var version: Int
        var contacts: [CraftContact]
    }

    private struct LooseFile: Decodable {
        var contacts: [CraftTolerant<CraftContact>]
    }

    static func encode(_ contacts: [CraftContact]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(File(version: version, contacts: contacts))
    }

    /// Контакты из файла; файл не читается вовсе — nil (его надо отложить, а не затирать).
    static func decode(_ data: Data) -> [CraftContact]? {
        if let file = try? JSONDecoder().decode(LooseFile.self, from: data) { return file.contacts.compactMap(\.value) }
        if let list = try? JSONDecoder().decode([CraftTolerant<CraftContact>].self, from: data) { return list.compactMap(\.value) }
        return nil
    }
}

// MARK: - Объём работ и сообщение мастеру

struct ScopeLine: Codable, Hashable {
    var name: String
    var quantity: Double?
    var unit: String = ""

    enum CodingKeys: String, CodingKey { case name, quantity, unit }

    /// «Укладка плитки на стены — 18,6 м²».
    var text: String {
        guard let q = quantity, q > 0 else { return name }
        let u = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = q >= 100 ? 0 : (q >= 10 ? 1 : 2)
        return name + " — " + CraftText.number(q, digits: digits) + (u.isEmpty ? "" : " " + CraftText.t(u))
    }
}

/// Что нужно сделать: специальность, заголовок («Санузел 4,2 м²»), строки с объёмами, место.
/// `marketLabor` — рыночная цена работ: показывается ТОЛЬКО пользователю и в сообщение не попадает.
struct WorkScope: Codable, Hashable {
    var trade: Trade?
    var title: String
    var lines: [ScopeLine]
    var place: String?
    var marketLabor: Double?
    /// true — `marketLabor` не цена рынка города, а ориентир (каталог окон и дверей, ориентир сметы студии):
    /// подпись «Ориентир 2026», а не «По рынку». nil — цена рынка (как раньше).
    var marketLaborIsGuide: Bool? = nil

    enum CodingKeys: String, CodingKey { case trade, title, lines, place, marketLabor, marketLaborIsGuide }

    init(trade: Trade? = nil, title: String, lines: [ScopeLine], place: String? = nil, marketLabor: Double? = nil,
         marketLaborIsGuide: Bool? = nil) {
        self.trade = trade
        self.title = title
        self.lines = lines
        self.place = place
        self.marketLabor = marketLabor
        self.marketLaborIsGuide = marketLaborIsGuide
    }

    /// Специальность: заданная или самая частая по строкам и заголовку.
    var resolvedTrade: Trade {
        if let trade { return trade }
        var counts: [Trade: Int] = [:]
        for line in lines { if let t = Trade.match(line.name) { counts[t, default: 0] += 1 } }
        if let best = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key.rawValue > $1.key.rawValue) }) { return best.key }
        return Trade.match(title) ?? .general
    }

    /// Строки, разложенные по специальностям (по названию работы), в порядке работ на объекте.
    /// `labor` — цена работ по строкам (тот же порядок), из неё `marketLabor` каждой группы.
    static func byTrade(lines: [ScopeLine], labor: [Double?] = [], place: String? = nil) -> [WorkScope] {
        var groups: [Trade: (lines: [ScopeLine], labor: Double)] = [:]
        for (i, line) in lines.enumerated() {
            let trade = Trade.classify(line.name)
            var g = groups[trade] ?? (lines: [], labor: 0)
            g.lines.append(line)
            if i < labor.count, let l = labor[i], l > 0 { g.labor += l }
            groups[trade] = g
        }
        return Trade.workOrder.compactMap { trade -> WorkScope? in
            guard let g = groups[trade], !g.lines.isEmpty else { return nil }
            return WorkScope(trade: trade, title: trade.title, lines: g.lines, place: place, marketLabor: g.labor > 0 ? g.labor : nil)
        }
    }
}

extension ScopeLine {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        quantity = (try? c.decodeIfPresent(Double.self, forKey: .quantity)) ?? nil
        unit = ((try? c.decodeIfPresent(String.self, forKey: .unit)) ?? nil) ?? ""
    }
}

extension WorkScope {
    /// Терпимое чтение: неизвестная специальность не роняет объём работ.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trade = ((try? c.decodeIfPresent(String.self, forKey: .trade)) ?? nil).flatMap(Trade.init(rawValue:))
        title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        lines = (((try? c.decodeIfPresent([CraftTolerant<ScopeLine>].self, forKey: .lines)) ?? nil) ?? []).compactMap(\.value)
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? nil
        marketLabor = (try? c.decodeIfPresent(Double.self, forKey: .marketLabor)) ?? nil
        marketLaborIsGuide = (try? c.decodeIfPresent(Bool.self, forKey: .marketLaborIsGuide)) ?? nil
    }
}

/// Честный запрос мастеру: что, сколько, где, когда — без рыночной цены.
struct CraftsmanBrief: Hashable {
    enum Materials: String, CaseIterable, Identifiable, Codable {
        case mine, master, discuss
        var id: String { rawValue }
        var title: String {
            switch self {
            case .mine: return "Мои"
            case .master: return "Мастера"
            case .discuss: return "Обсудим"
            }
        }
        var sentence: String {
            switch self {
            case .mine: return "Материалы покупаю сам(а)."
            case .master: return "Материалы — ваши, посчитайте вместе с ними."
            case .discuss: return "Кто покупает материалы — обсудим."
            }
        }
    }

    var scope: WorkScope
    var recipientName: String = ""
    /// Писать точный адрес; иначе — только город и район и «(точный адрес сообщу)».
    var exactAddress: Bool = false
    var address: String = ""
    /// Город и район для сообщения без точного адреса («Сочи, Хоста»).
    var area: String = ""
    var start: Date? = nil
    var durationDays: Int? = nil
    var materials: Materials = .discuss
    /// Бюджет, который назвал сам пользователь (никогда не рыночная цена).
    var budget: Double? = nil
    var link: String? = nil
    var askVisit: Bool = true

    /// Короткое SMS: не больше этого числа строк работ.
    static let shortLines = 6

    /// Где: точный адрес или район с пометкой.
    var placeText: String {
        let exact = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let rough = area.trimmingCharacters(in: .whitespacesAndNewlines)
        if exactAddress, !exact.isEmpty { return exact }
        let base = rough.isEmpty ? (scope.place ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : rough
        if base.isEmpty { return exact.isEmpty ? "" : CraftText.t("адрес сообщу") }
        return exact.isEmpty ? base : CraftText.f("%@ (точный адрес сообщу)", base)
    }

    func text(short: Bool = false) -> String {
        var out: [String] = []
        let name = recipientName.trimmingCharacters(in: .whitespacesAndNewlines)
        out.append(name.isEmpty ? CraftText.t("Здравствуйте!") : CraftText.f("Здравствуйте, %@!", name))
        let trade = scope.resolvedTrade
        let title = scope.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let what = (title.isEmpty || title == trade.title) ? "" : CraftText.t(title)
        let place = placeText
        let parts = [what, place].filter { !$0.isEmpty }
        if parts.isEmpty {
            out.append(CraftText.f("Нужен %@.", CraftText.t(trade.who)))
        } else {
            out.append(CraftText.f("Нужен %@: %@.", CraftText.t(trade.who), parts.joined(separator: ", ")))
        }
        let lines = scope.lines.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !lines.isEmpty {
            out.append(CraftText.t("Работы:"))
            let shown = short ? Array(lines.prefix(Self.shortLines)) : lines
            for line in shown { out.append("• " + lineText(line)) }
            if lines.count > shown.count { out.append(CraftText.f("…и ещё работ: %@", String(lines.count - shown.count))) }
        }
        if let start, let days = durationDays, days > 0 {
            out.append(CraftText.f("Начало: с %@, срок около %@ дн.", CraftText.dayMonth(start), String(days)))
        } else if let start {
            out.append(CraftText.f("Начало: с %@.", CraftText.dayMonth(start)))
        } else if let days = durationDays, days > 0 {
            out.append(CraftText.f("Срок около %@ дн.", String(days)))
        }
        out.append(CraftText.t(materials.sentence))
        if let budget, budget > 0 { out.append(CraftText.f("Бюджет на работу — около %@.", CraftText.money(budget))) }
        out.append(CraftText.t(askVisit ? "Сможете посчитать стоимость работы и приехать на замер?" : "Сможете посчитать стоимость работы?"))
        if let link, !link.isEmpty { out.append(CraftText.f("Подробности и план: %@", link)) }
        return out.joined(separator: "\n")
    }

    private func lineText(_ line: ScopeLine) -> String {
        var l = line
        l.name = CraftText.t(line.name)
        return l.text
    }
}

// MARK: - Что спросить и как проверить

enum CraftChecklist {
    /// Общие пункты договорённости до начала работ (русские ключи каталога).
    static let general: [String] = [
        "Договор подряда с перечнем работ и объёмами",
        "Аванс не больше 30 % (на материалы — под чеки)",
        "Оплата по этапам и актам",
        "Гарантия письменно (обычно 12–24 мес.)",
        "Кто покупает материалы и вывозит мусор",
        "Фото скрытых работ до закрытия",
        "Приёмка ровности стен и пола по СП 71.13330"
    ]

    /// Все пункты для специальности: общие, затем свои.
    static func items(for trade: Trade?) -> [String] { general + (trade?.questions ?? []) }
}

enum CraftChecks {
    struct Service: Hashable, Identifiable {
        let title: String
        let url: String
        var id: String { url }
    }

    /// Официальные проверки. Формы не заполняются по ссылке — ИНН копируется в буфер.
    static let services: [Service] = [
        Service(title: "Самозанятый (ФНС)", url: "https://npd.nalog.ru/check-status/"),
        Service(title: "ИП / организация (ЕГРЮЛ/ЕГРИП)", url: "https://egrul.nalog.ru/"),
        Service(title: "Долги у приставов (ФССП)", url: "https://fssp.gov.ru/iss/ip")
    ]

    /// ИНН: 10 цифр (организация) или 12 (ИП, самозанятый) с верными контрольными цифрами.
    static func isValidINN(_ raw: String) -> Bool {
        let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let d = digits.compactMap { $0.wholeNumberValue }
        func check(_ weights: [Int], _ count: Int) -> Int {
            (zip(weights, d.prefix(count)).reduce(0) { $0 + $1.0 * $1.1 } % 11) % 10
        }
        switch d.count {
        case 10:
            return check([2, 4, 10, 3, 5, 9, 4, 6, 8], 9) == d[9]
        case 12:
            return check([7, 2, 4, 10, 3, 5, 9, 4, 6, 8], 10) == d[10]
                && check([3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8], 11) == d[11]
        default:
            return false
        }
    }
}

// MARK: - Поиск мастеров и компаний (ссылки открываются в браузере или приложении)

enum CraftSearchLinks {
    /// Города Авито (адрес раздела). Нет в таблице — вся Россия, город добавляется в запрос.
    static let avitoSlugs: [String: String] = [
        "Москва": "moskva", "Санкт-Петербург": "sankt-peterburg", "Сочи": "sochi", "Краснодар": "krasnodar",
        "Новороссийск": "novorossiysk", "Анапа": "anapa", "Геленджик": "gelendzhik", "Ростов-на-Дону": "rostov-na-donu",
        "Ставрополь": "stavropol", "Волгоград": "volgograd", "Воронеж": "voronezh", "Казань": "kazan",
        "Нижний Новгород": "nizhniy_novgorod", "Самара": "samara", "Уфа": "ufa", "Пермь": "perm",
        "Екатеринбург": "ekaterinburg", "Челябинск": "chelyabinsk", "Тюмень": "tyumen", "Омск": "omsk",
        "Новосибирск": "novosibirsk", "Красноярск": "krasnoyarsk", "Симферополь": "simferopol", "Севастополь": "sevastopol",
        "Калининград": "kaliningrad", "Владивосток": "vladivostok", "Саратов": "saratov", "Тула": "tula", "Ярославль": "yaroslavl"
    ]

    private static func q(_ s: String) -> String { PhoneRU.encode(s) ?? "" }

    private static func withCity(_ query: String, _ city: String?) -> String {
        guard let city = city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty else { return query }
        return query + " " + city
    }

    /// Авито Услуги: https://www.avito.ru/<город>/predlozheniya_uslug?q=…
    static func avito(query: String, city: String?) -> URL? {
        let c = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let slug = avitoSlugs[c] {
            return URL(string: "https://www.avito.ru/\(slug)/predlozheniya_uslug?q=" + q(query))
        }
        return URL(string: "https://www.avito.ru/rossiya/predlozheniya_uslug?q=" + q(withCity(query, city)))
    }

    /// Яндекс Услуги: https://uslugi.yandex.ru/search?text=…
    static func yandexUslugi(query: String, city: String?) -> URL? {
        URL(string: "https://uslugi.yandex.ru/search?text=" + q(withCity(query, city)))
    }

    /// 2ГИС: https://2gis.ru/search/…
    static func twoGIS(query: String, city: String?) -> URL? {
        URL(string: "https://2gis.ru/search/" + q(withCity(query, city)))
    }

    /// Профи.ру через поиск Яндекса по сайту (у Профи нет стабильной ссылки поиска).
    static func profi(query: String, city: String?) -> URL? {
        URL(string: "https://yandex.ru/search/?text=" + q(withCity(query, city) + " site:profi.ru"))
    }

    /// Яндекс Карты: поиск рядом с точкой (официальные параметры ll, z, text).
    static func yandexMaps(query: String, latitude: Double?, longitude: Double?) -> URL? {
        var link = "https://yandex.ru/maps/?text=" + q(query)
        if let latitude, let longitude {
            link += "&ll=" + coordinate(longitude) + "%2C" + coordinate(latitude) + "&z=13"
        }
        return URL(string: link)
    }

    /// Яндекс Карты: маршрут на машине от текущего места до точки (rtext=~lat,lon).
    static func yandexRoute(latitude: Double, longitude: Double) -> URL? {
        URL(string: "https://yandex.ru/maps/?rtext=~" + coordinate(latitude) + "%2C" + coordinate(longitude) + "&rtt=auto")
    }

    private static func coordinate(_ v: Double) -> String { String(format: "%.6f", v) }
}

/// Сети магазинов — актуальные названия (2026): «Леруа Мерлен» → «Лемана ПРО», OBI → «DOM Лента».
enum StoreChain {
    /// Название сети по имени точки на карте или nil.
    static func recognize(_ name: String) -> String? {
        let norm = CraftText.normalized(name)
        let words = Set(CraftText.tokens(name))
        if norm.contains("лемана") || norm.contains("леруа") || norm.contains("leroy") || norm.contains("lemana") { return "Лемана ПРО (бывш. Леруа Мерлен)" }
        if norm.contains("петрович") { return "Петрович" }
        if norm.contains("dom лента") || norm.contains("дом лента") || words.contains("obi") || words.contains("оби") { return "DOM Лента (бывш. OBI)" }
        if norm.contains("максидом") { return "Максидом" }
        if norm.contains("бауцентр") { return "Бауцентр" }
        if norm.contains("всеинструменты") || norm.contains("vseinstrumenti") { return "ВсеИнструменты.ру" }
        if norm.contains("стройландия") { return "Стройландия" }
        return nil
    }
}

/// Категория поиска на карте: магазины по отделам или компании по специальности.
struct NearbyCategory: Hashable, Identifiable {
    let id: String
    /// Подпись чипа (русский ключ).
    let title: String
    /// Запрос MapKit.
    let query: String
    let icon: String

    static let stores: [NearbyCategory] = [
        NearbyCategory(id: "building", title: "Стройматериалы", query: "строительный магазин", icon: "cart.fill"),
        NearbyCategory(id: "plumbing", title: "Сантехника", query: "сантехника магазин", icon: "drop.fill"),
        NearbyCategory(id: "electric", title: "Электрика", query: "электротовары", icon: "bolt.fill"),
        NearbyCategory(id: "tiles", title: "Плитка", query: "керамическая плитка", icon: "square.grid.3x3.fill"),
        NearbyCategory(id: "windows", title: "Окна", query: "пластиковые окна", icon: "window.vertical.closed"),
        NearbyCategory(id: "doors", title: "Двери", query: "двери магазин", icon: "door.left.hand.closed"),
        NearbyCategory(id: "paints", title: "Краски", query: "лакокрасочные материалы", icon: "paintbrush.fill")
    ]

    /// Компании по специальности («укладка плитки», «электромонтажные работы»).
    static func company(_ trade: Trade) -> NearbyCategory {
        NearbyCategory(id: "trade." + trade.rawValue, title: trade.title, query: trade.mapQuery, icon: trade.icon)
    }

    /// Категории компаний: выбранная специальность первой, затем остальные по порядку работ.
    static func companies(first trade: Trade?) -> [NearbyCategory] {
        var order = Trade.workOrder
        if let trade, let i = order.firstIndex(of: trade) { order.remove(at: i); order.insert(trade, at: 0) }
        return order.map(company)
    }

    /// Категория по запросу: из таблицы магазинов или своя.
    static func forQuery(_ query: String) -> NearbyCategory {
        let q = CraftText.normalized(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if let known = stores.first(where: { CraftText.normalized($0.query) == q || CraftText.normalized($0.title) == q || $0.id == q }) { return known }
        if let trade = Trade.allCases.first(where: { CraftText.normalized($0.mapQuery) == q }) { return company(trade) }
        return NearbyCategory(id: "q." + q, title: query, query: query, icon: "magnifyingglass")
    }
}

// MARK: - Итог разговора

/// Звонок, начатый из приложения: после возвращения предлагаем записать, о чём договорились.
struct PendingCall: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var contactID: UUID? = nil
    var name: String
    var phone: String
    var trade: Trade? = nil
    var objectName: String? = nil
    var startedAt: Date = Date()

    /// Предлагать итог, пока звонок свежий (до 60 минут).
    func isFresh(now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(startedAt)
        return age >= 0 && age <= 60 * 60
    }

    /// «Сергей (плиточник)» или «Сергей».
    var who: String {
        guard let trade else { return name }
        return CraftText.f("%@ (%@)", name, CraftText.t(trade.who))
    }
}

enum CallRecap {
    /// Заголовок листа: «Разговор с Сергей (плиточник) — записать итог?».
    static func title(_ call: PendingCall) -> String { CraftText.f("Разговор: %@ — записать итог?", call.who) }

    /// Запись в журнал: «Звонок: Сергей (плиточник) — договорились…, 45 000 ₽, приедет 12 декабря, 8:00».
    static func diaryText(_ call: PendingCall, agreed: String, price: Double?, visit: Date?, callBack: Date?) -> String {
        var parts: [String] = []
        let a = agreed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { parts.append(a) }
        if let price, price > 0 { parts.append(CraftText.money(price)) }
        if let visit { parts.append(CraftText.f("приедет %@", CraftText.dayTime(visit))) }
        if let callBack { parts.append(CraftText.f("перезвонить %@", CraftText.dayTime(callBack))) }
        if parts.isEmpty { parts.append(CraftText.t("без договорённостей")) }
        return CraftText.f("Звонок: %@ — %@", call.who, parts.joined(separator: ", "))
    }

    /// Задача «Приезд мастера: Сергей (плиточник)».
    static func visitTask(_ call: PendingCall) -> String { CraftText.f("Приезд мастера: %@", call.who) }

    /// Задача «Перезвонить: Сергей (плиточник)».
    static func callBackTask(_ call: PendingCall) -> String { CraftText.f("Перезвонить: %@", call.who) }

    /// Цена из поля ввода: «45 000», «45000 ₽», «45 тыс» → 45000; пусто или мусор — nil.
    static func parsePrice(_ text: String) -> Double? {
        let norm = CraftText.normalized(text).replacingOccurrences(of: ",", with: ".")
        let thousands = norm.contains("тыс") || norm.hasSuffix("k") || norm.hasSuffix("к")
        // Первое число: цифры, одна точка, пробелы между разрядами.
        var kept = ""
        for ch in norm {
            if ch.isASCII && ch.isNumber { kept.append(ch) }
            else if ch == ".", !kept.isEmpty, !kept.contains(".") { kept.append(ch) }
            else if ch == " " || ch == "\u{00A0}" || ch == "\u{202F}" { continue }
            else if !kept.isEmpty { break }
        }
        while kept.hasSuffix(".") { kept.removeLast() }
        guard let value = Double(kept), value > 0 else { return nil }
        return thousands && value < 10_000 ? value * 1000 : value
    }
}
