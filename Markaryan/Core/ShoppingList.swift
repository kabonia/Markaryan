import Foundation

// MARK: - Закупки: список покупок из сметы
//
// Строки сметы, расчёта материалов комнаты и калькуляторов превращаются в позиции закупки: одинаковое из разных
// комнат сложено, количество округлено до упаковок (мешки 25/30/40 кг, коробки плитки в м², рулоны, вёдра, штуки)
// с запасом, позиции разложены по этапам (черновые, чистовые, электрика, сантехника, инструмент) и отделам магазина.
// Статусы «нужно → в корзине → куплено», план и факт цены, итоги и прогресс; память штрихкодов (код, однажды
// привязанный к товару, дальше отмечается сам); текст напоминания и «Отправить». Хранится JSON‑файлом на объект
// в Application Support. Чистый Foundation: собирается и проверяется на Linux (Tests/Shopping).
// Экран — Views/ShoppingListView.swift, сканер — Views/BarcodeScannerView.swift.

// MARK: - Тексты и числа

/// Тексты ядра — русские ключи каталога строк. Экран подставляет перевод (`ShoppingText.localize = { $0.tr }`)
/// и язык (`isRussian`); тесты на Linux работают с русским.
enum ShoppingText {
    /// Перевод русского ключа. По умолчанию — как есть.
    static var localize: (String) -> String = { $0 }
    /// Русские склонения («8 мешков по 30 кг»); на других языках — «8 × bag 30 kg».
    static var isRussian = true

    static func t(_ key: String) -> String { localize(key) }

    /// «5 коробок»: единица после числа; на других языках — перевод как есть.
    static func unit(_ unit: String, after count: Double) -> String { isRussian ? UnitWords.after(count, unit) : t(unit) }

    /// Русское множественное: 1 мешок, 2 мешка, 5 мешков, 11 мешков, 21 мешок.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let hundred = abs(n) % 100
        let ten = hundred % 10
        if hundred >= 11 && hundred <= 14 { return many }
        if ten == 1 { return one }
        if ten >= 2 && ten <= 4 { return few }
        return many
    }

    private static var formatters: [Int: NumberFormatter] = [:]
    private static var formattersLocale = ""

    /// Число в формате языка приложения («1,44», «2,5», «1 250»): до `digits` знаков после запятой, без лишних нулей.
    static func number(_ value: Double, digits: Int = 2) -> String {
        let locale = CalculationEngine.locale
        if locale.identifier != formattersLocale {
            formatters = [:]
            formattersLocale = locale.identifier
        }
        let formatter: NumberFormatter
        if let cached = formatters[digits] {
            formatter = cached
        } else {
            formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = max(0, digits)
            formatters[digits] = formatter
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Количество: крупное — целым, среднее — с десятыми, мелкое — с сотыми.
    static func quantity(_ value: Double) -> String {
        let size = abs(value)
        return number(value, digits: size >= 100 ? 0 : (size >= 10 ? 1 : 2))
    }

    /// Деньги целыми: «12 500 ₽».
    static func money(_ value: Double) -> String { CalculationEngine.money(value) }
}

// MARK: - Единицы

/// Единица после числа по‑русски: «5 коробок», «2,5 рулона», «47 точек». Сокращения («м²», «шт») не меняются.
enum UnitWords {
    private static let others: [String: (few: String, many: String)] = [
        "точка": ("точки", "точек"), "рейс": ("рейса", "рейсов"), "смена": ("смены", "смен"), "пара": ("пары", "пар"),
        "пачка": ("пачки", "пачек"), "набор": ("набора", "наборов")
    ]

    static func after(_ count: Double, _ unit: String) -> String {
        let forms = others[unit] ?? ShoppingPackKind.allCases.first { $0.forms.one == unit }.map { ($0.forms.few, $0.forms.many) }
        guard let forms, count.isFinite else { return unit }
        // Дробное — «2,5 коробки».
        guard let whole = Int(exactly: (count * 100).rounded() / 100) else { return forms.few }
        return ShoppingText.plural(whole, unit, forms.few, forms.many)
    }
}

enum ShoppingUnits {
    private static let aliases: [String: String] = [
        "шт.": "шт", "штук": "шт", "штука": "шт", "штуки": "шт", "pcs": "шт", "pc": "шт",
        "м2": "м²", "кв.м": "м²", "кв. м": "м²", "кв.м.": "м²", "m2": "м²", "м.кв.": "м²",
        "м3": "м³", "куб.м": "м³", "куб. м": "м³", "куб.м.": "м³", "m3": "м³",
        "п.м": "м", "п.м.": "м", "пог. м": "м", "пог.м": "м", "м.п.": "м", "мп": "м", "м.": "м", "пм": "м",
        "кг.": "кг", "kg": "кг", "л.": "л", "литр": "л", "литров": "л", "литра": "л",
        "тн": "т", "тонн": "т", "тонна": "т", "т.": "т",
        "компл.": "компл", "комплект": "компл", "к-т": "компл", "уп.": "уп", "упак.": "уп", "пар": "пара", "пары": "пара"
    ]

    /// «шт.» → «шт», «м2» → «м²», «куб.м» → «м³», «п.м» → «м».
    static func normalize(_ raw: String) -> String {
        let unit = raw.replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return aliases[unit] ?? unit
    }

    /// Единицы, которые покупают целыми штуками.
    static func isCountable(_ unit: String) -> Bool {
        let u = normalize(unit)
        return u.hasPrefix("шт") || ["компл", "набор", "уп", "пара", "лист", "рулон", "мешок", "упаковка", "банка", "ведро"].contains(u)
    }

    /// Сколько брать, если упаковки нет: штуки — целыми, бетон — по 0,5 м³ (мало — по 0,1), сыпучее — по 0,5 т,
    /// остальное — целыми от 10, иначе до десятых. Плавающая ошибка не добавляет лишнюю штуку.
    static func roundUp(_ value: Double, unit: String) -> Double {
        guard value > 1e-9 else { return 0 }
        let u = normalize(unit)
        func up(_ step: Double) -> Double { ((value / step) - 1e-6).rounded(.up) * step }
        if isCountable(u) { return max(1, up(1)) }
        switch u {
        case "м³": return value < 1 ? up(0.1) : up(0.5)
        case "т": return up(0.5)
        default: return value >= 10 ? up(1) : up(0.1)
        }
    }
}

// MARK: - Этапы и отделы

/// Этап закупки: в каком порядке и к каким работам покупать.
enum ShoppingStage: String, Codable, CaseIterable, Identifiable, Sendable {
    case rough, finish, electrical, plumbing, tools

    var id: String { rawValue }
    var title: String {
        switch self {
        case .rough: return "Черновые"
        case .finish: return "Чистовые"
        case .electrical: return "Электрика"
        case .plumbing: return "Сантехника"
        case .tools: return "Инструмент и расходники"
        }
    }
    /// Короткое имя для чипов.
    var shortTitle: String { self == .tools ? "Инструмент" : title }
    var symbol: String {
        switch self {
        case .rough: return "square.stack.3d.down.right.fill"
        case .finish: return "paintbrush.pointed.fill"
        case .electrical: return "bolt.fill"
        case .plumbing: return "drop.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        }
    }
}

/// Отдел строительного магазина. Порядок — как обычно идут по гипермаркету: инструмент и мелочь,
/// инженерия, отделка, а тяжёлое (смеси, стройматериалы) — ближе к кассе, чтобы не возить по залу.
enum ShoppingStoreSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case tools, fasteners, electrical, plumbing, paints, tiles, flooring, roofing, building, dryMixes, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .tools: return "Инструмент"
        case .fasteners: return "Крепёж и расходники"
        case .electrical: return "Электротовары"
        case .plumbing: return "Сантехника"
        case .paints: return "Краски и грунты"
        case .tiles: return "Плитка и керамогранит"
        case .flooring: return "Напольные покрытия"
        case .roofing: return "Кровля и фасад"
        case .building: return "Стройматериалы"
        case .dryMixes: return "Сухие смеси"
        case .other: return "Разное"
        }
    }
    var symbol: String {
        switch self {
        case .tools: return "hammer.fill"
        case .fasteners: return "screwdriver.fill"
        case .electrical: return "bolt.fill"
        case .plumbing: return "drop.fill"
        case .paints: return "paintbrush.fill"
        case .tiles: return "square.grid.3x3.fill"
        case .flooring: return "rectangle.split.3x1.fill"
        case .roofing: return "house.fill"
        case .building: return "shippingbox.fill"
        case .dryMixes: return "bag.fill"
        case .other: return "cart.fill"
        }
    }
}

/// Статус позиции.
enum ShoppingStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case needed, inCart, bought

    var id: String { rawValue }
    var title: String {
        switch self {
        case .needed: return "Нужно"
        case .inCart: return "В корзине"
        case .bought: return "Куплено"
        }
    }
}

// MARK: - Разбор названий: этап, отдел, статья бюджета, значок

enum ShoppingClassifier {
    /// Нижний регистр, «ё» → «е», лишние пробелы убраны.
    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Слова (буквы и цифры) нормализованного текста.
    private static func words(ofNormalized text: String) -> [Substring] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    /// Есть ли ключ: «краск» — начало слова («краска», «краски»), «=лак» — слово целиком,
    /// «мешки для мусора» (с пробелом) — фраза.
    static func matches(_ text: String, _ keys: [String]) -> Bool {
        let norm = normalized(text)
        let list = words(ofNormalized: norm)
        for key in keys {
            if key.hasPrefix("=") {
                let word = key.dropFirst()
                if list.contains(where: { $0 == word }) { return true }
            } else if key.contains(" ") {
                if norm.contains(key) { return true }
            } else if list.contains(where: { $0.hasPrefix(key) }) {
                return true
            }
        }
        return false
    }

    enum Keys {
        static let electrical = ["кабел", "провод", "розетк", "розеток", "выключател", "автомат", "=узо", "дифавтомат", "щиток", "щитк", "=щит",
                                 "электрощит", "подрозетник", "распаечн", "распредкоробк", "клемм", "светильник", "ламп", "светодиод",
                                 "удлинител", "изолент", "=wago", "ввг", "=nym", "электр"]
        static let plumbing = ["труб", "фитинг", "=кран", "краны", "крана", "смесител", "унитаз", "=ванна", "=ванны", "=ванну", "раковин",
                               "мойк", "сифон", "=трап", "трапа", "трапы", "коллектор", "водонагрев", "бойлер", "инсталляц", "канализац",
                               "полипропилен", "=ppr", "=pex", "металлопласт", "подводк", "=душ", "душев", "радиатор", "=котел", "котла",
                               "муфт", "тройник", "насос", "полотенцесушител", "гидроаккумулятор"]
        /// Не сантехника, хотя есть «труба»: профтруба, профильная труба, трубы на столбы.
        static let notPlumbing = ["профил", "профтруб", "столб"]
        static let tools = ["крестик", "клинь", "=свп", "клипс", "серпянк", "шкурк", "наждач", "скотч", "валик", "кист", "шпател",
                            "перчат", "мусор", "саморез", "дюбел", "гвозд", "анкер", "диск", "сверл", "=бур", "=буры", "насадк",
                            "миксер", "уровн", "=правило", "кельм", "терк", "губк", "кювет", "респиратор", "=очки", "рулетк", "=нож",
                            "лезви", "укрывн", "инструмент", "шуруп", "хомут", "крепеж", "малярн"]
        static let finish = ["плитк", "керамогранит", "мозаик", "плиточн", "затирк", "шпакл", "краск", "эмал", "=лак", "=обои", "обоев",
                             "обойн", "ламинат", "подложк", "плинтус", "паркет", "линолеум", "кварцвинил", "=spc", "межкомнатн", "двер",
                             "наличник", "добор", "герметик", "силикон", "декоратив", "молдинг", "натяжн", "покраск", "финишн", "потолочн",
                             // Окна и двери: откосы, сетки и фурнитура ставят после черновых работ.
                             "откос", "москит", "ручк", "защелк", "петл"]
        static let rough = ["штукатур", "стяжк", "пескобетон", "=цпс", "цемент", "песок", "песк", "песч", "щебен", "щебн", "=гравий",
                            "бетон", "арматур", "блок", "кирпич", "газобетон", "пенобетон", "гипсокартон", "=гкл", "профил", "утеплит",
                            "минват", "минеральн", "пеноплэкс", "пенопласт", "=эппс", "маяк", "уголк", "уголок", "гидроизол", "наливн",
                            "грунт", "демпфер", "фибр", "пленк", "сетк", "манжет", "опалуб", "доск", "=брус", "бруса", "брусок", "фанер",
                            "=osb", "=осб", "профнастил", "кровл", "черепиц", "мембран", "пароизол", "ветрозащ", "=пгп", "перемычк",
                            "кладочн", "раствор", "столб", "профтруб", "=лаги", "лага", "водосток", "водосточн", "=окно", "=окна",
                            "оконн", "стеклопакет", "свай", "фундамент", "ригел", "сайдинг", "фасад",
                            // Монтаж окон: подоконник, отлив, пена и ленты по ГОСТ 30971 — вместе с окном.
                            "подоконн", "=отлив", "отлива", "отливы", "пена монтаж", "монтажная пена", "псул"]
        static let paints = ["краск", "эмал", "=лак", "грунт", "валик", "кист", "малярн", "колер", "пропитк", "антисептик", "кювет",
                             "морилк", "олиф", "растворител", "уайт"]
        static let dryMixes = ["штукатур", "шпакл", "клей", "клея", "клеев", "смес", "пескобетон", "=цпс", "цемент", "наливн", "стяжк",
                               "гидроизол", "манжет", "демпфер", "фибр", "раствор", "=гипс", "ровнител", "кладочн"]
        static let tiles = ["плитк", "керамогранит", "мозаик", "затирк", "=свп", "клипс", "крестик", "губк", "плиточн"]
        static let flooring = ["ламинат", "подложк", "плинтус", "паркет", "линолеум", "кварцвинил", "=spc", "порож", "ковролин", "напольн"]
        static let roofing = ["кровл", "черепиц", "профнастил", "водосток", "водосточн", "конек", "конька", "сайдинг", "фасадн", "=фасад",
                              "софит", "ондулин", "битумн", "ендов", "снегозадерж"]
        static let fasteners = ["саморез", "дюбел", "гвозд", "анкер", "=болт", "болты", "шуруп", "хомут", "скотч", "серпянк", "шкурк",
                                "наждач", "мусор", "перчат", "лент", "крепеж", "укрывн", "ручк", "защелк", "петл", "пена монтаж",
                                "монтажная пена", "псул"]
        static let toolsSection = ["шпател", "кельм", "=правило", "уровн", "миксер", "насадк", "диск", "сверл", "=бур", "=буры", "перфоратор",
                                   "дрел", "шуруповерт", "=нож", "рулетк", "терк", "ведр", "респиратор", "=очки", "лезви", "инструмент",
                                   "=набор", "отвертк", "молот", "=пила", "ножовк", "лобзик", "болгарк", "стремянк"]
        static let building = ["блок", "кирпич", "газобетон", "пенобетон", "гипсокартон", "=гкл", "профил", "утеплит", "минват", "минеральн",
                               "пеноплэкс", "пенопласт", "=эппс", "маяк", "уголк", "уголок", "арматур", "бетон", "песок", "песк", "песч",
                               "щебен", "щебн", "=гравий", "доск", "=брус", "бруса", "брусок", "фанер", "=osb", "=осб", "сетк", "пленк",
                               "мембран", "пароизол", "ветрозащ", "столб", "профтруб", "=лаги", "лага", "перемычк", "опалуб", "=окно",
                               "=окна", "оконн", "стеклопакет", "свай", "=пгп", "пиломатериал", "балк", "ригел",
                               "подоконн", "откос", "=отлив", "отлива", "отливы", "москит", "двер", "межкомнатн", "наличник", "добор"]
        /// Дизайнерское (плитка, обои): из разных комнат не складываем — у каждой своя коллекция.
        static let designSpecific = ["плитк", "керамогранит", "мозаик", "=обои", "обоев"]
        /// Вещи: сколько нужно, столько и покупают, в чём бы их ни считали.
        static let single = ["двер", "межкомнатн", "=окно", "=окна", "=окон", "оконн", "стеклопакет", "москит", "смесител", "унитаз", "=ванна",
                             "=ванны", "=ванну", "раковин", "инсталляц", "радиатор", "водонагрев", "бойлер", "насос", "полотенцесушител",
                             "розетк", "розеток", "выключател", "светильник", "люстр", "щиток", "щитк", "ручк", "ручек", "петл", "петель",
                             "защелк", "плиткорез",
                             "краскопульт", "валик", "кист", "кювет", "техник", "мебел", "шкаф"]
        /// Считают штуками, но режут, бьют и теряют: запас нужен.
        static let cutByPiece = ["плитк", "плиточ", "керамогранит", "мозаик", "ступен", "кирпич", "клинкер", "блок", "газобетон", "пенобетон", "=пгп",
                                 "гипсокартон", "=гкл", "=гипс", "фанер", "=osb", "=осб", "панел", "профил", "профнастил", "черепиц",
                                 "сайдинг", "кровл", "маяк", "уголок", "уголк", "доск", "досок", "=брус", "брусок", "арматур", "сетк", "утеплит",
                                 "минват", "пеноплэкс", "пенопласт", "=эппс", "ламинат", "паркет", "кварцвинил", "=spc", "линолеум",
                                 "подложк", "плинтус", "=обои", "обоев", "штукатур", "шпакл", "=клей", "клея", "=смесь", "=смеси", "=цпс",
                                 "пескобетон", "цемент", "затирк", "ровнител", "краск", "эмал", "=лак", "грунт", "саморез", "дюбел",
                                 "гвозд", "шуруп", "клипс", "=свп", "крестик"]
        static let foundation = ["бетон", "арматур", "опалуб", "фундамент", "свай"]
        static let walls = ["блок", "кирпич", "газобетон", "пенобетон", "перемычк", "кладочн", "=брус", "бруса", "перекрыт", "=окно", "=окна",
                            "оконн", "стеклопакет", "балк"]
        static let roof = ["кровл", "черепиц", "водосток", "водосточн", "конек", "конька", "ондулин", "ендов", "снегозадерж"]
        static let facade = ["фасадн", "=фасад", "сайдинг", "клинкер", "софит"]
    }

    static func isPlumbing(_ name: String) -> Bool { matches(name, Keys.plumbing) && !matches(name, Keys.notPlumbing) }

    /// Этап по названию: инженерия и расходники — по словам, остальное — по подсказке источника (группа расчёта),
    /// затем по словам; не узнали — сыпучее и бетон в черновые, прочее в чистовые.
    static func stage(for name: String, unit: String = "", hint: ShoppingStage? = nil) -> ShoppingStage {
        if matches(name, Keys.electrical) { return .electrical }
        if isPlumbing(name) { return .plumbing }
        if matches(name, Keys.tools) { return .tools }
        if let hint { return hint }
        if matches(name, Keys.finish) { return .finish }
        if matches(name, Keys.rough) { return .rough }
        let u = ShoppingUnits.normalize(unit)
        return u == "м³" || u == "т" ? .rough : .finish
    }

    /// Отдел магазина по названию.
    static func section(for name: String) -> ShoppingStoreSection {
        if matches(name, Keys.electrical) { return .electrical }
        if isPlumbing(name) { return .plumbing }
        if matches(name, Keys.paints) { return .paints }
        if matches(name, Keys.dryMixes) { return .dryMixes }
        if matches(name, Keys.tiles) { return .tiles }
        if matches(name, Keys.flooring) { return .flooring }
        if matches(name, Keys.roofing) { return .roofing }
        if matches(name, Keys.fasteners) { return .fasteners }
        if matches(name, Keys.toolsSection) { return .tools }
        if matches(name, Keys.building) { return .building }
        return .other
    }

    /// Статья бюджета объекта для траты (как в `ProjectBudgetItem.defaults`).
    static func budgetTitle(for name: String, stage: ShoppingStage) -> String {
        if stage == .electrical || stage == .plumbing { return "Инженерия" }
        if matches(name, Keys.walls) { return "Коробка" }
        if matches(name, Keys.foundation) { return "Фундамент" }
        if matches(name, Keys.roof) { return "Кровля" }
        if matches(name, Keys.facade) { return "Фасад" }
        return "Отделка"
    }

    /// Значок плитки строки: по товару, иначе по отделу.
    static func symbol(for name: String, section: ShoppingStoreSection) -> String {
        if matches(name, ["ламп", "светильник", "светодиод"]) { return "lightbulb.fill" }
        if matches(name, ["розетк", "выключател"]) { return "powerplug.fill" }
        if matches(name, ["утеплит", "минват", "пеноплэкс", "пенопласт", "=эппс"]) { return "thermometer.snowflake" }
        if matches(name, ["блок", "кирпич", "газобетон", "пенобетон"]) { return "square.stack.3d.up.fill" }
        if matches(name, ["бетон"]) { return "cube.fill" }
        if matches(name, ["перчат"]) { return "hand.raised.fill" }
        if matches(name, ["мусор"]) { return "trash.fill" }
        if matches(name, ["валик"]) { return "paintbrush.pointed.fill" }
        return section.symbol
    }

    static func isDesignSpecific(_ name: String) -> Bool { matches(name, Keys.designSpecific) }

    /// Нужен ли запас в процентах. Он — на подрезку, бой и перерасход: плитка, смеси, кабель, профиль, кирпич. Вещь берут ровно
    /// столько, сколько нужно: второй смеситель, дверь или розетка — лишние деньги.
    static func takesReserve(name: String, unit: String) -> Bool {
        if matches(name, Keys.single) { return false }
        guard ShoppingUnits.isCountable(unit) else { return true }
        if matches(name, Keys.electrical) || isPlumbing(name) || matches(name, Keys.toolsSection) { return false }
        return matches(name, Keys.cutByPiece)
    }

    /// Название без поверхности: «Плиточный клей — стены до 2,40 м» → «Плиточный клей». У плитки и обоев поверхность
    /// остаётся: это разные товары.
    static func baseName(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDesignSpecific(clean), let dash = clean.range(of: " — ") else { return clean }
        let base = clean[..<dash.lowerBound].trimmingCharacters(in: .whitespaces)
        return base.isEmpty ? clean : base
    }

    /// Ключ слияния: название без поверхности + единица. Плитка и обои — ещё и с источником (не складываются).
    static func matchKey(name: String, unit: String, source: String?) -> String {
        let base = normalized(baseName(name)) + "|" + ShoppingUnits.normalize(unit)
        if let source, isDesignSpecific(name) { return base + "|" + source }
        return base
    }
}

// MARK: - Упаковки

/// Вид упаковки и его формы: один, два, пять, «за …».
enum ShoppingPackKind: String, Codable, CaseIterable, Sendable {
    case bag, box, roll, bucket, canister, can, pack, plank, sheet, pipe, coil

    var forms: (one: String, few: String, many: String, accusative: String) {
        switch self {
        case .bag: return ("мешок", "мешка", "мешков", "мешок")
        case .box: return ("коробка", "коробки", "коробок", "коробку")
        case .roll: return ("рулон", "рулона", "рулонов", "рулон")
        case .bucket: return ("ведро", "ведра", "вёдер", "ведро")
        case .canister: return ("канистра", "канистры", "канистр", "канистру")
        case .can: return ("банка", "банки", "банок", "банку")
        case .pack: return ("упаковка", "упаковки", "упаковок", "упаковку")
        case .plank: return ("планка", "планки", "планок", "планку")
        case .sheet: return ("лист", "листа", "листов", "лист")
        case .pipe: return ("труба", "трубы", "труб", "трубу")
        case .coil: return ("бухта", "бухты", "бухт", "бухту")
        }
    }

    var title: String { forms.one }

    /// По первому слову подписи: «мешок», «коробка», «канистра»…
    static func parse(_ word: String) -> ShoppingPackKind? {
        let w = ShoppingClassifier.normalized(word)
        let table: [(String, ShoppingPackKind)] = [
            ("меш", .bag), ("короб", .box), ("рулон", .roll), ("ведр", .bucket), ("ведер", .bucket), ("канистр", .canister),
            ("банк", .can), ("упаков", .pack), ("пачк", .pack), ("планк", .plank), ("лист", .sheet), ("труб", .pipe),
            ("хлыст", .pipe), ("бухт", .coil)
        ]
        return table.first { w.hasPrefix($0.0) }?.1
    }
}

/// Упаковка: вид, сколько в ней (в единицах позиции) и единица — «мешок 25 кг».
struct ShoppingPackage: Codable, Equatable, Hashable, Sendable {
    var kind: ShoppingPackKind
    var size: Double
    var unit: String

    init(kind: ShoppingPackKind, size: Double, unit: String) {
        self.kind = kind
        self.size = size
        self.unit = ShoppingUnits.normalize(unit)
    }

    /// «мешок 25 кг» (на других языках — переводом слов).
    var label: String {
        ShoppingText.t(kind.title) + " " + ShoppingText.number(size) + " " + ShoppingText.t(unit)
    }

    /// Разбор подписи упаковки из расчёта: «мешок 25 кг», «коробка ≈ 1,44 м²», «упаковка 100 шт», «планка 2,5 м».
    static func parse(_ text: String?) -> ShoppingPackage? {
        guard let text else { return nil }
        let words = text.replacingOccurrences(of: "≈", with: " ").replacingOccurrences(of: "~", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\u{00a0}" }).map(String.init)
        guard let first = words.first, let kind = ShoppingPackKind.parse(first),
              let numberIndex = words.firstIndex(where: { CalculationEngine.parse($0) != nil }), numberIndex > 0,
              let size = CalculationEngine.parse(words[numberIndex]), size > 0 else { return nil }
        let unit = ShoppingUnits.normalize(words[(numberIndex + 1)...].joined(separator: " "))
        guard !unit.isEmpty else { return nil }
        return ShoppingPackage(kind: kind, size: size, unit: unit)
    }

    /// Упаковка, если источник её не дал: мешки 20/25/30/40/50 кг, затирка 2 кг, гидроизоляция 15 кг, краска 2,5/4,5/9 л,
    /// грунт 5/10 л, плитка — коробка 1,44 м², ламинат 2 м², подложка и обои — рулоны, плинтус 2,5 м, профтруба 6 м,
    /// саморезы по 200, клипсы СВП по 100. Не уверены — nil (покупается в единицах расчёта).
    static func infer(name: String, unit: String, quantity: Double) -> ShoppingPackage? {
        let m = { (keys: [String]) in ShoppingClassifier.matches(name, keys) }
        switch ShoppingUnits.normalize(unit) {
        case "кг":
            if m(["затирк"]) { return ShoppingPackage(kind: .pack, size: 2, unit: "кг") }
            if m(["гидроизол"]) { return ShoppingPackage(kind: .bucket, size: 15, unit: "кг") }
            if m(["наливн", "ровнител"]) { return ShoppingPackage(kind: .bag, size: 25, unit: "кг") }
            if m(["шпакл"]) { return ShoppingPackage(kind: .bag, size: 20, unit: "кг") }
            if m(["штукатур"]) { return ShoppingPackage(kind: .bag, size: m(["цемент"]) ? 25 : 30, unit: "кг") }
            if m(["клей", "клея", "клеев"]) { return ShoppingPackage(kind: .bag, size: 25, unit: "кг") }
            if m(["пескобетон", "=цпс", "стяжк", "кладочн", "раствор"]) { return ShoppingPackage(kind: .bag, size: 40, unit: "кг") }
            if m(["цемент"]) { return ShoppingPackage(kind: .bag, size: 50, unit: "кг") }
            if m(["песок", "песк", "щебен", "щебн", "=гравий"]) && quantity < 1000 { return ShoppingPackage(kind: .bag, size: 50, unit: "кг") }
        case "л":
            if m(["краск", "эмал"]) {
                if quantity <= 2.5 { return ShoppingPackage(kind: .can, size: 2.5, unit: "л") }
                if quantity <= 4.5 { return ShoppingPackage(kind: .can, size: 4.5, unit: "л") }
                return ShoppingPackage(kind: .bucket, size: 9, unit: "л")
            }
            if m(["грунт"]) { return ShoppingPackage(kind: .canister, size: quantity <= 5 ? 5 : 10, unit: "л") }
        case "м²":
            if m(["плитк", "керамогранит"]) { return ShoppingPackage(kind: .box, size: 1.44, unit: "м²") }
            if m(["ламинат", "кварцвинил"]) { return ShoppingPackage(kind: .pack, size: 2, unit: "м²") }
            if m(["подложк"]) { return ShoppingPackage(kind: .roll, size: 10, unit: "м²") }
            if m(["=обои", "обоев"]) { return ShoppingPackage(kind: .roll, size: 5.3, unit: "м²") }
        case "м":
            if m(["плинтус"]) { return ShoppingPackage(kind: .plank, size: 2.5, unit: "м") }
            if m(["демпфер"]) { return ShoppingPackage(kind: .roll, size: 25, unit: "м") }
            if m(["гидроизол"]) && m(["лент"]) { return ShoppingPackage(kind: .roll, size: 10, unit: "м") }
            if m(["профтруб"]) || (m(["труб"]) && m(["профил"])) { return ShoppingPackage(kind: .pipe, size: 6, unit: "м") }
        case "шт":
            if m(["саморез", "шуруп"]) && quantity >= 100 { return ShoppingPackage(kind: .pack, size: 200, unit: "шт") }
            if m(["клипс", "=свп"]) { return ShoppingPackage(kind: .pack, size: 100, unit: "шт") }
            if m(["дюбел"]) && quantity >= 50 { return ShoppingPackage(kind: .pack, size: 100, unit: "шт") }
        default:
            break
        }
        return nil
    }
}

// MARK: - Источники

/// Откуда строки: ключ (повторное добавление того же источника не задваивает) и подпись («Ванная»).
struct ShoppingImportSource: Codable, Equatable, Hashable, Sendable {
    var key: String
    var title: String

    init(key: String, title: String) {
        self.key = key
        self.title = title
    }
}

/// Строка сметы или расчёта: название, количество в расчётных единицах, упаковки (если источник их посчитал), цена.
struct ShoppingSourceLine: Equatable, Sendable {
    var name: String
    var quantity: Double
    var unit: String
    var packs: Int? = nil
    var pack: String? = nil
    /// Цена за расчётную единицу (₽/кг, ₽/м², ₽/шт).
    var unitPrice: Double? = nil
    /// Цена за упаковку (₽/мешок).
    var packPrice: Double? = nil
    /// Ориентир за единицу, с которым строка могла лечь в список раньше: стоит он — его сменит цена из магазина.
    var guidePrice: Double? = nil
    var norm: String? = nil
    /// Этап по группе расчёта («Штукатурка стен» → черновые).
    var stageHint: ShoppingStage? = nil
    /// Запас на подрезку уже в количестве (расчёт комнаты, калькулятор «с запасом»): общий запас списка к строке не прибавляется.
    var reserveIncluded: Bool? = nil

    init(name: String, quantity: Double, unit: String, packs: Int? = nil, pack: String? = nil, unitPrice: Double? = nil,
         packPrice: Double? = nil, guidePrice: Double? = nil, norm: String? = nil, stageHint: ShoppingStage? = nil, reserveIncluded: Bool? = nil) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.packs = packs
        self.pack = pack
        self.unitPrice = unitPrice
        self.packPrice = packPrice
        self.guidePrice = guidePrice
        self.norm = norm
        self.stageHint = stageHint
        self.reserveIncluded = reserveIncluded
    }
}

/// Итог слияния: сколько позиций добавлено, обновлено и убрано.
struct ShoppingMergeReport: Equatable, Sendable {
    var added = 0
    var updated = 0
    var removed = 0
    var changed: Bool { added + updated + removed > 0 }
}

// MARK: - Позиция

/// Товар записан в «Потрачено»: сколько единиц, на какую сумму и какой покупкой. Докупили — прибавляется ещё одна запись.
struct ShoppingRecorded: Codable, Equatable, Sendable {
    /// Номер покупки (`SpendRecord.purchaseID`); nil — решили не записывать или записала прежняя версия: эту сумму не двигаем.
    var purchase: UUID?
    /// Сколько единиц покупки; 0 — запись сняли (товар вернули или отменили).
    var count: Double
    /// По каким ценам списка записано, ₽.
    var amount: Double
    /// Когда записали или поправили — по этому времени сходятся записи двух человек.
    var at: Date
}

struct ShoppingItem: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// Ключ слияния (`ShoppingClassifier.matchKey`): одинаковое из разных комнат и расчётов — одна позиция.
    var key: String
    var name: String
    /// Расчётная единица: кг, м², м, л, шт, м³.
    var unit: String
    /// Сколько нужно в расчётных единицах — сумма вкладов источников (у своей позиции — как ввели).
    var quantity: Double
    /// Вклад каждого источника (ключ → количество): повторное добавление источника заменяет его вклад.
    var contributions: [String: Double]
    var package: ShoppingPackage?
    /// Упаковок по расчёту источника, если подпись упаковки не разобрали.
    var fixedPacks: Int?
    var packLabel: String?
    /// Сколько покупать — вручную (упаковок или единиц); nil — по расчёту.
    var manualCount: Double?
    var stage: ShoppingStage
    var section: ShoppingStoreSection
    var status: ShoppingStatus
    /// Сколько уже куплено (в единицах покупки). Больше нуля при статусе «нужно» — надо докупить.
    var boughtCount: Double
    /// Цена за единицу покупки (мешок, коробку, штуку): план — из сметы или вручную, факт — что заплатили.
    var plannedPrice: Double?
    var actualPrice: Double?
    /// Сколько из потраченного уже записано в траты объекта, ₽. Прежняя версия считала только по этой сумме.
    var spentRecorded: Double
    /// Чем записан в «Потрачено». По количеству, а не по сумме: чек знает точную сумму, и цена, вписанная потом, не прибавит
    /// покупку второй раз. Пусто — не записан или список прежней версии (тогда — `spentRecorded`).
    var recorded: [ShoppingRecorded]
    /// Штрихкоды товара, которые привязали к позиции.
    var barcodes: [String]
    var note: String
    /// Откуда норма: «5,5 кг/м², гребёнка 10 мм».
    var norm: String?
    /// Добавлено вручную или сканером (не из расчёта).
    var custom: Bool
    var addedAt: Date
    var boughtAt: Date?
    /// «Где купить»: магазин, где купили или выбрали, ссылка на товар и артикул.
    var storeName: String?
    var productURL: String?
    var article: String?
    /// Запас уже в количестве источника — общий запас списка не прибавляется (nil — старые позиции и свои).
    var reserveIncluded: Bool?
    /// Когда поправили «что нужно», когда — отметку «куплено» и когда — цену по факту: по ним список сливается с правками
    /// соавтора (внизу файла). nil — не трогали: собрано из расчётов само или прежней версией.
    var needAt: Date? = nil
    var markAt: Date? = nil
    var priceAt: Date? = nil
    /// Кто взял или положил в корзину: имя в общем объекте; nil — не сказано. Второй видит его в строке и не берёт то же самое.
    var takenBy: String? = nil
    /// Сколько упаковок осталось лишних — вписал человек; 0 — «оставлю себе», nil — считаем сами (Leftovers.swift).
    var leftover: Double? = nil

    init(id: UUID = UUID(), key: String, name: String, unit: String, quantity: Double, contributions: [String: Double] = [:],
         package: ShoppingPackage? = nil, fixedPacks: Int? = nil, packLabel: String? = nil, manualCount: Double? = nil,
         stage: ShoppingStage, section: ShoppingStoreSection, status: ShoppingStatus = .needed, boughtCount: Double = 0,
         plannedPrice: Double? = nil, actualPrice: Double? = nil, spentRecorded: Double = 0, recorded: [ShoppingRecorded] = [],
         barcodes: [String] = [],
         note: String = "", norm: String? = nil, custom: Bool = false, addedAt: Date = Date(), boughtAt: Date? = nil,
         storeName: String? = nil, productURL: String? = nil, article: String? = nil, reserveIncluded: Bool? = nil) {
        self.id = id
        self.key = key
        self.name = name
        self.unit = ShoppingUnits.normalize(unit)
        self.quantity = quantity
        self.contributions = contributions
        self.package = package
        self.fixedPacks = fixedPacks
        self.packLabel = packLabel
        self.manualCount = manualCount
        self.stage = stage
        self.section = section
        self.status = status
        self.boughtCount = boughtCount
        self.plannedPrice = plannedPrice
        self.actualPrice = actualPrice
        self.spentRecorded = spentRecorded
        self.recorded = recorded
        self.barcodes = barcodes
        self.note = note
        self.norm = norm
        self.custom = custom
        self.addedAt = addedAt
        self.boughtAt = boughtAt
        self.storeName = storeName
        self.productURL = productURL
        self.article = article
        self.reserveIncluded = reserveIncluded
    }

    /// Позиция из строки источника.
    init(line: ShoppingSourceLine, key: String, source: ShoppingImportSource, now: Date) {
        let name = ShoppingClassifier.baseName(line.name)
        let unit = ShoppingUnits.normalize(line.unit)
        var package: ShoppingPackage?
        var fixedPacks: Int?
        if let parsed = ShoppingPackage.parse(line.pack), parsed.unit == unit {
            package = parsed
        } else if let packs = line.packs, packs > 0 {
            fixedPacks = packs
        } else {
            package = ShoppingPackage.infer(name: name, unit: unit, quantity: line.quantity)
        }
        let stage = ShoppingClassifier.stage(for: name, unit: unit, hint: line.stageHint)
        self.init(key: key, name: name, unit: unit, quantity: line.quantity, contributions: [source.key: line.quantity],
                  package: package, fixedPacks: fixedPacks, packLabel: fixedPacks == nil ? nil : line.pack,
                  stage: stage, section: ShoppingClassifier.section(for: name),
                  plannedPrice: ShoppingItem.price(of: line, package: package), norm: line.norm, addedAt: now,
                  reserveIncluded: line.reserveIncluded)
    }

    /// Цена строки за единицу покупки: за упаковку как есть, за расчётную единицу × размер упаковки.
    static func price(of line: ShoppingSourceLine, package: ShoppingPackage?) -> Double? {
        if let price = line.packPrice, price > 0, price.isFinite { return price }
        guard let price = line.unitPrice, price > 0, price.isFinite else { return nil }
        if let package { return price * package.size }
        return line.packs == nil ? price : nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, name, unit, quantity, contributions, package, fixedPacks, packLabel, manualCount, stage, section, status
        case boughtCount, plannedPrice, actualPrice, spentRecorded, recorded, barcodes, note, norm, custom, addedAt, boughtAt
        case storeName, productURL, article, reserveIncluded, needAt, markAt, priceAt, takenBy, leftover
    }

    /// Чтение с запасом на будущее: чего нет в файле — по умолчанию, незнакомый этап или статус не ломают список.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        func optional<T: Decodable>(_ key: CodingKeys, _ type: T.Type) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        let name = try c.decode(String.self, forKey: .name)
        let unit = ShoppingUnits.normalize(value(.unit, "шт"))
        self.id = value(.id, UUID())
        self.name = name
        self.unit = unit
        self.key = value(.key, ShoppingClassifier.matchKey(name: name, unit: unit, source: nil))
        self.quantity = value(.quantity, 0.0)
        self.contributions = value(.contributions, [String: Double]())
        self.package = optional(.package, ShoppingPackage.self)
        self.fixedPacks = optional(.fixedPacks, Int.self)
        self.packLabel = optional(.packLabel, String.self)
        self.manualCount = optional(.manualCount, Double.self)
        self.stage = optional(.stage, ShoppingStage.self) ?? ShoppingClassifier.stage(for: name, unit: unit)
        self.section = optional(.section, ShoppingStoreSection.self) ?? ShoppingClassifier.section(for: name)
        self.status = value(.status, ShoppingStatus.needed)
        self.boughtCount = value(.boughtCount, 0.0)
        self.plannedPrice = optional(.plannedPrice, Double.self)
        self.actualPrice = optional(.actualPrice, Double.self)
        self.spentRecorded = value(.spentRecorded, 0.0)
        self.recorded = value(.recorded, [ShoppingTolerant<ShoppingRecorded>]()).compactMap(\.value)
        self.barcodes = value(.barcodes, [String]())
        self.note = value(.note, "")
        self.norm = optional(.norm, String.self)
        self.custom = value(.custom, false)
        self.addedAt = value(.addedAt, Date())
        self.boughtAt = optional(.boughtAt, Date.self)
        self.storeName = optional(.storeName, String.self)
        self.productURL = optional(.productURL, String.self)
        self.article = optional(.article, String.self)
        self.reserveIncluded = optional(.reserveIncluded, Bool.self)
        self.needAt = optional(.needAt, Date.self)
        self.markAt = optional(.markAt, Date.self)
        self.priceAt = optional(.priceAt, Date.self)
        self.takenBy = optional(.takenBy, String.self)
        self.leftover = optional(.leftover, Double.self)
        // Залипшую цифру карточка записывала как есть и потом не открывалась.
        if !(boughtCount < Self.countLimit) { boughtCount = buyCount() }
    }

    /// Больше миллиарда мешков не покупают: это опечатка.
    static let countLimit = 1e9

    /// Ключ для памяти штрихкодов: название и единица, без источника.
    var memoryKey: String { ShoppingClassifier.matchKey(name: name, unit: unit, source: nil) }
    var symbol: String { ShoppingClassifier.symbol(for: name, section: section) }
    var budgetTitle: String { ShoppingClassifier.budgetTitle(for: name, stage: stage) }
    var isBought: Bool { status == .bought }

    /// Сумма вкладов источников (у своих позиций количество не трогаем). Упаковки без разбора — пропорционально.
    mutating func recalculate() {
        guard !custom else { return }
        let total = contributions.values.reduce(0, +)
        if let packs = fixedPacks {
            fixedPacks = total <= 1e-9 ? 0 : (quantity > 1e-9 ? max(1, Int((Double(packs) * total / quantity - 1e-6).rounded(.up))) : packs)
        }
        quantity = total
    }

    /// Общий запас списка относится к позиции: не своя, запас ещё не учтён в расчёте источника, и это не штучная вещь.
    var takesListReserve: Bool {
        !custom && reserveIncluded != true && ShoppingClassifier.takesReserve(name: name, unit: unit)
    }

    /// Сколько покупать (упаковок или единиц): вручную — как задали; иначе по расчёту с запасом `reserve` (0,05 = 5 %).
    /// Запас прибавляется один раз: если источник его уже учёл (`reserveIncluded`), общий запас списка не добавляется.
    func buyCount(reserve: Double = 0) -> Double {
        if let manualCount { return max(0, manualCount) }
        let factor = takesListReserve ? 1 + min(max(reserve, 0), 1) : 1
        let need = quantity * factor
        guard need > 1e-9 else { return 0 }
        if let package, package.size > 0 { return max(1, ((need / package.size) - 1e-6).rounded(.up)) }
        if let fixedPacks { return max(0, (Double(fixedPacks) * factor - 1e-6).rounded(.up)) }
        if custom && !ShoppingUnits.isCountable(unit) { return need }
        return ShoppingUnits.roundUp(need, unit: unit)
    }

    /// Сколько ещё купить: всё, что не куплено (у купленной — ноль).
    func remainingCount(reserve: Double = 0) -> Double {
        status == .bought ? 0 : max(0, buyCount(reserve: reserve) - boughtCount)
    }

    /// Надо докупить: часть уже куплена, но расчёт вырос.
    func topUpCount(reserve: Double = 0) -> Double? {
        guard status != .bought, boughtCount > 1e-9 else { return nil }
        let rest = remainingCount(reserve: reserve)
        return rest > 1e-9 ? rest : nil
    }

    /// «8 мешков по 30 кг», «36 шт», «2,5 м³»; на других языках — «8 × bag 30 kg».
    func buyText(reserve: Double = 0) -> String { countText(buyCount(reserve: reserve)) }

    /// Количество в единицах покупки этой позиции: «3 мешка по 30 кг», «12 шт».
    func countText(_ count: Double) -> String {
        // Ручное «Количество» не ограничено сверху: 20 цифр в Int() — падение при каждом показе списка.
        let whole = count.isFinite ? Int(exactly: count.rounded()) : nil
        if let package, let n = whole {
            guard ShoppingText.isRussian else { return "\(n) × " + package.label }
            let forms = package.kind.forms
            let word = ShoppingText.plural(n, forms.one, forms.few, forms.many)
            let size = ShoppingText.number(package.size) + " " + package.unit
            return n == 1 ? "1 \(word) \(size)" : "\(n) \(word) по \(size)"
        }
        if fixedPacks != nil, let label = packLabel, !label.isEmpty, let n = whole {
            return "\(n) × " + ShoppingText.t(label)
        }
        return ShoppingText.quantity(count) + " " + ShoppingText.unit(unit, after: count)
    }

    /// «нужно 226 кг» — когда покупаем упаковками (иначе совпадает с количеством покупки).
    var needText: String? {
        guard package != nil || fixedPacks != nil, quantity > 1e-9 else { return nil }
        return ShoppingText.t("нужно") + " " + ShoppingText.quantity(quantity) + " " + ShoppingText.unit(unit, after: quantity)
    }

    /// Откуда количество: «нужно 7,3 м² + запас 10 %» (общий запас списка) или «нужно 226 кг, запас уже учтён»
    /// (расчёт источника). Вручную заданное количество и свои позиции — как `needText`.
    func needText(reserve: Double) -> String? {
        // Свойство `needText` (без запаса) — явным типом, чтобы не спутать с этим методом.
        let plain: String? = self.needText
        guard manualCount == nil, !custom, quantity > 1e-9 else { return plain }
        let need = ShoppingText.quantity(quantity) + " " + ShoppingText.unit(unit, after: quantity)
        if reserveIncluded == true {
            return plain == nil ? nil : String(format: ShoppingText.t("нужно %@, запас уже учтён"), need)
        }
        guard reserve > 1e-9, takesListReserve else { return plain }
        return String(format: ShoppingText.t("нужно %@ + запас %@ %%"), need, ShoppingText.number(reserve * 100, digits: 1))
    }

    /// Запрос для поиска в магазине: название без поверхности и хвостов, для мешков и банок — размер («Плиточный клей 25 кг»).
    /// Не длиннее 80 знаков, единицы не повторяются.
    var searchQuery: String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dash = base.range(of: " — ") { base = String(base[..<dash.lowerBound]) }
        if let bracket = base.range(of: " (") { base = String(base[..<bracket.lowerBound]) }
        var words = base.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if let package, ["кг", "л"].contains(package.unit) {
            let size = ShoppingText.number(package.size) + " " + package.unit
            let normalized = ShoppingClassifier.normalized(base)
            if !normalized.contains(ShoppingClassifier.normalized(size)) && !normalized.contains(ShoppingText.number(package.size) + package.unit) {
                words.append(contentsOf: size.split(separator: " ").map(String.init))
            }
        }
        var query = ""
        for word in words {
            let next = query.isEmpty ? word : query + " " + word
            if next.count > 80 { break }
            query = next
        }
        return query.isEmpty ? String(base.prefix(80)) : query
    }

    /// «за мешок», «за шт», «за м³» (на других языках — «/ bag»).
    var perUnitText: String {
        let word: String
        if let package { word = ShoppingText.isRussian ? package.kind.forms.accusative : package.kind.title }
        else if fixedPacks != nil { word = ShoppingText.isRussian ? "упаковку" : "упаковка" }
        else { word = unit }
        return ShoppingText.isRussian ? "за " + word : "/ " + ShoppingText.t(word)
    }

    /// План по позиции: цена × сколько покупать.
    func plannedTotal(reserve: Double = 0) -> Double? { plannedPrice.map { $0 * buyCount(reserve: reserve) } }

    /// Цена, по которой считаем покупку: факт, иначе план.
    var effectivePrice: Double? { actualPrice ?? plannedPrice }

    /// Потрачено: купленное × (факт, иначе план).
    var spent: Double { (effectivePrice ?? 0) * boughtCount }

    /// Сколько купленного уже записано в «Потрачено», в единицах покупки.
    private var countedRecorded: Double {
        if !recorded.isEmpty { return recorded.reduce(0) { $0 + $1.count } }
        guard spentRecorded > 0 else { return 0 }
        guard let price = effectivePrice, price > 0 else { return boughtCount }
        return spentRecorded / price
    }

    /// Куплено, но в «Потрачено» ещё нет, в единицах покупки.
    var unrecordedCount: Double { max(0, boughtCount - countedRecorded) }

    /// Ещё не записано в траты объекта.
    var unrecordedSpend: Double { (effectivePrice ?? 0) * unrecordedCount }

    private var lastPurchase: ShoppingRecorded? { recorded.last { $0.purchase != nil && $0.count > 1e-9 } }
    /// Последняя покупка, которой товар записан в «Потрачено»; nil — не записан, решили не записывать или записала прежняя версия.
    var purchaseID: UUID? { lastPurchase?.purchase }
    /// Сколько единиц в этой покупке.
    var recordedCount: Double? { lastPurchase?.count }

    /// Записи с суммой, вписанной прежней версией: её покупки номера не имеют.
    var allRecorded: [ShoppingRecorded] {
        guard recorded.isEmpty, spentRecorded > 0 else { return recorded }
        return [ShoppingRecorded(purchase: nil, count: countedRecorded, amount: spentRecorded, at: .distantPast)]
    }

    /// Всё купленное и ещё не записанное — записано покупкой `purchase` (nil — решили не записывать).
    fileprivate mutating func record(_ purchase: UUID?, at now: Date) {
        let count = unrecordedCount, amount = unrecordedSpend
        guard count > 1e-9 else { return }
        var list = allRecorded
        if let i = list.firstIndex(where: { $0.purchase == purchase }) {
            list[i] = ShoppingRecorded(purchase: purchase, count: list[i].count + count, amount: list[i].amount + amount, at: now)
        } else {
            list.append(ShoppingRecorded(purchase: purchase, count: count, amount: amount, at: now))
        }
        setRecorded(list)
    }

    mutating func setRecorded(_ list: [ShoppingRecorded]) {
        recorded = list
        spentRecorded = list.reduce(0) { $0 + $1.amount }
    }

    /// Сколько в одной единице покупки: 10 — в канистре на 10 л, 1 — у того, что берут без упаковки.
    private var packSize: Double {
        if let size = package?.size, size > 0 { return size }
        if let packs = fixedPacks, packs > 0, quantity > 0 { return quantity / Double(packs) }
        return 1
    }

    /// Сколько единиц покупки `own` в одной единице этой позиции: канистра на 10 л — это две по 5 л.
    func packs(of own: ShoppingItem) -> Double {
        if own.fixedPacks != nil, fixedPacks != nil { return 1 }
        return packSize / own.packSize
    }

    /// «Без объекта» переехало в объект, две одинаковые позиции стали одной: записанное в «Потрачено» — обеих, по номерам
    /// покупок (траты переезжают вместе со списком). Звать раньше, чем меняются купленное и цена: по ним считается записанное
    /// прежней версией.
    mutating func addRecorded(from other: ShoppingItem) {
        let ratio = other.packs(of: self)
        var list = allRecorded
        for part in other.allRecorded {
            let count = part.count * ratio
            if let i = list.firstIndex(where: { $0.purchase == part.purchase }) {
                let at = max(list[i].at, part.at)
                list[i] = ShoppingRecorded(purchase: part.purchase, count: list[i].count + count, amount: list[i].amount + part.amount, at: at)
            } else {
                list.append(ShoppingRecorded(purchase: part.purchase, count: count, amount: part.amount, at: part.at))
            }
        }
        setRecorded(list)
    }
}

// MARK: - Группы и итоги

enum ShoppingGrouping: String, CaseIterable, Identifiable, Sendable {
    case stage, section, shop, room
    var id: String { rawValue }
    /// «Этап» — только у пути ремонта; здесь — черновые, электрика, чистовые…
    var title: String {
        switch self {
        case .stage: return "По видам работ"
        case .section: return "По отделам"
        case .shop: return "По магазинам"
        case .room: return "По комнатам"
        }
    }
}

struct ShoppingGroup: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let items: [ShoppingItem]
    let bought: Int
    /// План группы (позиции с ценой).
    let planned: Double
}

struct ShoppingTotals: Equatable, Sendable {
    var items = 0
    var bought = 0
    var inCart = 0
    var needed = 0
    /// Позиции без цены (ещё не купленные).
    var unpriced = 0
    /// План: цена × сколько покупать, по позициям с ценой.
    var planned = 0.0
    /// Потрачено: купленное по факту (нет факта — по плану).
    var spent = 0.0
    /// В корзине на сумму.
    var cart = 0.0
    /// Осталось купить по плану.
    var remaining = 0.0
    /// Куплено, но ещё не записано в траты объекта.
    var unrecorded = 0.0
    /// Экономия против плана (минус — переплата) по купленному с обеими ценами.
    var savings = 0.0

    var progress: Double { items == 0 ? 0 : Double(bought) / Double(items) }
    var isEmpty: Bool { items == 0 }
}

/// Трата для бюджета объекта: статья, сумма и позиции.
struct ShoppingSpendLine: Identifiable, Equatable, Sendable {
    var id: String { title }
    var title: String
    var amount: Double
    var itemIDs: [UUID]
}

/// Что нашёл сканер.
enum ShoppingScanResult: Equatable, Sendable {
    /// Позиция списка: положили в корзину (или она уже куплена).
    case matched(UUID, alreadyBought: Bool)
    /// Её уже взял второй человек: второй раз не берём.
    case taken(UUID, by: String)
    /// Товар знаком по прошлым покупкам, но в этом списке его нет.
    case known(code: String, entry: ShoppingBarcodeMemory.Entry)
    /// Новый код — спросить, что это.
    case unknown(String)
}

// MARK: - Список

/// Какой копией файла был этот список, когда его открыли. В файл не пишется и в сравнение не входит.
struct ShoppingListOrigin: Equatable, Sendable {
    var id: UUID?
    static func == (a: ShoppingListOrigin, b: ShoppingListOrigin) -> Bool { true }
}

struct ShoppingList: Codable, Equatable, Sendable {
    /// Объект (id проекта) — список свой у каждого объекта.
    var projectKey: String
    var title: String
    var items: [ShoppingItem]
    /// Запас ко всем расчётным позициям, % (0 — запас уже в расчётах).
    var reservePercent: Double
    /// Источники в порядке добавления: ключ и подпись.
    var sources: [ShoppingImportSource]
    /// Когда напомнить купить.
    var reminder: Date?
    /// Скрытые подсказки «Часто забывают».
    var dismissedSuggestions: [String]
    var updatedAt: Date
    /// Заявки в магазины: кому и какие позиции (строка показывает «запрошено: Бауцентр, 7 дек»).
    var requests: [StoreRequest]
    /// Убранное человеком («убрать купленное», «удалить», «очистить»): источник и ключ позиции → сколько тогда было нужно.
    /// Расчёты объекта подтягиваются сами при каждом открытии и без этого возвращали бы убранное как «нужно».
    var dismissed: [String: Double] = [:]
    /// Убранное с этого списка: ключ позиции → когда. У соавтора она уйдёт тоже, если он не правил её позже.
    var removed: [String: Date] = [:]
    /// Когда меняли запас списка.
    var reserveAt: Date? = nil
    /// Откуда список: по этой метке хранилище накладывает правки экрана, открытого давно, на то, что добавили позже.
    var origin = ShoppingListOrigin()
    /// Цены по магазинам: найденные, вписанные и из чеков (ShopPrices.swift, «Сравнить магазины»).
    var shops = ShopPriceBook()

    init(projectKey: String, title: String, items: [ShoppingItem] = [], reservePercent: Double = 0, now: Date = Date()) {
        self.projectKey = projectKey
        self.title = title
        self.items = items
        self.reservePercent = reservePercent
        self.sources = []
        self.reminder = nil
        self.dismissedSuggestions = []
        self.updatedAt = now
        self.requests = []
        self.origin.id = UUID()
    }

    private enum CodingKeys: String, CodingKey {
        case projectKey, title, items, reservePercent, sources, reminder, dismissedSuggestions, updatedAt, requests, dismissed
        case removed, reserveAt, shops
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        projectKey = value(.projectKey, "")
        title = value(.title, "")
        // Одна испорченная позиция не обнуляет весь список.
        items = value(.items, [ShoppingTolerant<ShoppingItem>]()).compactMap(\.value)
        reservePercent = value(.reservePercent, 0.0)
        sources = value(.sources, [ShoppingImportSource]())
        reminder = (try? c.decodeIfPresent(Date.self, forKey: .reminder)) ?? nil
        dismissedSuggestions = value(.dismissedSuggestions, [String]())
        updatedAt = value(.updatedAt, Date())
        requests = value(.requests, [ShoppingTolerant<StoreRequest>]()).compactMap(\.value)
        dismissed = value(.dismissed, [String: Double]())
        removed = value(.removed, [String: Date]())
        reserveAt = (try? c.decodeIfPresent(Date.self, forKey: .reserveAt)) ?? nil
        shops = value(.shops, ShopPriceBook())
    }

    /// Копия объекта: у комнат новые номера — вклады идут под ними, иначе комнаты копии прибавились бы к старым.
    mutating func renameIDs(_ map: [String: String]) {
        func renamed(_ text: String) -> String { map.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) } }
        func renamedKeys(_ values: [String: Double]) -> [String: Double] { Dictionary(values.map { (renamed($0.key), $0.value) }, uniquingKeysWith: +) }
        for index in items.indices {
            items[index].key = renamed(items[index].key)
            items[index].contributions = renamedKeys(items[index].contributions)
        }
        sources = sources.map { ShoppingImportSource(key: renamed($0.key), title: $0.title) }
        dismissed = renamedKeys(dismissed)
        shops.renameItems(renamed)
        // Копия — свой объект: с правками оригинала её не сливают.
        removed = [:]
    }

    /// Комнаты больше нет — её материалы уходят; купленное и поправленное руками остаётся.
    @discardableResult
    mutating func dropMissingRooms(existing: Set<UUID>) -> Int {
        var removed = 0
        for source in sources {
            guard let id = Self.room(of: source.key), !existing.contains(id) else { continue }
            removed += merge([], from: source).removed
            sources.removeAll { $0.key == source.key }
        }
        return removed
    }

    /// Комната источника: «room-<номер>», плитка её стены «wall-<номер>-2», примерка на фото «tryon-<номер>»; nil — он не про комнату.
    static func room(of source: String) -> UUID? {
        guard let dash = source.firstIndex(of: "-"), ["room", "wall", "tryon"].contains(String(source[..<dash])) else { return nil }
        return UUID(uuidString: String(source[source.index(after: dash)...].prefix(36)))
    }

    private static func dismissKey(_ source: String, _ key: String) -> String { source + "|" + key }
    /// Запомнить, что позиции убрал человек.
    mutating func dismiss(_ removed: [ShoppingItem]) {
        for item in removed { for (source, quantity) in item.contributions { dismissed[Self.dismissKey(source, item.key)] = quantity } }
    }

    /// Запас долей: 5 % → 0,05.
    var reserve: Double { min(max(reservePercent, 0), 100) / 100 }

    var isEmpty: Bool { items.isEmpty }

    func item(_ id: UUID) -> ShoppingItem? { items.first { $0.id == id } }

    /// Откуда позиция: подписи источников по порядку добавления.
    func origins(of item: ShoppingItem) -> [String] {
        sources.filter { item.contributions[$0.key] != nil }.map(\.title)
    }

    // MARK: Слияние

    /// Добавить строки одного источника. Повторное добавление того же источника заменяет его прежний вклад
    /// (не задваивает); одинаковое из разных источников складывается в одну позицию, упаковки считаются по сумме.
    /// Что источник больше не даёт — убирается (если позицию ещё не покупали и не правили).
    /// `automatic` — список сам подтягивает расчёты объекта: убранное человеком не возвращается, пока не стало нужно больше.
    @discardableResult
    mutating func merge(_ lines: [ShoppingSourceLine], from source: ShoppingImportSource, automatic: Bool = false, now: Date = Date()) -> ShoppingMergeReport {
        var report = ShoppingMergeReport()
        // 1. Одинаковое внутри источника — вместе (клей для пола и для стен — одна строка).
        var order: [String] = []
        var bucket: [String: ShoppingSourceLine] = [:]
        for raw in lines {
            guard let line = ShoppingImport.cleaned(raw) else { continue }
            let key = ShoppingClassifier.matchKey(name: line.name, unit: line.unit, source: source.key)
            if var existing = bucket[key] {
                existing.quantity += line.quantity
                if line.reserveIncluded != true { existing.reserveIncluded = nil }
                if let a = existing.packs, let b = line.packs, existing.pack == line.pack { existing.packs = a + b }
                if existing.pack == nil { existing.pack = line.pack; existing.packs = line.packs }
                if existing.unitPrice == nil { existing.unitPrice = line.unitPrice }
                if existing.packPrice == nil { existing.packPrice = line.packPrice }
                if existing.norm == nil { existing.norm = line.norm }
                if existing.stageHint == nil { existing.stageHint = line.stageHint }
                bucket[key] = existing
            } else {
                bucket[key] = line
                order.append(key)
            }
        }
        // 2. Вклады источника, которых больше нет.
        for index in items.indices.reversed() where items[index].contributions[source.key] != nil && bucket[items[index].key] == nil {
            items[index].contributions[source.key] = nil
            items[index].recalculate()
            let untouched = items[index].status == .needed && items[index].boughtCount <= 1e-9 && items[index].manualCount == nil
                && items[index].barcodes.isEmpty && items[index].actualPrice == nil
            if items[index].contributions.isEmpty && !items[index].custom && untouched {
                items.remove(at: index)
                report.removed += 1
            } else {
                report.updated += 1
            }
        }
        // 3. Новое и изменившееся.
        for key in order {
            guard let line = bucket[key] else { continue }
            if let index = items.firstIndex(where: { $0.key == key }) {
                var item = items[index]
                let before = item.contributions[source.key]
                let typed: Double? = item.custom && item.manualCount == nil ? item.quantity : nil
                item.contributions[source.key] = line.quantity
                if item.custom {
                    // Своя позиция совпала с расчётом: дальше её ведёт расчёт, введённое остаётся «вручную».
                    item.custom = false
                    item.manualCount = item.manualCount ?? item.quantity
                }
                item.recalculate()
                if item.package == nil && item.fixedPacks == nil {
                    if let parsed = ShoppingPackage.parse(line.pack), parsed.unit == item.unit { item.package = parsed }
                    else { item.package = ShoppingPackage.infer(name: item.name, unit: item.unit, quantity: item.quantity) }
                }
                // Вписали «50 кг», а покупают мешками по 25 кг — это 2 мешка, а не 50.
                if let typed, let size = item.package?.size, size > 0 { item.manualCount = max(1, (typed / size - 1e-6).rounded(.up)) }
                if item.plannedPrice == nil || item.plannedPrice == line.guidePrice.map({ $0 * (item.package?.size ?? 1) }) {
                    item.plannedPrice = ShoppingItem.price(of: line, package: item.package) ?? item.plannedPrice
                }
                if item.norm == nil { item.norm = line.norm }
                // Запас учтён в источнике: позиция одного источника берёт его отметку; у сложенной из разных — только
                // если запас учтён везде (иначе общий запас списка прибавляется ко всей позиции).
                if item.contributions.keys.allSatisfy({ $0 == source.key }) { item.reserveIncluded = line.reserveIncluded }
                else if line.reserveIncluded != true { item.reserveIncluded = nil }
                // Купили раньше, а теперь нужно больше — снова «нужно»: строка покажет «докупить».
                if item.status == .bought && item.buyCount(reserve: reserve) > item.boughtCount + 1e-9 { item.status = .needed }
                if before == nil || abs((before ?? 0) - line.quantity) > 1e-9 { report.updated += 1 }
                items[index] = item
            } else {
                if automatic, let known = dismissed[Self.dismissKey(source.key, key)], line.quantity <= known + 1e-6 { continue }
                dismissed[Self.dismissKey(source.key, key)] = nil
                var item = ShoppingItem(line: line, key: key, source: source, now: now)
                // Добавил человек, а не список сам: у соавтора эта позиция могла быть убрана — возвращается.
                if !automatic { item.needAt = now }
                items.append(item)
                report.added += 1
            }
        }
        if let index = sources.firstIndex(where: { $0.key == source.key }) { sources[index].title = source.title } else { sources.append(source) }
        sources.removeAll { s in !items.contains { $0.contributions[s.key] != nil } && s.key != source.key }
        updatedAt = now
        return report
    }

    // MARK: Правка

    /// Своя позиция (вручную или со сканера). Такая уже есть — прибавляем к ней (купленную — снова «нужно»).
    @discardableResult
    mutating func addCustom(name: String, unit: String = "шт", count: Double = 1, price: Double? = nil, stage: ShoppingStage? = nil,
                            barcode: String? = nil, now: Date = Date()) -> UUID? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, count.isFinite, count > 0 else { return nil }
        let u = ShoppingUnits.normalize(unit.isEmpty ? "шт" : unit)
        let key = ShoppingClassifier.matchKey(name: clean, unit: u, source: nil)
        if let index = items.firstIndex(where: { $0.key == key || ($0.memoryKey == key && !ShoppingClassifier.isDesignSpecific(clean)) }) {
            var item = items[index]
            if item.custom && item.manualCount == nil {
                item.quantity += count
            } else {
                // Количество — в расчётных единицах (50 кг), а покупают упаковками (2 мешка по 25 кг).
                let units = item.package.map { $0.size > 0 ? max(1, (count / $0.size - 1e-6).rounded(.up)) : count } ?? count
                item.manualCount = item.buyCount(reserve: reserve) + units
            }
            if item.status == .bought { item.status = .needed }
            if item.plannedPrice == nil, let price, price > 0 { item.plannedPrice = price }
            if let barcode, !item.barcodes.contains(barcode) { item.barcodes.append(barcode) }
            items[index] = item
            updatedAt = now
            return item.id
        }
        let item = ShoppingItem(key: key, name: clean, unit: u, quantity: count,
                                package: nil, stage: stage ?? ShoppingClassifier.stage(for: clean, unit: u),
                                section: ShoppingClassifier.section(for: clean), plannedPrice: (price ?? 0) > 0 ? price : nil,
                                barcodes: barcode.map { [$0] } ?? [], custom: true, addedAt: now)
        items.append(item)
        updatedAt = now
        return item.id
    }

    /// Заменить позицию правленой копией.
    mutating func update(_ item: ShoppingItem, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        updatedAt = now
    }

    /// Сохранить карточку товара: `was` — каким он был, когда её открыли. Пока человек вписывал цену, соавтор мог отметить
    /// «куплено» или записать покупку — меняется только то, что поправили в карточке.
    mutating func update(_ item: ShoppingItem, was: ShoppingItem, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            // Соавтор успел убрать товар, а его правят — значит, нужен.
            items.append(item)
            updatedAt = now
            return
        }
        items[index] = items[index].edited(item, was: was)
        updatedAt = now
    }

    mutating func remove(_ id: UUID, now: Date = Date()) {
        dismiss(items.filter { $0.id == id })
        items.removeAll { $0.id == id }
        sources.removeAll { s in !items.contains { $0.contributions[s.key] != nil } }
        updatedAt = now
    }

    /// Вернуть удалённую позицию на прежнее место вместе с её источниками («Отменить» после удаления).
    mutating func restore(_ item: ShoppingItem, at index: Int, sources removed: [ShoppingImportSource], now: Date = Date()) {
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.insert(item, at: min(max(0, index), items.count))
        for source in item.contributions.keys { dismissed[Self.dismissKey(source, item.key)] = nil }
        for source in removed where !sources.contains(where: { $0.key == source.key }) { sources.append(source) }
        updatedAt = now
    }

    /// Убрать купленное из списка (траты, записанные в бюджет, остаются в бюджете).
    mutating func removeBought(now: Date = Date()) {
        dismiss(items.filter { $0.status == .bought })
        items.removeAll { $0.status == .bought }
        sources.removeAll { s in !items.contains { $0.contributions[s.key] != nil } }
        updatedAt = now
    }

    /// «Очистить список»: само убранное не вернётся, запас остаётся.
    mutating func clear(now: Date = Date()) {
        dismiss(items)
        items = []
        sources = []
        requests = []
        dismissedSuggestions = []
        reminder = nil
        updatedAt = now
    }

    /// Статус: «куплено» — запоминаем, сколько купили; вернуть купленное — «не покупали».
    mutating func setStatus(_ status: ShoppingStatus, of id: UUID, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[index]
        switch status {
        case .bought:
            item.boughtCount = item.buyCount(reserve: reserve)
            item.boughtAt = now
        case .needed, .inCart:
            if item.status == .bought {
                item.boughtCount = 0
                item.boughtAt = nil
                item.leftover = nil
            }
        }
        item.status = status
        item.takenBy = status == .needed || ShoppingBuyer.name.isEmpty ? nil : ShoppingBuyer.name
        items[index] = item
        updatedAt = now
    }

    /// Нажатие на кружок: куплено ↔ нужно.
    mutating func toggleBought(_ id: UUID, now: Date = Date()) {
        guard let item = item(id) else { return }
        setStatus(item.status == .bought ? .needed : .bought, of: id, now: now)
    }

    /// В корзину ↔ обратно в «нужно».
    mutating func toggleCart(_ id: UUID, now: Date = Date()) {
        guard let item = item(id), item.status != .bought else { return }
        setStatus(item.status == .inCart ? .needed : .inCart, of: id, now: now)
    }

    /// Корзина того, кто платит с этого iPhone: что взял второй, он оплатит сам.
    var myCart: [ShoppingItem] { items.filter { $0.status == .inCart && ($0.takenBy ?? ShoppingBuyer.name) == ShoppingBuyer.name } }
    /// Сколько выйдет на кассе.
    var myCartSum: Double { myCart.reduce(0) { $0 + ($1.effectivePrice ?? 0) * $1.remainingCount(reserve: reserve) } }

    /// «Оплатил»: всё из своей корзины — куплено. Возвращает купленные позиции.
    @discardableResult
    mutating func checkoutCart(now: Date = Date()) -> [UUID] {
        let ids = myCart.map(\.id)
        for id in ids { setStatus(.bought, of: id, now: now) }
        return ids
    }

    // MARK: Итоги

    func totals() -> ShoppingTotals {
        var t = ShoppingTotals()
        let r = reserve
        for item in items {
            t.items += 1
            switch item.status {
            case .bought: t.bought += 1
            case .inCart: t.inCart += 1
            case .needed: t.needed += 1
            }
            if let planned = item.plannedTotal(reserve: r) { t.planned += planned }
            t.spent += item.spent
            t.unrecorded += item.unrecordedSpend
            let rest = item.remainingCount(reserve: r)
            if item.status == .inCart { t.cart += (item.effectivePrice ?? 0) * rest }
            if item.status != .bought {
                t.remaining += (item.plannedPrice ?? 0) * rest
                if item.effectivePrice == nil { t.unpriced += 1 }
            }
            if item.status == .bought, let planned = item.plannedPrice, let actual = item.actualPrice {
                t.savings += (planned - actual) * item.boughtCount
            }
        }
        return t
    }

    /// Группы по этапам или отделам (порядок — как в перечислении), внутри: в корзине, нужно, куплено.
    func groups(by grouping: ShoppingGrouping, stage filter: ShoppingStage? = nil, hideBought: Bool = false) -> [ShoppingGroup] {
        let r = reserve
        let rank: [ShoppingStatus: Int] = [.inCart: 0, .needed: 1, .bought: 2]
        var visible = items.filter { (filter == nil || $0.stage == filter) && (!hideBought || $0.status != .bought) }
        // Устойчивая сортировка: порядок источника внутри статуса сохраняется.
        visible = visible.enumerated().sorted { a, b in
            let ra = rank[a.element.status] ?? 1, rb = rank[b.element.status] ?? 1
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
        func group(_ id: String, _ title: String, _ symbol: String, _ list: [ShoppingItem]) -> ShoppingGroup {
            ShoppingGroup(id: id, title: title, symbol: symbol, items: list, bought: list.filter { $0.status == .bought }.count,
                          planned: list.compactMap { $0.plannedTotal(reserve: r) }.reduce(0, +))
        }
        switch grouping {
        case .stage:
            return ShoppingStage.allCases.compactMap { stage in
                let list = visible.filter { $0.stage == stage }
                return list.isEmpty ? nil : group(stage.rawValue, stage.title, stage.symbol, list)
            }
        case .section:
            return ShoppingStoreSection.allCases.compactMap { section in
                let list = visible.filter { $0.section == section }
                return list.isEmpty ? nil : group(section.rawValue, section.title, section.symbol, list)
            }
        case .shop:
            return named(visible, rest: "Магазин не выбран", symbol: "bag") { $0.storeName.map { [$0] } ?? [] }.map { group($0, $1, $2, $3) }
        case .room:
            // Нужен в двух комнатах — отдельной группой: делить упаковку между ними нельзя.
            return named(visible, rest: "Без комнаты", symbol: "square.split.bottomrightquarter") { origins(of: $0) }.map { group($0, $1, $2, $3) }
        }
    }

    /// Группы по названию: у кого больше сумма, та выше; без названия — последней.
    private func named(_ visible: [ShoppingItem], rest: String, symbol: String, _ names: (ShoppingItem) -> [String]) -> [(String, String, String, [ShoppingItem])] {
        var order: [String] = [], lists: [String: [ShoppingItem]] = [:]
        for item in visible {
            let own = names(item).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let title = own.count > 2 ? "На несколько комнат" : own.joined(separator: ", ")
            if lists[title] == nil { order.append(title) }
            lists[title, default: []].append(item)
        }
        func sum(_ title: String) -> Double { (lists[title] ?? []).compactMap { $0.plannedTotal(reserve: reserve) }.reduce(0, +) }
        let sorted = order.enumerated().filter { !$0.element.isEmpty }.sorted { a, b in
            let one = sum(a.element), two = sum(b.element)
            return one == two ? a.offset < b.offset : one > two
        }.map(\.element)
        return (sorted + (lists[""] == nil ? [] : [""])).map { title in
            (title.isEmpty ? "rest" : "name-" + title, title.isEmpty ? rest : title, symbol, lists[title] ?? [])
        }
    }

    /// В каком порядке покупают по ходу ремонта: черновое, сети, потом чистовое.
    private static let workOrder: [ShoppingStage] = [.rough, .electrical, .plumbing, .finish, .tools]

    /// Этап, который закупают сейчас, — первый по ходу ремонта, где ещё есть что купить.
    var currentStage: ShoppingStage? {
        Self.workOrder.first { stage in items.contains { $0.stage == stage && $0.status == .needed } }
    }

    /// Список по очереди — так он открывается: «В корзине», «Сейчас» (`currentStage`), «Позже», «Куплено». Пустых групп нет.
    /// `stage` — только этот вид работ, `hideBought` — без «Куплено».
    /// `week` — когда по графику начинаются работы: знаем — «На этой неделе» вместо «Сейчас» (ShoppingWeek).
    func queue(stage: ShoppingStage? = nil, hideBought: Bool = false, week: ShoppingWeek? = nil) -> [ShoppingGroup] {
        let r = reserve
        let visible = stage == nil ? items : items.filter { $0.stage == stage }
        let needed = visible.filter { $0.status == .needed }
        // Выбрали один вид работ — делить его на «сейчас» и «позже» незачем.
        let soon = stage.map { Set([$0]) } ?? nowStages(week)
        let first = stage ?? Self.workOrder.first(where: soon.contains)
        let later = laterOrder(week).flatMap { part in needed.filter { $0.stage == part && !soon.contains(part) } }
        let parts: [(String, String, String, [ShoppingItem])] = [
            ("cart", "В корзине", "cart.fill", visible.filter { $0.status == .inCart }),
            ("now", stage != nil ? "Нужно" : isThisWeek(week) ? "На этой неделе" : "Сейчас", first?.symbol ?? "bag", needed.filter { soon.contains($0.stage) }),
            ("later", "Позже", "calendar", later),
            ("bought", "Куплено", "checkmark.circle", hideBought ? [] : visible.filter(\.isBought))
        ]
        return parts.compactMap { id, title, symbol, list in
            guard !list.isEmpty else { return nil }
            return ShoppingGroup(id: id, title: title, symbol: symbol, items: list, bought: id == "bought" ? list.count : 0,
                                 planned: list.compactMap { $0.plannedTotal(reserve: r) }.reduce(0, +))
        }
    }

    /// Что покупают сейчас: работы, которые идут или начнутся за неделю; графика нет или до работ далеко — первый по ходу
    /// ремонта вид работ, где ещё есть что купить. Инструмент и расходники нужны вместе с первой же работой по графику.
    func nowStages(_ week: ShoppingWeek?) -> Set<ShoppingStage> {
        let open = Set(items.filter { $0.status == .needed }.map(\.stage))
        var soon = open.filter { week?.isSoon($0) == true }
        if !soon.isEmpty { return open.contains(.tools) ? soon.union([.tools]) : soon }
        if let next = week?.next(open) { soon = [next] } else if let now = currentStage { soon = [now] }
        return soon
    }

    /// «На этой неделе» пишем, только когда это сказал график.
    func isThisWeek(_ week: ShoppingWeek?) -> Bool { items.contains { $0.status == .needed && week?.isSoon($0.stage) == true } }

    /// К какому дню понадобится следующее из «Позже»; nil — графика нет.
    func laterDate(_ week: ShoppingWeek?) -> Date? {
        let soon = nowStages(week), rest = items.filter { $0.status == .needed && !soon.contains($0.stage) }
        return rest.compactMap { week?.starts[$0.stage] }.min()
    }

    private func laterOrder(_ week: ShoppingWeek?) -> [ShoppingStage] {
        guard let starts = week?.starts, !starts.isEmpty else { return Self.workOrder }
        return Self.workOrder.enumerated().sorted { a, b in
            let x = starts[a.element] ?? .distantFuture, y = starts[b.element] ?? .distantFuture
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    /// Сколько позиций на каждом этапе (для чипов).
    func count(stage: ShoppingStage) -> Int { items.filter { $0.stage == stage }.count }

    // MARK: Траты

    /// Купленное, ещё не записанное в траты, — по статьям бюджета.
    func unrecordedSpend() -> [ShoppingSpendLine] {
        var lines: [ShoppingSpendLine] = []
        for item in items where item.unrecordedSpend > 0.5 {
            let title = item.budgetTitle
            if let index = lines.firstIndex(where: { $0.title == title }) {
                lines[index].amount += item.unrecordedSpend
                lines[index].itemIDs.append(item.id)
            } else {
                lines.append(ShoppingSpendLine(title: title, amount: item.unrecordedSpend, itemIDs: [item.id]))
            }
        }
        return lines
    }

    /// Траты записаны в бюджет (или их решили не записывать): больше не предлагаем. `purchase` — номер покупки в
    /// «Потрачено»; nil — не записывали.
    mutating func markSpendRecorded(_ ids: [UUID], purchase: UUID? = nil, now: Date = Date()) {
        for index in items.indices where ids.contains(items[index].id) { items[index].record(purchase, at: now) }
        updatedAt = now
    }

    /// Поправка к записанной покупке: у какой, за какой товар и на сколько изменить сумму.
    struct Correction: Equatable {
        var purchase: UUID
        var name: String
        var stage: ShoppingStage
        var delta: Double
    }

    /// Цену поправили после записи: на сколько разошлось с каждой покупкой. Цену стёрли — «неизвестно», а не «бесплатно».
    func priceDrift() -> [Correction] {
        items.flatMap { item -> [Correction] in
            guard let price = item.effectivePrice else { return [] }
            return item.recorded.compactMap { part in
                guard let purchase = part.purchase, part.count > 1e-9, abs(price * part.count - part.amount) >= 0.5 else { return nil }
                return Correction(purchase: purchase, name: item.name, stage: item.stage, delta: price * part.count - part.amount)
            }
        }
    }

    /// Разница учтена (или покупка записана по чеку, и менять нечего).
    mutating func settlePrices(now: Date = Date()) {
        for index in items.indices where !items[index].recorded.isEmpty {
            guard let price = items[index].effectivePrice else { continue }
            items[index].setRecorded(items[index].recorded.map { part in
                guard part.purchase != nil, part.count > 1e-9, abs(price * part.count - part.amount) >= 0.5 else { return part }
                return ShoppingRecorded(purchase: part.purchase, count: part.count, amount: price * part.count, at: now)
            })
        }
    }

    /// «Отменить» после записи: у этих товаров — прежние записи (`bought` — и прежняя отметка «куплено»). Записи, сделанной
    /// отменённым действием, больше нет и у соавтора.
    mutating func restoreMarks(_ ids: [UUID], from old: ShoppingList, bought: Bool = false, now: Date = Date()) {
        for index in items.indices where ids.contains(items[index].id) {
            guard let was = old.item(items[index].id) else { continue }
            let current = items[index].allRecorded, before = was.allRecorded
            items[index].setRecorded(before.map { part in
                current.contains(part) ? part : ShoppingRecorded(purchase: part.purchase, count: part.count, amount: part.amount, at: now)
            } + current.filter { part in !before.contains { $0.purchase == part.purchase } }.map {
                ShoppingRecorded(purchase: $0.purchase, count: 0, amount: 0, at: now)
            })
            if bought {
                items[index].status = was.status
                items[index].boughtCount = was.boughtCount
                items[index].boughtAt = was.boughtAt
                items[index].actualPrice = was.actualPrice
                items[index].takenBy = was.takenBy
                items[index].leftover = was.leftover
            }
        }
        updatedAt = now
    }

    /// «Не куплено» у товара, который уже в «Потрачено»: что вычесть и из каких покупок. Товар снова не записан; что решили не
    /// записывать или записала прежняя версия — так и остаётся.
    mutating func unrecord(_ id: UUID, now: Date = Date()) -> [Correction] {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return [] }
        let item = items[index], gone = item.recorded.filter { $0.purchase != nil && $0.count > 1e-9 }
        guard !gone.isEmpty else { return [] }
        items[index].setRecorded(item.recorded.map { gone.contains($0) ? ShoppingRecorded(purchase: $0.purchase, count: 0, amount: 0, at: now) : $0 })
        updatedAt = now
        return gone.compactMap { part in
            part.purchase.flatMap { part.amount >= 0.5 ? Correction(purchase: $0, name: item.name, stage: item.stage, delta: -part.amount) : nil }
        }
    }

    /// Покупки удалили из «Потрачено»: товары, записанные ими, снова не записаны. Возвращает эти товары.
    mutating func unrecord(purchases gone: Set<UUID>, now: Date = Date()) -> [UUID] {
        func isGone(_ part: ShoppingRecorded) -> Bool { part.count > 1e-9 && part.purchase.map(gone.contains) == true }
        let touched = items.indices.filter { items[$0].recorded.contains(where: isGone) }
        for index in touched {
            items[index].setRecorded(items[index].recorded.map { isGone($0) ? ShoppingRecorded(purchase: $0.purchase, count: 0, amount: 0, at: now) : $0 })
        }
        if !touched.isEmpty { updatedAt = now }
        return touched.map { items[$0].id }
    }

    /// Какие строки чека (`names`) есть в списке: среди каких позиций искать, говорит `wanted`, обычно — что ещё не куплено. На чеке
    /// слова режут и печатают товар первым («КЛЕЙ ПЛИТ. 25КГ»): сравниваем начала слов, а первое слово чека обязано быть в
    /// названии — иначе клей для плитки отметил бы плитку. Похожих в списке несколько — не угадываем.
    func matches(_ names: [String], among wanted: (ShoppingItem) -> Bool = { !$0.isBought }) -> [(name: Int, id: UUID)] {
        // Короткими шагами: одну длинную цепочку компилятор на Mac разбирает по нескольку секунд.
        let small: Set<String> = ["для", "под", "при", "или"]
        func stems(_ text: String) -> [String] {
            let words: [Substring] = ShoppingClassifier.normalized(text).split { !$0.isLetter && !$0.isNumber }
            let named = words.filter { word in
                guard word.count >= 3, !small.contains(String(word)) else { return false }
                return word.contains { $0.isLetter }
            }
            return named.map { String($0.prefix(4)) }
        }
        let known: [(id: UUID, stems: Set<String>)] = items.filter(wanted).map { ($0.id, Set(stems($0.name))) }
        let open = known.filter { !$0.stems.isEmpty }
        return names.enumerated().compactMap { index, name in
            let words = stems(name)
            guard let first = words.first else { return nil }
            let found = open.compactMap { item -> (id: UUID, count: Int, share: Double)? in
                let count = item.stems.intersection(words).count, share = Double(count) / Double(item.stems.count)
                return item.stems.contains(first) && share >= 0.6 ? (item.id, count, share) : nil
            }.sorted { ($0.count, $0.share) > ($1.count, $1.share) }
            guard let best = found.first, found.count == 1 || (found[1].count, found[1].share) < (best.count, best.share) else { return nil }
            return (index, best.id)
        }
    }

    // MARK: Штрихкоды

    /// Код со сканера: позиция с этим кодом или с товаром из памяти — в корзину; знакомый товар не из списка
    /// или новый код — вернуть, чтобы спросить. Пустой код — nil.
    mutating func applyScan(_ raw: String, memory: ShoppingBarcodeMemory, now: Date = Date()) -> ShoppingScanResult? {
        guard let code = ShoppingBarcode.normalize(raw) else { return nil }
        var index = items.firstIndex { $0.barcodes.contains(code) }
        let entry = memory.entry(for: code)
        if index == nil, let entry {
            // Сначала то, что ещё не куплено.
            index = items.firstIndex { $0.memoryKey == entry.key && $0.status != .bought } ?? items.firstIndex { $0.memoryKey == entry.key }
            if let found = index, !items[found].barcodes.contains(code) { items[found].barcodes.append(code) }
        }
        guard let found = index else {
            if let entry { return .known(code: code, entry: entry) }
            return .unknown(code)
        }
        if items[found].status == .bought { return .matched(items[found].id, alreadyBought: true) }
        if let who = takenByOther(items[found]) { return .taken(items[found].id, by: who) }
        if items[found].plannedPrice == nil, let price = entry?.lastPrice { items[found].plannedPrice = price }
        setStatus(.inCart, of: items[found].id, now: now)
        return .matched(items[found].id, alreadyBought: false)
    }

    /// Кто второй положил это в свою корзину; nil — никто или сам хозяин iPhone.
    func takenByOther(_ item: ShoppingItem) -> String? {
        guard item.status == .inCart, let who = item.takenBy, !who.isEmpty, who != ShoppingBuyer.name else { return nil }
        return who
    }

    /// Привязать новый код к позиции и запомнить товар: следующий скан отметит его сам.
    mutating func link(code raw: String, to id: UUID, memory: inout ShoppingBarcodeMemory, now: Date = Date()) {
        guard let code = ShoppingBarcode.normalize(raw), let index = items.firstIndex(where: { $0.id == id }) else { return }
        if !items[index].barcodes.contains(code) { items[index].barcodes.append(code) }
        memory.remember(code, item: items[index], now: now)
        if items[index].status == .needed { setStatus(.inCart, of: id, now: now) }
        updatedAt = now
    }

    /// Знакомый товар, которого нет в списке, — в корзину своей позицией (с прошлой ценой как плановой).
    @discardableResult
    mutating func addKnown(_ entry: ShoppingBarcodeMemory.Entry, code: String, now: Date = Date()) -> UUID? {
        guard let id = addCustom(name: entry.name, unit: entry.unit, count: 1, price: entry.lastPrice, barcode: code, now: now) else { return nil }
        setStatus(.inCart, of: id, now: now)
        return id
    }

    // MARK: Тексты

    /// «Отправить»: список по этапам или отделам с отметками ✓ куплено, ▣ в корзине, ☐ нужно.
    func shareText(grouping: ShoppingGrouping = .stage, footer: String = "") -> String {
        let t = totals()
        var out: [String] = []
        let head = ShoppingText.t("Закупка")
        out.append((title.isEmpty ? head : head + " · " + title).uppercased())
        var summary = [String(format: ShoppingText.t("Куплено %lld из %lld"), t.bought, t.items)]
        if t.planned > 0 { summary.append(ShoppingText.t("план") + " " + ShoppingText.money(t.planned)) }
        if t.spent > 0 { summary.append(ShoppingText.t("потрачено") + " " + ShoppingText.money(t.spent)) }
        out.append(summary.joined(separator: " · "))
        if reservePercent > 0 { out.append(ShoppingText.t("Запас") + " +" + ShoppingText.number(reservePercent, digits: 0) + " %") }
        for group in groups(by: grouping) {
            out.append("")
            out.append(ShoppingText.t(group.title).uppercased())
            for item in group.items {
                let mark = item.status == .bought ? "✓" : (item.status == .inCart ? "▣" : "☐")
                var line = "\(mark) \(ShoppingText.t(item.name)) — \(item.buyText(reserve: reserve))"
                if let rest = item.topUpCount(reserve: reserve) { line += " (" + ShoppingText.t("докупить") + " " + item.countText(rest) + ")" }
                let price = item.status == .bought ? (item.spent > 0 ? item.spent : nil) : item.plannedTotal(reserve: reserve)
                if let price, price > 0 { line += " · " + ShoppingText.money(price) }
                if !item.note.isEmpty { line += " — " + item.note }
                out.append(line)
            }
        }
        if !footer.isEmpty { out += ["", footer] }
        return out.joined(separator: "\n")
    }

    /// Заголовок напоминания.
    var reminderTitle: String { ShoppingText.t("Пора за покупками") }

    /// Текст напоминания: что купить, по порядку этапов, не больше `limit` позиций и «и ещё N».
    func reminderBody(limit: Int = 3) -> String {
        let order = ShoppingStage.allCases
        let open = items.filter { $0.status != .bought }.enumerated().sorted { a, b in
            let sa = order.firstIndex(of: a.element.stage) ?? 0, sb = order.firstIndex(of: b.element.stage) ?? 0
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map(\.element)
        guard !open.isEmpty else { return ShoppingText.t("Всё куплено") }
        let shown = open.prefix(max(1, limit)).map { item -> String in
            let rest = item.remainingCount(reserve: reserve)
            return ShoppingText.t(item.name) + " (" + item.countText(rest > 0 ? rest : item.buyCount(reserve: reserve)) + ")"
        }
        var text = shown.joined(separator: ", ")
        if open.count > shown.count { text += " " + String(format: ShoppingText.t("и ещё %lld"), open.count - shown.count) }
        return text
    }
}

/// Элемент массива, который не ломает чтение всего массива, если сам испорчен.
struct ShoppingTolerant<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

// MARK: - Подсказки «Часто забывают»

enum ShoppingSuggestions {
    struct Suggestion: Identifiable, Equatable, Sendable {
        var id: String { name }
        let name: String
        let unit: String
        let count: Double
        /// Зачем: «Для покраски».
        let reason: String
    }

    private struct Rule {
        let triggers: [String]
        let present: [String]
        let suggestion: Suggestion
    }

    private static let rules: [Rule] = [
        Rule(triggers: ["краск", "эмал"], present: ["валик"],
             suggestion: Suggestion(name: "Валик и кювета", unit: "набор", count: 1, reason: "Для покраски")),
        Rule(triggers: ["краск", "шпакл"], present: ["скотч"],
             suggestion: Suggestion(name: "Малярный скотч", unit: "шт", count: 2, reason: "Для покраски")),
        Rule(triggers: ["краск", "шпакл", "штукатур"], present: ["укрывн", "пленк"],
             suggestion: Suggestion(name: "Укрывная плёнка", unit: "шт", count: 2, reason: "Защитить пол и окна")),
        Rule(triggers: ["плитк", "керамогранит"], present: ["губк"],
             suggestion: Suggestion(name: "Губка и резиновый шпатель для затирки", unit: "набор", count: 1, reason: "Для плитки")),
        Rule(triggers: ["плитк", "керамогранит"], present: ["крестик", "=свп", "клипс", "клинь"],
             suggestion: Suggestion(name: "Крестики для швов", unit: "уп", count: 1, reason: "Для плитки")),
        Rule(triggers: ["штукатур"], present: ["=правило"],
             suggestion: Suggestion(name: "Правило 2 м", unit: "шт", count: 1, reason: "Для штукатурки")),
        Rule(triggers: ["шпакл", "штукатур"], present: ["шпател"],
             suggestion: Suggestion(name: "Шпатели 10 и 35 см", unit: "набор", count: 1, reason: "Для шпаклёвки")),
        Rule(triggers: ["ламинат"], present: ["клинь"],
             suggestion: Suggestion(name: "Клинья для ламината", unit: "набор", count: 1, reason: "Для ламината")),
        Rule(triggers: ["кабел", "провод"], present: ["клемм", "=wago"],
             suggestion: Suggestion(name: "Клеммы Wago", unit: "уп", count: 1, reason: "Для электрики")),
        Rule(triggers: ["клей", "клея", "смес", "штукатур", "шпакл", "пескобетон", "=цпс", "наливн", "затирк"], present: ["миксер"],
             suggestion: Suggestion(name: "Миксер‑насадка для дрели", unit: "шт", count: 1, reason: "Размешать смеси")),
        Rule(triggers: [], present: ["мусор"],
             suggestion: Suggestion(name: "Мешки для строительного мусора", unit: "уп", count: 1, reason: "Уборка")),
        Rule(triggers: [], present: ["перчат"],
             suggestion: Suggestion(name: "Перчатки рабочие", unit: "пара", count: 3, reason: "Защита рук"))
    ]

    /// Что обычно забывают к этому списку: по материалам в нём, без того, что уже есть или скрыто.
    static func forgotten(in list: ShoppingList, limit: Int = 4) -> [Suggestion] {
        guard !list.items.isEmpty else { return [] }
        let names = list.items.map(\.name)
        func any(_ keys: [String]) -> Bool { names.contains { ShoppingClassifier.matches($0, keys) } }
        var out: [Suggestion] = []
        for rule in rules where out.count < limit {
            guard rule.triggers.isEmpty || any(rule.triggers) else { continue }
            guard !any(rule.present), !list.dismissedSuggestions.contains(rule.suggestion.name) else { continue }
            out.append(rule.suggestion)
        }
        return out
    }
}

// MARK: - Штрихкоды

enum ShoppingBarcode {
    /// Код из сканера: без пробелов и служебных префиксов; GS1 DataMatrix «Честного знака» (01 + GTIN‑14) и UPC‑A →
    /// EAN‑13, чтобы один товар совпадал, какой бы код на упаковке ни отсканировали. Пустое — nil.
    static func normalize(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Идентификатор символики («]d2», «]C1», «]Q3») и FNC1/GS в начале.
        if text.hasPrefix("]"), text.count > 3 { text = String(text.dropFirst(3)) }
        while let first = text.unicodeScalars.first, first.value == 0x1D || first.value == 0xE8 { text = String(text.unicodeScalars.dropFirst()) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Человекочитаемый GS1: «(01)04601234567893(21)…».
        if text.hasPrefix("(01)") { text = "01" + text.dropFirst(4).filter { $0 != "(" && $0 != ")" } }
        // GS1: «01» + 14 цифр GTIN (+ серийный номер «21…» и прочее) — берём сам товар.
        if text.hasPrefix("01"), text.count >= 16 {
            let gtin = String(text.dropFirst(2).prefix(14))
            if gtin.allSatisfy(\.isASCIIDigit), isValidGTIN(gtin) { return gtin.hasPrefix("0") ? String(gtin.dropFirst()) : gtin }
        }
        if text.allSatisfy(\.isASCIIDigit) {
            if text.count == 12 { return "0" + text }                                   // UPC‑A → EAN‑13
            if text.count == 14, text.hasPrefix("0") { return String(text.dropFirst()) } // GTIN‑14 → EAN‑13
            return text
        }
        return String(text.prefix(200))
    }

    /// Контрольная цифра EAN‑8, UPC‑A, EAN‑13, GTIN‑14.
    static func isValidGTIN(_ code: String) -> Bool {
        guard [8, 12, 13, 14].contains(code.count), code.allSatisfy(\.isASCIIDigit) else { return false }
        let digits = code.compactMap(\.wholeNumberValue)
        guard let check = digits.last else { return false }
        var sum = 0
        for (index, digit) in digits.dropLast().reversed().enumerated() { sum += digit * (index % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }

    /// Подпись вида кода: «EAN‑13», «EAN‑8», «GTIN‑14» или «Код».
    static func kind(_ code: String) -> String {
        guard isValidGTIN(code) else { return "Код" }
        switch code.count {
        case 8: return "EAN‑8"
        case 12: return "UPC‑A"
        case 13: return "EAN‑13"
        default: return "GTIN‑14"
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}

/// Память штрихкодов (на все объекты): код → товар. Однажды привязанный код в следующий раз отмечается сам.
struct ShoppingBarcodeMemory: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// `ShoppingItem.memoryKey` товара: «гипсовая штукатурка|кг».
        var key: String
        var name: String
        var unit: String
        var lastPrice: Double?
        var updatedAt: Date
    }

    var entries: [String: Entry] = [:]
    /// Не держим бесконечно: самые старые уходят.
    static let limit = 3000

    init(entries: [String: Entry] = [:]) { self.entries = entries }

    func entry(for raw: String) -> Entry? {
        guard let code = ShoppingBarcode.normalize(raw) else { return nil }
        return entries[code]
    }

    mutating func remember(_ raw: String, item: ShoppingItem, now: Date = Date()) {
        guard let code = ShoppingBarcode.normalize(raw) else { return }
        entries[code] = Entry(key: item.memoryKey, name: item.name, unit: item.unit,
                              lastPrice: item.actualPrice ?? item.plannedPrice ?? entries[code]?.lastPrice, updatedAt: now)
        if entries.count > Self.limit {
            let oldest = entries.sorted { $0.value.updatedAt < $1.value.updatedAt }.prefix(entries.count - Self.limit).map(\.key)
            for code in oldest { entries[code] = nil }
        }
    }

    /// Цена, которую заплатили, — к товару этих кодов (подскажет план в следующий раз).
    mutating func updatePrice(_ price: Double?, codes: [String], now: Date = Date()) {
        guard let price, price > 0 else { return }
        for code in codes where entries[code] != nil {
            entries[code]?.lastPrice = price
            entries[code]?.updatedAt = now
        }
    }

    mutating func forget(_ raw: String) {
        guard let code = ShoppingBarcode.normalize(raw) else { return }
        entries[code] = nil
    }
}

// MARK: - Строки из расчётов

enum ShoppingImport {
    /// Пустое и нечисловое — прочь; единица в порядке; сыпучее от тонны — в тоннах.
    static func cleaned(_ line: ShoppingSourceLine) -> ShoppingSourceLine? {
        var l = line
        l.name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
        l.unit = ShoppingUnits.normalize(l.unit)
        if l.unit.isEmpty { l.unit = "шт" }
        guard !l.name.isEmpty, l.quantity.isFinite, l.quantity > 1e-9, l.quantity < 1e9 else { return nil }
        if l.unit == "кг", l.quantity >= 1000, l.pack == nil, ShoppingClassifier.matches(l.name, ["песок", "песк", "песч", "щебен", "щебн", "=гравий"]) {
            l.quantity /= 1000
            l.unit = "т"
            l.unitPrice = l.unitPrice.map { $0 * 1000 }
        }
        return l
    }

    /// Этап по группе расчёта материалов комнаты («Плитка», «Штукатурка стен по маякам», «Стяжка пола»…).
    static func stageHint(group title: String) -> ShoppingStage? {
        let t = ShoppingClassifier.normalized(title)
        if ["гидроизол", "штукатур", "стяжк", "наливн", "черн"].contains(where: { t.contains($0) }) { return .rough }
        if ["плитк", "покраск", "шпакл", "напольн", "ламинат", "чист"].contains(where: { t.contains($0) }) { return .finish }
        if t.contains("электр") { return .electrical }
        if t.contains("сантех") { return .plumbing }
        return nil
    }

    /// Строки калькулятора к покупке: в расчётных единицах с упаковкой (мешки, банки, коробки) и ценой из поля
    /// «Цена материала» (за единицу цены калькулятора).
    static func calculation(kind: CalculationKind, result: CalculationResult, values: [String: String]) -> [ShoppingSourceLine] {
        func line(_ label: String) -> Double? { result.lines.first { $0.label == label }.map(\.value).flatMap { $0 > 0 ? $0 : nil } }
        func input(_ id: String) -> Double? { values[id].flatMap(CalculationEngine.parse).flatMap { $0 > 0 ? $0 : nil } }
        func size(_ value: Double) -> String { ShoppingText.number(value) }
        func mm(_ id: String) -> String { input(id).map { String(Int($0.rounded())) } ?? "?" }
        let price = input("price")
        var out: [ShoppingSourceLine] = []
        switch kind {
        case .slab, .strip, .piles:
            if let volume = line("Бетон с запасом") {
                let name = kind == .piles ? "Бетон для свай" : (kind == .slab ? "Бетон для фундаментной плиты" : "Бетон для ленточного фундамента")
                out.append(ShoppingSourceLine(name: name, quantity: volume, unit: "м³", unitPrice: price, stageHint: .rough))
            }
        case .masonry:
            if let blocks = line("Блоки с запасом") {
                let name = "Блоки \(mm("blockLength"))×\(mm("blockHeight"))×\(mm("blockWidth")) мм"
                out.append(ShoppingSourceLine(name: name, quantity: blocks, unit: "шт", unitPrice: price, stageHint: .rough))
            }
            if let glue = line("Клей для блоков") {
                out.append(ShoppingSourceLine(name: "Клей для блоков", quantity: glue, unit: "кг", pack: "мешок 25 кг", stageHint: .rough))
            } else if let mix = line("Сухая смесь для раствора") {
                out.append(ShoppingSourceLine(name: "Сухая смесь для кладочного раствора", quantity: mix, unit: "кг", pack: "мешок 25 кг", stageHint: .rough))
            }
        case .screed, .plaster:
            if let mass = line("Сухая смесь с запасом") {
                let bag = input("package") ?? 25
                out.append(ShoppingSourceLine(name: kind == .screed ? "Смесь для стяжки" : "Штукатурная смесь", quantity: mass, unit: "кг",
                                              pack: "мешок \(size(bag)) кг", packPrice: price, stageHint: .rough))
            }
        case .paint:
            if let liters = line("Краска с запасом") {
                let can = input("package") ?? 10
                out.append(ShoppingSourceLine(name: "Краска", quantity: liters, unit: "л", pack: (can >= 5 ? "ведро " : "банка ") + "\(size(can)) л",
                                              packPrice: price, stageHint: .finish))
            }
        case .tiles:
            if let area = line("Площадь с запасом") {
                let box = input("package") ?? 1.44
                out.append(ShoppingSourceLine(name: "Плитка", quantity: area, unit: "м²", pack: "коробка \(size(box)) м²", packPrice: price, stageHint: .finish))
            }
            if let glue = line("Плиточный клей") {
                let bag = input("glueBag") ?? 25
                out.append(ShoppingSourceLine(name: "Плиточный клей", quantity: glue, unit: "кг", pack: "мешок \(size(bag)) кг", stageHint: .finish))
            }
        case .rebar:
            if let bars = line("Прутков к покупке") {
                let stock = input("stock") ?? 11.7
                let mass = line("Масса к покупке")
                let name = "Арматура Ø\(mm("diameter")) мм, пруток \(size(stock)) м"
                let perBar = (price != nil && mass != nil) ? (price ?? 0) * (mass ?? 0) / bars : nil
                out.append(ShoppingSourceLine(name: name, quantity: bars, unit: "шт", unitPrice: perBar,
                                              norm: mass.map { "≈ " + ShoppingText.quantity($0) + " кг" }, stageHint: .rough))
            }
        case .roof:
            if let area = line("Покрытие с запасом") {
                out.append(ShoppingSourceLine(name: "Кровельное покрытие", quantity: area, unit: "м²", unitPrice: price, stageHint: .rough))
            }
        case .archRoof:
            if let sheets = line("Листы к покупке") {
                let name = "Листы на арочный навес \(size(input("sheetWidth") ?? 2.05))×\(size(input("sheetLength") ?? 6)) м"
                out.append(ShoppingSourceLine(name: name, quantity: sheets, unit: "шт", unitPrice: price, stageHint: .rough))
            }
        case .concreteMix:
            if let cement = line("Цемент") {
                let bag = input("package") ?? 50
                out.append(ShoppingSourceLine(name: "Цемент", quantity: cement, unit: "кг", pack: "мешок \(size(bag)) кг", packPrice: price, stageHint: .rough))
            }
            if let sand = line("Песок") { out.append(ShoppingSourceLine(name: "Песок строительный", quantity: sand, unit: "кг", stageHint: .rough)) }
            if let gravel = line("Щебень") { out.append(ShoppingSourceLine(name: "Щебень", quantity: gravel, unit: "кг", stageHint: .rough)) }
        case .drywall:
            if let sheets = line("Листы с запасом") {
                let name = "Гипсокартон \(size(input("sheetLength") ?? 2.5))×\(size(input("sheetWidth") ?? 1.2)) м"
                out.append(ShoppingSourceLine(name: name, quantity: sheets, unit: "шт", unitPrice: price, stageHint: .rough))
            }
            if let screws = line("Саморезы") {
                out.append(ShoppingSourceLine(name: "Саморезы для гипсокартона", quantity: screws, unit: "шт", stageHint: .tools))
            }
        case .insulation:
            if let volume = line("Объём утеплителя с запасом") {
                let pack = input("package") ?? 0.288
                out.append(ShoppingSourceLine(name: "Утеплитель", quantity: volume, unit: "м³", pack: "упаковка \(size(pack)) м³", packPrice: price, stageHint: .rough))
            }
        case .fence:
            if let sheets = line("Листы профнастила") {
                out.append(ShoppingSourceLine(name: "Профнастил для забора", quantity: sheets, unit: "шт", unitPrice: price, stageHint: .rough))
            }
            if let posts = line("Столбы") {
                let length = (input("height") ?? 0) + (input("postDepth") ?? 0)
                out.append(ShoppingSourceLine(name: "Столбы забора", quantity: posts, unit: "шт",
                                              norm: length > 0 ? "длина " + size(length) + " м" : nil, stageHint: .rough))
            }
            if let rails = line("Лаги (профтруба)") {
                out.append(ShoppingSourceLine(name: "Профтруба для лаг", quantity: rails, unit: "м", pack: "труба 6 м", stageHint: .rough))
            }
            if let concrete = line("Бетон для столбов") {
                out.append(ShoppingSourceLine(name: "Бетон для столбов", quantity: concrete, unit: "м³", stageHint: .rough))
            }
        case .wallpaper:
            if let rolls = line("Рулоны к покупке") {
                let name = "Обои, рулон \(size(input("rollWidth") ?? 1.06))×\(size(input("rollLength") ?? 10.05)) м"
                out.append(ShoppingSourceLine(name: name, quantity: rolls, unit: "шт", unitPrice: price, stageHint: .finish))
            }
        case .laminate:
            if let area = line("Площадь с запасом") {
                let box = input("package") ?? 2
                out.append(ShoppingSourceLine(name: "Ламинат", quantity: area, unit: "м²", pack: "упаковка \(size(box)) м²", packPrice: price, stageHint: .finish))
            }
            if let underlay = line("Подложка с нахлёстом") {
                let roll = input("underlay") ?? 10
                out.append(ShoppingSourceLine(name: "Подложка под ламинат", quantity: underlay, unit: "м²", pack: "рулон \(size(roll)) м²", stageHint: .finish))
            }
            if let run = line("Плинтус с запасом") {
                out.append(ShoppingSourceLine(name: "Плинтус напольный", quantity: run, unit: "м", pack: "планка 2,5 м", stageHint: .finish))
            }
        case .skirting:
            if let run = line("Длина с запасом") {
                let plank = input("plank") ?? 2.5
                out.append(ShoppingSourceLine(name: "Плинтус напольный", quantity: run, unit: "м", pack: "планка \(size(plank)) м", packPrice: price, stageHint: .finish))
            }
            if let corners = line("Углы") {
                out.append(ShoppingSourceLine(name: "Углы для плинтуса", quantity: corners, unit: "шт", stageHint: .finish))
            }
            if let joints = line("Соединители ≈") {
                out.append(ShoppingSourceLine(name: "Соединители для плинтуса", quantity: joints, unit: "шт", stageHint: .finish))
            }
        case .waterproofing:
            if let mass = line("Мастика с запасом") {
                let bucket = input("package") ?? 15
                out.append(ShoppingSourceLine(name: "Гидроизоляционная мастика", quantity: mass, unit: "кг", pack: "ведро \(size(bucket)) кг", packPrice: price, stageHint: .rough))
            }
            if let tape = line("Гидроизоляционная лента") {
                out.append(ShoppingSourceLine(name: "Гидроизоляционная лента", quantity: tape, unit: "м", stageHint: .rough))
            }
        case .selfLeveling:
            if let mass = line("Смесь с запасом") {
                let bag = input("package") ?? 25
                out.append(ShoppingSourceLine(name: "Смесь для наливного пола", quantity: mass, unit: "кг", pack: "мешок \(size(bag)) кг", packPrice: price, stageHint: .rough))
            }
        case .slopes:
            if let panels = line("Сэндвич‑панели 3 × 1,5 м") {
                out.append(ShoppingSourceLine(name: "Сэндвич‑панель ПВХ для откосов 3×1,5 м", quantity: panels, unit: "шт", unitPrice: price, stageHint: .finish))
            }
            if let starts = line("Стартовый профиль, 3 м") {
                out.append(ShoppingSourceLine(name: "Стартовый профиль для откосов 3 м", quantity: starts, unit: "шт", stageHint: .finish))
            }
            if let edges = line("F‑профиль, 3 м") {
                out.append(ShoppingSourceLine(name: "F‑профиль для откосов 3 м", quantity: edges, unit: "шт", stageHint: .finish))
            }
        case .electricPoints:
            if let cable = line("Кабель с запасом") {
                out.append(ShoppingSourceLine(name: "Кабель для электроточек", quantity: cable, unit: "м", unitPrice: price, stageHint: .electrical))
            }
            if let boxes = line("Подрозетники") {
                out.append(ShoppingSourceLine(name: "Подрозетники", quantity: boxes, unit: "шт", stageHint: .electrical))
            }
            if let devices = line("Механизмы (розетки и выключатели)") {
                out.append(ShoppingSourceLine(name: "Розетки и выключатели (механизмы)", quantity: devices, unit: "шт", stageHint: .electrical))
            }
        case .primer:
            if let liters = line("Грунт с запасом") {
                let can = input("package") ?? 10
                out.append(ShoppingSourceLine(name: "Грунтовка", quantity: liters, unit: "л", pack: "канистра \(size(can)) л", packPrice: price, stageHint: .rough))
            }
        }
        // Калькулятор уже считает с запасом («Площадь с запасом», «Листы с запасом»): второй запас не прибавляем.
        for index in out.indices { out[index].reserveIncluded = true }
        return out
    }
}

// MARK: - Расчёт комнаты, смета дома, пример

extension ShoppingImport {
    /// Ключ цены строки расчёта комнаты — как её отправляет поиск цен (`RoomMaterialsView.price()`): упаковками —
    /// «Название (мешок 25 кг)» и цена за упаковку, иначе — название и цена за единицу расчёта.
    static func priceKey(_ line: MaterialLine) -> String {
        if line.packs != nil, let pack = line.pack { return "\(line.name) (\(pack))" }
        return line.name
    }

    /// Расчёт материалов комнаты (`RoomMaterials.calculate`): строки с упаковками, нормой и этапом по группе;
    /// `prices` — найденные цены по `priceKey` (нет — без цены, её можно вписать в списке).
    static func materials(_ groups: [MaterialGroup], prices: [String: Double] = [:]) -> [ShoppingSourceLine] {
        var out: [ShoppingSourceLine] = []
        for group in groups {
            let hint = stageHint(group: group.title)
            for line in group.lines {
                let price = prices[priceKey(line)].flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
                let byPack = line.packs != nil && line.pack != nil
                out.append(ShoppingSourceLine(name: line.name, quantity: line.quantity, unit: line.unit, packs: line.packs, pack: line.pack,
                                              unitPrice: byPack ? nil : price, packPrice: byPack ? price : nil,
                                              norm: line.norm.isEmpty ? nil : line.norm, stageHint: hint, reserveIncluded: true))
            }
        }
        return out
    }

    /// Этап по разделу сметы дома или квартиры («Фундамент», «Коробка», «Инженерия», «Отделка»…).
    static func sectionHint(_ section: String) -> ShoppingStage? {
        if let hint = stageHint(group: section) { return hint }
        let t = ShoppingClassifier.normalized(section)
        if ["фундамент", "основани", "короб", "каркас", "стен", "перекрыт", "кровл", "фасад", "утепл", "проём", "проем"].contains(where: { t.contains($0) }) {
            return .rough
        }
        if ["отделк", "пол", "потол", "двер"].contains(where: { t.contains($0) }) { return .finish }
        return nil
    }

    /// Строка сметы с ценой материала за единицу: только то, что покупают (у работ без материала цены нет — не берём).
    static func estimateLine(title: String, section: String, quantity: Double, unit: String, materialPrice: Double) -> ShoppingSourceLine? {
        guard materialPrice > 0, materialPrice.isFinite, quantity > 1e-9 else { return nil }
        return ShoppingSourceLine(name: title, quantity: quantity, unit: unit, unitPrice: materialPrice, stageHint: sectionHint(section))
    }
}

extension ShoppingList {
    /// Пример для показа и снимков экрана: ремонт ванной и комнаты, часть уже куплена, часть в корзине.
    static func sample(projectKey: String = "demo", now: Date = Date()) -> ShoppingList {
        var list = ShoppingList(projectKey: projectKey, title: ShoppingText.t("Квартира на Лесной"), reservePercent: 5, now: now)
        let bath = ShoppingImportSource(key: "sample-bath", title: ShoppingText.t("Ванная"))
        list.merge([
            ShoppingSourceLine(name: "Керамогранит 600×600 — пол", quantity: 5.6, unit: "м²", unitPrice: 1890, stageHint: .finish),
            ShoppingSourceLine(name: "Плиточный клей", quantity: 118, unit: "кг", pack: "мешок 25 кг", packPrice: 640, stageHint: .finish),
            ShoppingSourceLine(name: "Затирка эпоксидная", quantity: 3.2, unit: "кг", packPrice: 2350, stageHint: .finish),
            ShoppingSourceLine(name: "Гидроизоляция обмазочная", quantity: 14, unit: "кг", packPrice: 3900, stageHint: .rough),
            ShoppingSourceLine(name: "Гипсовая штукатурка", quantity: 226, unit: "кг", pack: "мешок 30 кг", packPrice: 520, stageHint: .rough),
            ShoppingSourceLine(name: "Смеситель для раковины", quantity: 1, unit: "шт", unitPrice: 7400),
            ShoppingSourceLine(name: "Гофра для унитаза", quantity: 1, unit: "шт", unitPrice: 450)
        ], from: bath, now: now)
        let room = ShoppingImportSource(key: "sample-room", title: ShoppingText.t("Спальня"))
        list.merge([
            ShoppingSourceLine(name: "Краска интерьерная матовая", quantity: 11.5, unit: "л", unitPrice: 690, stageHint: .finish),
            ShoppingSourceLine(name: "Грунтовка глубокого проникновения", quantity: 8, unit: "л", unitPrice: 95, stageHint: .rough),
            ShoppingSourceLine(name: "Ламинат 33 класс", quantity: 16.8, unit: "м²", unitPrice: 1150, stageHint: .finish),
            ShoppingSourceLine(name: "Подложка под ламинат", quantity: 16.8, unit: "м²", unitPrice: 85, stageHint: .finish),
            ShoppingSourceLine(name: "Плинтус напольный", quantity: 17.2, unit: "м", unitPrice: 210, stageHint: .finish),
            ShoppingSourceLine(name: "Кабель ВВГнг 3×2,5", quantity: 45, unit: "м", unitPrice: 98),
            ShoppingSourceLine(name: "Розетка с заземлением", quantity: 6, unit: "шт", unitPrice: 340)
        ], from: room, now: now)
        list.addCustom(name: "Перчатки рабочие", unit: "пара", count: 3, price: 90, now: now)
        func id(_ prefix: String) -> UUID? { list.items.first { $0.name.hasPrefix(prefix) }?.id }
        for prefix in ["Гипсовая штукатурка", "Гидроизоляция", "Грунтовка", "Кабель"] {
            if let id = id(prefix) { list.setStatus(.bought, of: id, now: now) }
        }
        if let id = id("Гипсовая штукатурка"), var item = list.item(id) {
            item.actualPrice = 489
            item.barcodes = ["4607001234561"]
            list.update(item, now: now)
            list.markSpendRecorded([id], now: now)
        }
        for prefix in ["Плиточный клей", "Розетка"] {
            if let id = id(prefix) { list.setStatus(.inCart, of: id, now: now) }
        }
        return list
    }
}

// MARK: - «Где купить»: поиск позиции на сайтах магазинов

/// Магазин или маркетплейс с поиском по ссылке: только ссылка на поиск — без цен и наличия (их смотрят на сайте).
/// Встроенный список — `builtIn`; сервер может заменить шаблон, добавить региональную сеть или скрыть сломанную ссылку.
struct StoreSearchLink: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    /// https://…{q}… — место запроса отмечено {q}.
    var template: String
    var domain: String

    init(id: String, title: String, template: String, domain: String) {
        self.id = id
        self.title = title
        self.template = template
        self.domain = domain
    }

    /// Ссылка поиска: запрос кодируется целиком (кириллица, пробелы, «×», «/»), постоянная часть шаблона — как есть.
    func url(for query: String) -> URL? {
        let clean = query.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !clean.isEmpty, template.lowercased().hasPrefix("https://"), template.contains("{q}"),
              let encoded = clean.addingPercentEncoding(withAllowedCharacters: Self.queryAllowed) else { return nil }
        let parts = template.components(separatedBy: "{q}").map { $0.addingPercentEncoding(withAllowedCharacters: Self.templateAllowed) ?? $0 }
        return URL(string: parts.joined(separator: encoded))
    }

    private static let queryAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static let templateAllowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "%#"))

    /// Встроенные: крупные сети и маркетплейсы по всей России. Шаблоны проверяются на устройстве; сломанный сервер
    /// заменяет без обновления приложения (`/v1/market/stores`). DOM Лента (бывший OBI) — через поиск Яндекса.
    static let builtIn: [StoreSearchLink] = [
        StoreSearchLink(id: "lemanapro", title: "Лемана ПРО", template: "https://lemanapro.ru/search/?q={q}", domain: "lemanapro.ru"),
        StoreSearchLink(id: "petrovich", title: "Петрович", template: "https://petrovich.ru/search/?q={q}", domain: "petrovich.ru"),
        StoreSearchLink(id: "vseinstrumenti", title: "ВсеИнструменты.ру", template: "https://www.vseinstrumenti.ru/search/?what={q}", domain: "vseinstrumenti.ru"),
        StoreSearchLink(id: "domlenta", title: "DOM Лента",
                        template: "https://yandex.ru/search/?text=DOM%20%D0%9B%D0%B5%D0%BD%D1%82%D0%B0%20{q}", domain: "yandex.ru"),
        StoreSearchLink(id: "yandexmarket", title: "Яндекс Маркет", template: "https://market.yandex.ru/search?text={q}", domain: "market.yandex.ru"),
        StoreSearchLink(id: "ozon", title: "Ozon", template: "https://www.ozon.ru/search/?text={q}", domain: "ozon.ru"),
        StoreSearchLink(id: "wildberries", title: "Wildberries", template: "https://www.wildberries.ru/catalog/0/search.aspx?search={q}", domain: "wildberries.ru"),
        StoreSearchLink(id: "avito", title: "Авито", template: "https://www.avito.ru/rossiya?q={q}", domain: "avito.ru")
    ]

    /// Ответ сервера `{ stores: [{ id, title, template, domain } | { id, disabled: true }] }` поверх встроенного списка:
    /// тот же id — замена шаблона, новый — региональная сеть в конец, `disabled` — скрыть. Неверные записи пропускаются.
    static func merged(builtIn: [StoreSearchLink] = builtIn, server data: Data?) -> [StoreSearchLink] {
        guard let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = json["stores"] as? [[String: Any]] else { return builtIn }
        var out = builtIn
        for entry in list {
            guard let id = entry["id"] as? String, !id.isEmpty else { continue }
            if entry["disabled"] as? Bool == true { out.removeAll { $0.id == id }; continue }
            guard let title = entry["title"] as? String, !title.isEmpty, let template = entry["template"] as? String,
                  template.lowercased().hasPrefix("https://"), template.contains("{q}") else { continue }
            let domain = (entry["domain"] as? String) ?? URL(string: template.replacingOccurrences(of: "{q}", with: "q"))?.host ?? ""
            let link = StoreSearchLink(id: id, title: title, template: template, domain: domain)
            if let index = out.firstIndex(where: { $0.id == id }) { out[index] = link } else { out.append(link) }
        }
        return out
    }
}

// MARK: - «Заявка в магазин»: список покупок продавцу или снабженцу

/// Отправленная заявка: кому, когда и какие позиции.
struct StoreRequest: Codable, Equatable, Sendable {
    var date: Date
    var store: String
    var itemIDs: [UUID]
}

/// Что положить в заявку и что написать о доставке. Цены в заявку не идут — их называет магазин.
struct StoreRequestOptions: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        /// Всё, что ещё нужно купить (нужно + в корзине).
        case open
        case stage(ShoppingStage)
        case section(ShoppingStoreSection)
    }

    var scope: Scope = .open
    /// Адрес доставки; пусто — заберу сам (просим только счёт).
    var deliveryAddress = ""
    var desiredDate: Date? = nil
    /// Этаж — только для квартиры; nil — не писать.
    var floor: Int? = nil
    var lift = true
    /// «Иван, +7 900 …».
    var contact = ""
    var analogsOK = true
    /// Счёт на компанию (из профиля КП): «ИП Иванов», ИНН.
    var invoiceCompany = ""
    var invoiceINN = ""

    init(scope: Scope = .open, deliveryAddress: String = "", desiredDate: Date? = nil, floor: Int? = nil, lift: Bool = true,
         contact: String = "", analogsOK: Bool = true, invoiceCompany: String = "", invoiceINN: String = "") {
        self.scope = scope
        self.deliveryAddress = deliveryAddress
        self.desiredDate = desiredDate
        self.floor = floor
        self.lift = lift
        self.contact = contact
        self.analogsOK = analogsOK
        self.invoiceCompany = invoiceCompany
        self.invoiceINN = invoiceINN
    }
}

extension ShoppingList {
    /// Позиции заявки по порядку этапов: не купленные, с ненулевым остатком, в выбранном объёме.
    func requestItems(_ options: StoreRequestOptions) -> [ShoppingItem] {
        let r = reserve
        let order = ShoppingStage.allCases
        let open = items.enumerated().filter { _, item in
            guard item.status != .bought, item.remainingCount(reserve: r) > 1e-9 else { return false }
            switch options.scope {
            case .open: return true
            case .stage(let stage): return item.stage == stage
            case .section(let section): return item.section == section
            }
        }
        return open.sorted { a, b in
            let sa = order.firstIndex(of: a.element.stage) ?? 0, sb = order.firstIndex(of: b.element.stage) ?? 0
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map(\.element)
    }

    /// Текст заявки: «Здравствуйте! Прошу выставить счёт и посчитать доставку:», нумерованный список с количеством
    /// в упаковках, доставка (адрес, дата, этаж и лифт), аналоги, счёт на компанию, контакт. Без цен.
    func requestText(options: StoreRequestOptions) -> String {
        let list = requestItems(options)
        let address = options.deliveryAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = [ShoppingText.t(address.isEmpty ? "Здравствуйте! Прошу выставить счёт:" : "Здравствуйте! Прошу выставить счёт и посчитать доставку:")]
        for (index, item) in list.enumerated() {
            var line = "\(index + 1). \(ShoppingText.t(item.name)) — \(item.countText(item.remainingCount(reserve: reserve)))"
            if let article = item.article?.trimmingCharacters(in: .whitespacesAndNewlines), !article.isEmpty {
                line += " (" + ShoppingText.t("арт.") + " " + article + ")"
            }
            out.append(line)
        }
        out.append("")
        if !address.isEmpty {
            var delivery = String(format: ShoppingText.t("Доставка: %@"), address)
            if let date = options.desiredDate { delivery += ", " + Self.dayText(date) }
            out.append(delivery + ".")
            if let floor = options.floor {
                out.append(String(format: ShoppingText.t(options.lift ? "Этаж %lld, лифт есть." : "Этаж %lld, без лифта."), floor))
            }
        } else if let date = options.desiredDate {
            out.append(String(format: ShoppingText.t("Желательная дата: %@"), Self.dayText(date)) + ".")
        }
        if options.analogsOK { out.append(ShoppingText.t("Можно аналоги.")) }
        let company = options.invoiceCompany.trimmingCharacters(in: .whitespacesAndNewlines)
        let inn = options.invoiceINN.trimmingCharacters(in: .whitespacesAndNewlines)
        if !company.isEmpty {
            out.append(inn.isEmpty ? String(format: ShoppingText.t("Счёт на %@."), company) : String(format: ShoppingText.t("Счёт на %@, ИНН %@."), company, inn))
        }
        let contact = options.contact.trimmingCharacters(in: .whitespacesAndNewlines)
        if !contact.isEmpty { out.append(String(format: ShoppingText.t("Контакт: %@"), contact)) }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// Таблица заявки для Excel: UTF‑8 с BOM, разделитель «;», дробная часть через запятую, строки «\r\n».
    /// Столбцы: №;Наименование;Количество;Ед.;Упаковка;Артикул;Ссылка.
    func requestCSV(options: StoreRequestOptions) -> String {
        func field(_ text: String) -> String {
            let needsQuotes = text.contains(";") || text.contains("\"") || text.contains("\n") || text.contains("\r")
            let body = text.replacingOccurrences(of: "\"", with: "\"\"")
            return needsQuotes ? "\"" + body + "\"" : body
        }
        let header = ["№", "Наименование", "Количество", "Ед.", "Упаковка", "Артикул", "Ссылка"].map { field(ShoppingText.t($0)) }
        var rows = [header.joined(separator: ";")]
        for (index, item) in requestItems(options).enumerated() {
            let count = item.remainingCount(reserve: reserve)
            let unit: String
            let pack: String
            if let package = item.package {
                unit = package.kind.title
                pack = package.label
            } else if item.fixedPacks != nil {
                unit = "уп"
                pack = item.packLabel ?? ""
            } else {
                unit = item.unit
                pack = ""
            }
            let cells = [String(index + 1), ShoppingText.t(item.name), Self.csvNumber(count), ShoppingText.t(unit), pack,
                         item.article ?? "", item.productURL ?? ""]
            rows.append(cells.map(field).joined(separator: ";"))
        }
        return "\u{FEFF}" + rows.joined(separator: "\r\n") + "\r\n"
    }

    /// Запомнить отправленную заявку: строки списка покажут «запрошено: магазин, дата».
    mutating func logRequest(store: String, itemIDs: [UUID], now: Date = Date()) {
        let name = store.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !itemIDs.isEmpty else { return }
        requests.append(StoreRequest(date: now, store: name.isEmpty ? ShoppingText.t("магазин") : name, itemIDs: itemIDs))
        if requests.count > 100 { requests.removeFirst(requests.count - 100) }
        updatedAt = now
    }

    /// Последняя заявка, в которой была позиция.
    func lastRequest(for id: UUID) -> StoreRequest? { requests.last { $0.itemIDs.contains(id) } }

    /// «12 декабря» на языке приложения.
    static func dayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = CalculationEngine.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        return formatter.string(from: date)
    }

    /// Число для русского Excel: до двух знаков, запятая, без лишних нулей («8», «2,5», «0,25»).
    static func csvNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        var text = String(format: "%.2f", (value * 100).rounded() / 100)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Хранение

/// Списки объектов и память штрихкодов — JSON‑файлы в Application Support/Shopping.
final class ShoppingListStore {
    let directory: URL

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Shopping", isDirectory: true)
    }

    init(directory: URL = ShoppingListStore.defaultDirectory) {
        self.directory = directory
    }

    /// Имя файла из id объекта: только буквы, цифры, «-» и «_».
    static func fileName(for projectKey: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let safe = String(projectKey.map { allowed.contains($0) ? $0 : "_" }.prefix(80))
        return "list-" + (safe.isEmpty ? "default" : safe) + ".json"
    }

    func url(for projectKey: String) -> URL { directory.appendingPathComponent(Self.fileName(for: projectKey)) }
    private var memoryURL: URL { directory.appendingPathComponent("barcodes.json") }

    /// Список объекта; нет файла — nil. Испорченный файл откладывается в копию (не затирается следующим сохранением).
    func load(_ projectKey: String) -> ShoppingList? {
        guard var list = decoded(projectKey) else { return nil }
        list.origin.id = UUID()
        Self.remember(opened: list.origin.id, list)
        return list
    }

    private func decoded(_ projectKey: String) -> ShoppingList? {
        let file = url(for: projectKey)
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(ShoppingList.self, from: data)
        } catch {
            let backup = file.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: backup)
            return nil
        }
    }

    /// Список изменили на этом iPhone — отправить соавторам. `object` — ключ объекта. Открытому списку — тоже повод взять
    /// `newer(than:)`: материалы могли добавить из другой вкладки.
    static let changed = Notification.Name("shopping.changed")
    /// Пришли правки соавтора — открытый список перечитать. `object` — ключ объекта.
    static let received = Notification.Name("shopping.received")

    /// Сохранить правки этого iPhone: изменившееся получает время, убранное запоминается — по ним список сольётся с правками
    /// соавтора. Ничего не изменилось — файл не трогаем.
    ///
    /// Список открыт в одной вкладке, а материалы добавили из комнаты в другой: на экране — старая копия. Её правки
    /// накладываются на то, что лежит в файле; раньше она записывалась целиком, и добавленное пропадало.
    func save(_ list: ShoppingList, now: Date = Date()) throws {
        var next = list
        defer { Self.remember(opened: list.origin.id, next) }
        if let old = current(list.projectKey) {
            let seen = Self.opened(list.origin.id, list.projectKey)
            next.stampChanges(from: seen ?? old, now: now)
            if let seen, !seen.sameContent(as: old), var joined = ShoppingList.merged(local: next, remote: old, now: now) {
                joined.reminder = next.reminder == seen.reminder ? old.reminder : next.reminder
                guard !joined.sameContent(as: old) else { return }
                try write(joined)
                NotificationCenter.default.post(name: Self.changed, object: list.projectKey)
                // На экране ещё старая копия — перечитает.
                NotificationCenter.default.post(name: Self.received, object: list.projectKey)
                return
            }
            guard !next.sameContent(as: old) else { return }
        }
        try write(next)
        NotificationCenter.default.post(name: Self.changed, object: list.projectKey)
    }

    /// Список после слияния с правками соавтора — как есть, без новых отметок. Название и напоминание у каждого свои.
    /// false — ничего нового.
    @discardableResult
    func receive(_ list: ShoppingList, for projectKey: String) -> Bool {
        let mine = current(projectKey)
        var next = list
        next.projectKey = projectKey
        next.title = mine?.title ?? list.title
        next.reminder = mine?.reminder
        if let mine, next.sameContent(as: mine) { return false }
        guard (try? write(next)) != nil else { return false }
        NotificationCenter.default.post(name: Self.received, object: projectKey)
        return true
    }

    /// Свежий список, если файл поменялся мимо этого экрана (пришли правки соавтора, материалы добавили из комнаты); nil — на
    /// экране то же самое. Звать, когда экран снова показали.
    func newer(than list: ShoppingList) -> ShoppingList? {
        guard let saved = current(list.projectKey), let seen = Self.opened(list.origin.id, list.projectKey), !seen.sameContent(as: saved) else { return nil }
        return load(list.projectKey)
    }

    private func write(_ list: ShoppingList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let file = url(for: list.projectKey)
        try encoder.encode(list).write(to: file, options: .atomic)
        remember(list, at: file.path)
    }

    func delete(_ projectKey: String) {
        let file = url(for: projectKey)
        try? FileManager.default.removeItem(at: file)
        UserDefaults.standard.removeObject(forKey: ShopPriceBook.ticketPrefix + projectKey)
        Self.cacheLock.lock()
        Self.cache[file.path] = nil
        Self.cacheLock.unlock()
    }

    func loadMemory() -> ShoppingBarcodeMemory {
        guard let data = try? Data(contentsOf: memoryURL), let memory = try? JSONDecoder().decode(ShoppingBarcodeMemory.self, from: data) else {
            return ShoppingBarcodeMemory()
        }
        return memory
    }

    func saveMemory(_ memory: ShoppingBarcodeMemory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(memory).write(to: memoryURL, options: .atomic)
    }

    /// Сколько куплено из скольких (nil — списка ещё нет): плитка «Закупка» на «Деньгах» и «Доме», этап «Закупка» — все по
    /// этому числу. Можно звать при каждом показе экрана.
    func progress(_ projectKey: String) -> ShoppingProgress? {
        guard let items = current(projectKey)?.items, !items.isEmpty else { return nil }
        return ShoppingProgress(bought: items.filter(\.isBought).count, total: items.count)
    }

    /// Сохранённый список. Файл разбирается заново, только когда изменился.
    func current(_ projectKey: String) -> ShoppingList? {
        let path = url(for: projectKey).path
        guard let stamp = Self.stamp(path) else { return nil }
        Self.cacheLock.lock()
        let known = Self.cache[path]
        Self.cacheLock.unlock()
        if let known, known.stamp == stamp { return known.list }
        guard let list = decoded(projectKey) else { return nil }
        remember(list, at: path)
        return list
    }

    /// Что видели открытые экраны: метка списка → каким он был при открытии или при последнем сохранении оттуда.
    private static var openedLists: [(id: UUID, list: ShoppingList)] = []

    private static func opened(_ id: UUID?, _ projectKey: String) -> ShoppingList? {
        guard let id else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return openedLists.first { $0.id == id && $0.list.projectKey == projectKey }?.list
    }

    private static func remember(opened id: UUID?, _ list: ShoppingList) {
        guard let id else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        openedLists.removeAll { $0.id == id }
        openedLists.append((id, list))
        // Столько экранов сразу не бывает; без метки список сохраняется, как раньше, поверх файла.
        if openedLists.count > 60 { openedLists.removeFirst(openedLists.count - 60) }
    }

    private func remember(_ list: ShoppingList, at path: String) {
        guard let stamp = Self.stamp(path) else { return }
        Self.cacheLock.lock()
        Self.cache[path] = (stamp, list)
        Self.cacheLock.unlock()
    }

    private struct FileStamp: Equatable { let date: Date, size: Int }
    private static func stamp(_ path: String) -> FileStamp? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: path), let date = values[.modificationDate] as? Date else { return nil }
        return FileStamp(date: date, size: (values[.size] as? NSNumber)?.intValue ?? 0)
    }
    private static let cacheLock = NSLock()
    private static var cache: [String: (stamp: FileStamp, list: ShoppingList)] = [:]
}

/// Кто сейчас покупает на этом iPhone — подпись «взял» в общем списке. Ставит приложение (имя человека в объекте).
enum ShoppingBuyer {
    nonisolated(unsafe) static var name = ""
}

/// Что покупать на этой неделе: по графику работ, а не весь список сразу.
struct ShoppingWeek: Equatable, Sendable {
    /// Когда начинаются работы, к которым это покупают; уже идущие — сегодня.
    let starts: [ShoppingStage: Date]
    let now: Date
    /// Материал нужен к началу работ: смотрим на неделю вперёд.
    static let ahead: TimeInterval = 7 * 86_400

    /// Работа графика: название, начало и сделана ли.
    struct Work: Equatable, Sendable {
        var title: String
        var start: Date
        var isDone: Bool
    }

    init(_ works: [Work], now: Date = Date()) {
        var starts: [ShoppingStage: Date] = [:]
        for work in works where !work.isDone {
            guard let stage = Self.stage(of: work.title) else { continue }
            let start = max(work.start, now)
            starts[stage] = min(starts[stage] ?? start, start)
        }
        self.starts = starts
        self.now = now
    }

    func isSoon(_ stage: ShoppingStage) -> Bool { starts[stage].map { $0.timeIntervalSince(now) < Self.ahead } ?? false }

    /// Ближайший по графику вид работ из этих.
    func next(_ stages: Set<ShoppingStage>) -> ShoppingStage? {
        starts.filter { stages.contains($0.key) }.min { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }?.key
    }

    /// Какие покупки нужны этой работе: «Плитка в санузле» — чистовые, «Штукатурка стен» — черновые; не понять — nil.
    static func stage(of work: String) -> ShoppingStage? {
        let text = ShoppingClassifier.normalized(work)
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["электр", "розет", "проводк", "кабел", "щит"]) { return .electrical }
        if has(["сантех", "водоснаб", "канализ", "отоплен", "трубы", "водопровод"]) { return .plumbing }
        if has(["штукатур", "стяжк", "шпатл", "шпакл", "перегород", "кладк", "гипсокартон", "черново", "наливн", "фундамент", "утеплен", "кровл"]) { return .rough }
        if has(["плитк", "покрас", "окраск", "обои", "обоев", "ламинат", "паркет", "чистов", "плинтус", "двер", "потол", "полы", "пола", "отделк"]) { return .finish }
        return nil
    }
}

/// Сколько куплено из списка закупки.
struct ShoppingProgress: Equatable, Sendable {
    var bought: Int
    var total: Int

    /// Осталось купить — цифра на плитке «Закупка».
    var left: Int { max(0, total - bought) }
    var isDone: Bool { total > 0 && left == 0 }
    /// «куплено 4 из 15».
    var text: String { String(format: ShoppingText.t("куплено %lld из %lld"), bought, total) }
}

// MARK: - Общий список: закупка едет соавтору вместе с объектом
//
// Муж и жена открыли один объект, а списки у них были разные: одно и то же можно купить дважды. Теперь список уходит и
// приходит с объектом (`ProjectWorkspace.shopping`). У позиции три отметки правки — «что нужно», «куплено» и цена по факту:
// один поправил количество, другой в это время купил — остаётся и то и другое. Записи в «Потрачено» складываются по
// номерам покупок.

extension ShoppingItem {
    /// Та же позиция с отметкой «куплено» от `other`.
    fileprivate func marked(like other: ShoppingItem) -> ShoppingItem {
        var out = self
        out.status = other.status
        out.boughtCount = other.boughtCount
        out.boughtAt = other.boughtAt
        out.markAt = other.markAt
        out.takenBy = other.takenBy
        out.leftover = other.leftover
        return out
    }

    /// Та же позиция с ценой по факту от `other`.
    fileprivate func priced(like other: ShoppingItem) -> ShoppingItem {
        var out = self
        out.actualPrice = other.actualPrice
        out.priceAt = other.priceAt
        return out
    }

    /// То, что решает человек до покупки: без отметки, цены по факту и записей в «Потрачено».
    fileprivate func need(like other: ShoppingItem) -> ShoppingItem {
        var out = marked(like: other).priced(like: other)
        out.recorded = other.recorded
        out.spentRecorded = other.spentRecorded
        out.needAt = other.needAt
        return out
    }

    private func isSameMark(_ other: ShoppingItem) -> Bool {
        status == other.status && boughtCount == other.boughtCount && boughtAt == other.boughtAt && takenBy == other.takenBy && leftover == other.leftover
    }

    /// Эта позиция с правками карточки: `next` — что сохранили, `was` — что открыли.
    fileprivate func edited(_ next: ShoppingItem, was: ShoppingItem) -> ShoppingItem {
        var out = next.need(like: was) == was ? self : next.need(like: self)
        if !next.isSameMark(was) { out = out.marked(like: next) }
        if next.actualPrice != was.actualPrice { out = out.priced(like: next) }
        return out
    }

    /// Поставить время тому, что изменилось с прошлого сохранения (`old`). У записей в «Потрачено» время своё.
    fileprivate mutating func stamp(from old: ShoppingItem, now: Date) {
        let isSameNeed = need(like: old) == old, isBoughtSame = isSameMark(old), isPriceSame = actualPrice == old.actualPrice
        needAt = isSameNeed ? old.needAt : now
        markAt = isBoughtSame ? old.markAt : now
        priceAt = isPriceSame ? old.priceAt : now
    }

    /// Собранное из расчётов само — «никогда»: у соавтора та же позиция, и его правка важнее.
    fileprivate var needDate: Date { needAt ?? (custom ? addedAt : .distantPast) }
    fileprivate var markDate: Date { markAt ?? boughtAt ?? .distantPast }
    /// Когда позицию трогали последний раз — чтобы не убрать её вместе с удалением, сделанным раньше.
    fileprivate var touchedAt: Date { max(needDate, markDate, priceAt ?? .distantPast) }

    private var progressRank: Int { status == .bought ? 2 : (status == .inCart ? 1 : 0) }

    /// Одна позиция с двух iPhone. Номер — пришедший: списки, собранные порознь, сходятся на одном.
    fileprivate static func merged(_ mine: ShoppingItem, _ theirs: ShoppingItem, reserve: Double) -> ShoppingItem {
        let need = mine.needDate > theirs.needDate ? mine : theirs
        let sameTime = mine.markDate == theirs.markDate
        let mark = (sameTime ? mine.progressRank > theirs.progressRank : mine.markDate > theirs.markDate) ? mine : theirs
        let myPrice = mine.priceAt ?? .distantPast, theirPrice = theirs.priceAt ?? .distantPast
        // Отметок нет — цену прежней версии знает кто‑то один.
        let price = myPrice == theirPrice ? (theirs.actualPrice == nil ? mine : theirs) : (myPrice > theirPrice ? mine : theirs)
        var out = need.marked(like: mark).priced(like: price)
        out.id = theirs.id
        if mine.recorded.isEmpty && theirs.recorded.isEmpty {
            out.spentRecorded = max(mine.spentRecorded, theirs.spentRecorded)
        } else {
            out.setRecorded(merged(mine.allRecorded, theirs.allRecorded))
        }
        // Один купил всё, что было нужно, а другой увеличил количество — «докупить».
        let wasEnough = mark.buyCount(reserve: reserve) <= mark.boughtCount + 1e-9
        if out.status == .bought, wasEnough, out.buyCount(reserve: reserve) > out.boughtCount + 1e-9 { out.status = .needed }
        return out
    }

    /// Записи в «Потрачено» двух человек: у каждой покупки — более поздняя.
    private static func merged(_ mine: [ShoppingRecorded], _ theirs: [ShoppingRecorded]) -> [ShoppingRecorded] {
        var out = theirs
        for part in mine {
            if let i = out.firstIndex(where: { $0.purchase == part.purchase }) {
                if part.at > out[i].at { out[i] = part }
            } else {
                out.append(part)
            }
        }
        return out.sorted { $0.at != $1.at ? $0.at < $1.at : ($0.purchase?.uuidString ?? "") < ($1.purchase?.uuidString ?? "") }
    }
}

extension ShoppingList {
    private static let removedLifetime: TimeInterval = 90 * 24 * 3600

    /// Отметить, что изменилось с прошлого сохранения (`old` — что лежит в файле).
    mutating func stampChanges(from old: ShoppingList, now: Date = Date()) {
        let was = Dictionary(old.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        removed.merge(old.removed) { max($0, $1) }
        for index in items.indices {
            if let before = was[items[index].id] {
                items[index].stamp(from: before, now: now)
            } else if removed.removeValue(forKey: items[index].key) != nil {
                // Убранное вернули («Отменить», стало нужно больше) — это новее удаления.
                items[index].needAt = now
            }
        }
        let ids = Set(items.map(\.id)), keys = Set(items.map(\.key))
        for item in old.items where !ids.contains(item.id) && !keys.contains(item.key) { removed[item.key] = now }
        removed = removed.filter { now.timeIntervalSince($0.value) < Self.removedLifetime }
        // Цены, найденные, пока был открыт другой экран закупки, не пропадают: за них заплачено.
        shops = ShopPriceBook.merged(old.shops, shops, now: now)
        reserveAt = reservePercent == old.reservePercent ? old.reserveAt : now
    }

    /// То же самое, кроме времени последнего сохранения.
    func sameContent(as other: ShoppingList) -> Bool {
        var probe = self
        probe.updatedAt = other.updatedAt
        return probe == other
    }

    /// Слить список соавтора (`remote`) со своим: у каждой позиции — более поздняя правка, убранное позже правки уходит.
    static func merged(local: ShoppingList?, remote: ShoppingList?, now: Date = Date()) -> ShoppingList? {
        guard let local, let remote else { return local ?? remote }
        var out = local
        out.removed = local.removed.merging(remote.removed) { max($0, $1) }.filter { now.timeIntervalSince($0.value) < removedLifetime }
        if (remote.reserveAt ?? .distantPast) >= (local.reserveAt ?? .distantPast) {
            out.reservePercent = remote.reservePercent
            out.reserveAt = remote.reserveAt
        }
        var byID: [UUID: ShoppingItem] = [:], byKey: [String: ShoppingItem] = [:]
        for item in local.items {
            byID[item.id] = item
            byKey[item.key] = byKey[item.key] ?? item
        }
        var used = Set<UUID>(), renamed: [UUID: UUID] = [:]
        var items: [ShoppingItem] = []
        for theirs in remote.items {
            // По номеру, а у списков, собранных на двух телефонах порознь, — по ключу.
            guard let mine = byID[theirs.id] ?? byKey[theirs.key], used.insert(mine.id).inserted else { items.append(theirs); continue }
            if mine.id != theirs.id { renamed[mine.id] = theirs.id }
            items.append(ShoppingItem.merged(mine, theirs, reserve: out.reserve))
        }
        items += local.items.filter { !used.contains($0.id) }
        out.items = items.filter { item in
            guard let gone = out.removed[item.key] else { return true }
            return item.touchedAt > gone
        }
        let known = Set(remote.sources.map(\.key))
        out.sources = (remote.sources + local.sources.filter { !known.contains($0.key) }).filter { source in
            out.items.contains { $0.contributions[source.key] != nil }
        }
        out.dismissed = local.dismissed.merging(remote.dismissed) { max($0, $1) }
        out.shops = ShopPriceBook.merged(local.shops, remote.shops, now: now)
        out.dismissedSuggestions = remote.dismissedSuggestions + local.dismissedSuggestions.filter { !remote.dismissedSuggestions.contains($0) }
        let mine = local.requests.map { StoreRequest(date: $0.date, store: $0.store, itemIDs: $0.itemIDs.map { renamed[$0] ?? $0 }) }
        out.requests = (remote.requests + mine.filter { own in !remote.requests.contains { $0.date == own.date && $0.store == own.store } }).sorted { $0.date < $1.date }
        out.updatedAt = max(local.updatedAt, remote.updatedAt)
        return out
    }
}
