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
        static let electrical = ["кабел", "провод", "розетк", "выключател", "автомат", "=узо", "дифавтомат", "щиток", "щитк", "=щит",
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
                             "наличник", "добор", "герметик", "силикон", "декоратив", "молдинг", "натяжн", "покраск", "финишн", "потолочн"]
        static let rough = ["штукатур", "стяжк", "пескобетон", "=цпс", "цемент", "песок", "песк", "песч", "щебен", "щебн", "=гравий",
                            "бетон", "арматур", "блок", "кирпич", "газобетон", "пенобетон", "гипсокартон", "=гкл", "профил", "утеплит",
                            "минват", "минеральн", "пеноплэкс", "пенопласт", "=эппс", "маяк", "уголк", "уголок", "гидроизол", "наливн",
                            "грунт", "демпфер", "фибр", "пленк", "сетк", "манжет", "опалуб", "доск", "=брус", "бруса", "брусок", "фанер",
                            "=osb", "=осб", "профнастил", "кровл", "черепиц", "мембран", "пароизол", "ветрозащ", "=пгп", "перемычк",
                            "кладочн", "раствор", "столб", "профтруб", "=лаги", "лага", "водосток", "водосточн", "=окно", "=окна",
                            "оконн", "стеклопакет", "свай", "фундамент", "ригел", "сайдинг", "фасад"]
        static let paints = ["краск", "эмал", "=лак", "грунт", "валик", "кист", "малярн", "колер", "пропитк", "антисептик", "кювет",
                             "морилк", "олиф", "растворител", "уайт"]
        static let dryMixes = ["штукатур", "шпакл", "клей", "клея", "клеев", "смес", "пескобетон", "=цпс", "цемент", "наливн", "стяжк",
                               "гидроизол", "манжет", "демпфер", "фибр", "раствор", "=гипс", "ровнител", "кладочн"]
        static let tiles = ["плитк", "керамогранит", "мозаик", "затирк", "=свп", "клипс", "крестик", "губк", "плиточн"]
        static let flooring = ["ламинат", "подложк", "плинтус", "паркет", "линолеум", "кварцвинил", "=spc", "порож", "ковролин", "напольн"]
        static let roofing = ["кровл", "черепиц", "профнастил", "водосток", "водосточн", "конек", "конька", "сайдинг", "фасадн", "=фасад",
                              "софит", "ондулин", "битумн", "ендов", "снегозадерж"]
        static let fasteners = ["саморез", "дюбел", "гвозд", "анкер", "=болт", "болты", "шуруп", "хомут", "скотч", "серпянк", "шкурк",
                                "наждач", "мусор", "перчат", "лент", "крепеж", "укрывн"]
        static let toolsSection = ["шпател", "кельм", "=правило", "уровн", "миксер", "насадк", "диск", "сверл", "=бур", "=буры", "перфоратор",
                                   "дрел", "шуруповерт", "=нож", "рулетк", "терк", "ведр", "респиратор", "=очки", "лезви", "инструмент",
                                   "=набор", "отвертк", "молот", "=пила", "ножовк", "лобзик", "болгарк", "стремянк"]
        static let building = ["блок", "кирпич", "газобетон", "пенобетон", "гипсокартон", "=гкл", "профил", "утеплит", "минват", "минеральн",
                               "пеноплэкс", "пенопласт", "=эппс", "маяк", "уголк", "уголок", "арматур", "бетон", "песок", "песк", "песч",
                               "щебен", "щебн", "=гравий", "доск", "=брус", "бруса", "брусок", "фанер", "=osb", "=осб", "сетк", "пленк",
                               "мембран", "пароизол", "ветрозащ", "столб", "профтруб", "=лаги", "лага", "перемычк", "опалуб", "=окно",
                               "=окна", "оконн", "стеклопакет", "свай", "=пгп", "пиломатериал", "балк", "ригел"]
        /// Дизайнерское (плитка, обои): из разных комнат не складываем — у каждой своя коллекция.
        static let designSpecific = ["плитк", "керамогранит", "мозаик", "=обои", "обоев"]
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
    var norm: String? = nil
    /// Этап по группе расчёта («Штукатурка стен» → черновые).
    var stageHint: ShoppingStage? = nil

    init(name: String, quantity: Double, unit: String, packs: Int? = nil, pack: String? = nil, unitPrice: Double? = nil,
         packPrice: Double? = nil, norm: String? = nil, stageHint: ShoppingStage? = nil) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.packs = packs
        self.pack = pack
        self.unitPrice = unitPrice
        self.packPrice = packPrice
        self.norm = norm
        self.stageHint = stageHint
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
    /// Сколько из потраченного уже записано в траты объекта, ₽.
    var spentRecorded: Double
    /// Штрихкоды товара, которые привязали к позиции.
    var barcodes: [String]
    var note: String
    /// Откуда норма: «5,5 кг/м², гребёнка 10 мм».
    var norm: String?
    /// Добавлено вручную или сканером (не из расчёта).
    var custom: Bool
    var addedAt: Date
    var boughtAt: Date?

    init(id: UUID = UUID(), key: String, name: String, unit: String, quantity: Double, contributions: [String: Double] = [:],
         package: ShoppingPackage? = nil, fixedPacks: Int? = nil, packLabel: String? = nil, manualCount: Double? = nil,
         stage: ShoppingStage, section: ShoppingStoreSection, status: ShoppingStatus = .needed, boughtCount: Double = 0,
         plannedPrice: Double? = nil, actualPrice: Double? = nil, spentRecorded: Double = 0, barcodes: [String] = [],
         note: String = "", norm: String? = nil, custom: Bool = false, addedAt: Date = Date(), boughtAt: Date? = nil) {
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
        self.barcodes = barcodes
        self.note = note
        self.norm = norm
        self.custom = custom
        self.addedAt = addedAt
        self.boughtAt = boughtAt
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
                  plannedPrice: ShoppingItem.price(of: line, package: package), norm: line.norm, addedAt: now)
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
        case boughtCount, plannedPrice, actualPrice, spentRecorded, barcodes, note, norm, custom, addedAt, boughtAt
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
        self.barcodes = value(.barcodes, [String]())
        self.note = value(.note, "")
        self.norm = optional(.norm, String.self)
        self.custom = value(.custom, false)
        self.addedAt = value(.addedAt, Date())
        self.boughtAt = optional(.boughtAt, Date.self)
    }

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

    /// Сколько покупать (упаковок или единиц): вручную — как задали; иначе по расчёту с запасом `reserve` (0,05 = 5 %).
    func buyCount(reserve: Double = 0) -> Double {
        if let manualCount { return max(0, manualCount) }
        let factor = custom ? 1 : 1 + min(max(reserve, 0), 1)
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
        if let package {
            let n = Int(count.rounded())
            guard ShoppingText.isRussian else { return "\(n) × " + package.label }
            let forms = package.kind.forms
            let word = ShoppingText.plural(n, forms.one, forms.few, forms.many)
            let size = ShoppingText.number(package.size) + " " + package.unit
            return n == 1 ? "1 \(word) \(size)" : "\(n) \(word) по \(size)"
        }
        if fixedPacks != nil, let label = packLabel, !label.isEmpty {
            return "\(Int(count.rounded())) × " + ShoppingText.t(label)
        }
        return ShoppingText.quantity(count) + " " + ShoppingText.t(unit)
    }

    /// «нужно 226 кг» — когда покупаем упаковками (иначе совпадает с количеством покупки).
    var needText: String? {
        guard package != nil || fixedPacks != nil, quantity > 1e-9 else { return nil }
        return ShoppingText.t("нужно") + " " + ShoppingText.quantity(quantity) + " " + ShoppingText.t(unit)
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

    /// Ещё не записано в траты объекта.
    var unrecordedSpend: Double { max(0, spent - spentRecorded) }
}

// MARK: - Группы и итоги

enum ShoppingGrouping: String, CaseIterable, Identifiable, Sendable {
    case stage, section
    var id: String { rawValue }
    var title: String { self == .stage ? "По этапам" : "По отделам" }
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
    /// Товар знаком по прошлым покупкам, но в этом списке его нет.
    case known(code: String, entry: ShoppingBarcodeMemory.Entry)
    /// Новый код — спросить, что это.
    case unknown(String)
}

// MARK: - Список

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

    init(projectKey: String, title: String, items: [ShoppingItem] = [], reservePercent: Double = 0, now: Date = Date()) {
        self.projectKey = projectKey
        self.title = title
        self.items = items
        self.reservePercent = reservePercent
        self.sources = []
        self.reminder = nil
        self.dismissedSuggestions = []
        self.updatedAt = now
    }

    private enum CodingKeys: String, CodingKey {
        case projectKey, title, items, reservePercent, sources, reminder, dismissedSuggestions, updatedAt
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
    @discardableResult
    mutating func merge(_ lines: [ShoppingSourceLine], from source: ShoppingImportSource, now: Date = Date()) -> ShoppingMergeReport {
        var report = ShoppingMergeReport()
        // 1. Одинаковое внутри источника — вместе (клей для пола и для стен — одна строка).
        var order: [String] = []
        var bucket: [String: ShoppingSourceLine] = [:]
        for raw in lines {
            guard let line = ShoppingImport.cleaned(raw) else { continue }
            let key = ShoppingClassifier.matchKey(name: line.name, unit: line.unit, source: source.key)
            if var existing = bucket[key] {
                existing.quantity += line.quantity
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
                if item.plannedPrice == nil { item.plannedPrice = ShoppingItem.price(of: line, package: item.package) }
                if item.norm == nil { item.norm = line.norm }
                // Купили раньше, а теперь нужно больше — снова «нужно»: строка покажет «докупить».
                if item.status == .bought && item.buyCount(reserve: reserve) > item.boughtCount + 1e-9 { item.status = .needed }
                if before == nil || abs((before ?? 0) - line.quantity) > 1e-9 { report.updated += 1 }
                items[index] = item
            } else {
                items.append(ShoppingItem(line: line, key: key, source: source, now: now))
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
                item.manualCount = item.buyCount(reserve: reserve) + count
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

    mutating func remove(_ id: UUID, now: Date = Date()) {
        items.removeAll { $0.id == id }
        sources.removeAll { s in !items.contains { $0.contributions[s.key] != nil } }
        updatedAt = now
    }

    /// Убрать купленное из списка (траты, записанные в бюджет, остаются в бюджете).
    mutating func removeBought(now: Date = Date()) {
        items.removeAll { $0.status == .bought }
        sources.removeAll { s in !items.contains { $0.contributions[s.key] != nil } }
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
            }
        }
        item.status = status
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

    /// «Оплатил»: всё из корзины — куплено. Возвращает купленные позиции.
    @discardableResult
    mutating func checkoutCart(now: Date = Date()) -> [UUID] {
        let ids = items.filter { $0.status == .inCart }.map(\.id)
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
        }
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

    /// Траты записаны в бюджет: больше их не предлагаем.
    mutating func markSpendRecorded(_ ids: [UUID], now: Date = Date()) {
        for index in items.indices where ids.contains(items[index].id) { items[index].spentRecorded = items[index].spent }
        updatedAt = now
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
        if items[found].plannedPrice == nil, let price = entry?.lastPrice { items[found].plannedPrice = price }
        setStatus(.inCart, of: items[found].id, now: now)
        return .matched(items[found].id, alreadyBought: false)
    }

    /// Привязать новый код к позиции и запомнить товар: следующий скан отметит его сам.
    mutating func link(code raw: String, to id: UUID, memory: inout ShoppingBarcodeMemory, now: Date = Date()) {
        guard let code = ShoppingBarcode.normalize(raw), let index = items.firstIndex(where: { $0.id == id }) else { return }
        if !items[index].barcodes.contains(code) { items[index].barcodes.append(code) }
        memory.remember(code, item: items[index], now: now)
        if items[index].status != .bought { setStatus(.inCart, of: id, now: now) }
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
        let head = ShoppingText.t("Список покупок")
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
        }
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
                                              norm: line.norm.isEmpty ? nil : line.norm, stageHint: hint))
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

    func save(_ list: ShoppingList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(list).write(to: url(for: list.projectKey), options: .atomic)
    }

    func delete(_ projectKey: String) {
        try? FileManager.default.removeItem(at: url(for: projectKey))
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

    /// Для этапа «Закупка» на экране объекта: сколько куплено из скольких (nil — списка ещё нет).
    func progress(_ projectKey: String) -> (bought: Int, total: Int)? {
        guard let list = load(projectKey), !list.items.isEmpty else { return nil }
        let totals = list.totals()
        return (totals.bought, totals.items)
    }
}
