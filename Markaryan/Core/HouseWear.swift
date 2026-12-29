import Foundation

// MARK: - «Одежда» дома: сколько стоит фасад и сколько лет его не трогать
//
// Цена — ориентир: материал и работа за квадратный метр по Москве (те же, что в «Смете дома»), умноженные на поправку города.
// Без утепления и лесов: их считает смета. Площадь — стены без окон и дверей. Чистый Foundation (Tests/House).

struct HouseWear: Identifiable, Hashable {
    let id: String
    /// Материал с крепежом и работа, ₽ за м² по Москве.
    let material: Double
    let labor: Double
    /// Русский ключ: «Красить раз в 5 лет».
    let care: String

    /// Поправки города: работы и материалы.
    struct Place: Equatable {
        var labor = 1.0
        var materials = 1.0
    }

    func perMeter(_ place: Place = Place()) -> Double { material * place.materials + labor * place.labor }

    /// Цена за дом, округлённая до тысяч: точнее без замера и договора не бывает.
    func price(area: Double, _ place: Place = Place()) -> Double { Self.rounded(perMeter(place) * area) }

    static func rounded(_ value: Double) -> Double {
        let step: Double = value < 100_000 ? 1_000 : value < 1_000_000 ? 5_000 : 10_000
        return (value / step).rounded() * step
    }

    static let all: [HouseWear] = [
        // «Фасад дома» (FacadeLook.house).
        HouseWear(id: "plaster", material: 830, labor: 1_450, care: "Красить раз в 8 лет"),
        HouseWear(id: "brick", material: 2_760, labor: 2_400, care: "Не трогать 50 лет"),
        HouseWear(id: "wood", material: 2_800, labor: 1_300, care: "Красить раз в 5 лет"),
        // Обожжённая доска — только в живой студии.
        HouseWear(id: "wood-dark", material: 3_500, labor: 1_300, care: "Красить раз в 7 лет"),
        HouseWear(id: "mix", material: 1_320, labor: 1_410, care: "Дерево красить раз в 5 лет"),
        HouseWear(id: "stone", material: 1_900, labor: 1_850, care: "Камень не трогать 50 лет"),
        HouseWear(id: "barn", material: 2_250, labor: 1_550, care: "Металл не трогать 25 лет"),
        HouseWear(id: "scandi", material: 1_950, labor: 1_750, care: "Красить раз в 7 лет"),
        HouseWear(id: "classic", material: 1_250, labor: 1_900, care: "Красить раз в 8 лет"),
        // Макет дома (TwinFacade).
        HouseWear(id: "twin-siding", material: 880, labor: 950, care: "Не трогать 20 лет"),
        HouseWear(id: "twin-plaster", material: 830, labor: 1_450, care: "Красить раз в 8 лет"),
        HouseWear(id: "twin-brick", material: 2_600, labor: 2_300, care: "Не трогать 50 лет"),
        HouseWear(id: "twin-blockhouse", material: 1_450, labor: 1_200, care: "Красить раз в 5 лет")
    ]

    static func of(_ id: String) -> HouseWear? { all.first { $0.id == id } }
    static func of(_ facade: TwinFacade) -> HouseWear? { of("twin-" + facade.rawValue) }
}

// MARK: - Двор: что добавить к дому и во что это обойдётся

/// Терраса, сад, стоянка, забор: обычный размер, цена с работой и одна строка о нём.
struct YardAddition: Identifiable, Hashable {
    let id: String
    /// Сколько: м² настила, м забора, соток сада.
    let amount: Double
    /// Русский ключ единицы: «м²», «м».
    let unit: String
    /// ₽ за единицу с материалом и работой по Москве.
    let price: Double

    func cost(_ place: HouseWear.Place = HouseWear.Place()) -> Double {
        // Во дворе работа и материал — примерно пополам.
        HouseWear.rounded(price * amount * (place.labor + place.materials) / 2)
    }

    /// `fence` — длина забора участка, если границы известны.
    static func list(fence: Double? = nil) -> [YardAddition] {
        [
            YardAddition(id: "terrace", amount: 24, unit: "м²", price: 11_900),
            YardAddition(id: "garden", amount: 60, unit: "м²", price: 2_450),
            YardAddition(id: "parking", amount: 18, unit: "м²", price: 20_500),
            YardAddition(id: "fence", amount: fence.map { max(5, ($0).rounded()) } ?? 30, unit: "м", price: 5_700),
            YardAddition(id: "lawn", amount: 100, unit: "м²", price: 1_300),
            YardAddition(id: "pines", amount: 60, unit: "м²", price: 2_900)
        ]
    }

    static func of(_ id: String, fence: Double? = nil) -> YardAddition? { list(fence: fence).first { $0.id == id } }
}

// MARK: - Список покупок по дому: ориентир цены на каждую строку

/// Цена строки списка материалов без поиска в магазинах — «примерно», по Москве с поправкой города.
enum TakeoffPrice {
    /// Начало названия → цена за единицу строки. Чего нет в таблице — без цены.
    private static let table: [(name: String, price: Double)] = [
        ("Металлочерепица", 680), ("Профнастил С8", 1_150), ("Профнастил", 560), ("Фальцевая кровля", 1_100),
        ("Саморезы кровельные", 950), ("Обрешётка", 38), ("Контробрешётка", 34),
        ("Гибкая черепица", 1_950), ("ОСП‑3", 1_250), ("Подкладочный ковёр", 3_400), ("Коньково‑карнизная", 3_900),
        ("Мембрана гидроветрозащитная", 3_300), ("Ветрозащитная мембрана", 3_100),
        ("Коньковая планка", 780), ("Уплотнитель конька", 95), ("Карнизная планка", 520), ("Торцевая (ветровая) планка", 560),
        ("Ендова", 890), ("Заглушка конька", 290),
        ("Желоб 3 м", 1_250), ("Кронштейн желоба", 210), ("Воронка", 620), ("Труба водосточная", 1_350), ("Колено трубы", 390),
        ("Хомут трубы", 190), ("Заглушка желоба", 180), ("Снегозадержатель", 2_900), ("Софиты", 650),
        ("Сайдинг", 340), ("Стартовая планка", 210), ("Наружный угол", 640), ("Внутренний угол", 560), ("J‑профиль", 330), ("Финишная планка", 230), ("Брус 50×50", 42),
        ("Утеплитель фасадный", 1_560), ("Клей для утеплителя", 520), ("Базовый армирующий", 560), ("Сетка фасадная", 2_600), ("Дюбель тарельчатый", 13),
        ("Декоративная штукатурка", 980), ("Фасадная краска", 3_800), ("Уголок с сеткой", 95),
        ("Кирпич облицовочный", 46), ("Кладочный раствор", 6_800), ("Гибкие связи", 25),
        ("Блок‑хаус", 1_250), ("Антисептик", 5_200), ("Отливы оконные", 620),
        ("Цокольные панели", 1_150), ("Бетон отмостки", 5_900), ("Щебень", 2_300), ("Профилированная мембрана", 190), ("Подсыпка ПГС", 1_100),
        ("Столб 60×60", 1_350), ("Лага 40×20", 620), ("Ворота и калитка", 68_000)
    ]

    /// Листы кровли даны и штуками, и площадью: в деньгах — только площадь к закупке, иначе одно и то же посчитали бы дважды.
    static func isSheets(_ line: TakeoffLine) -> Bool { line.name.contains(": листы") }

    /// Строка, которую не покупают: площадь и примечание.
    static func isNote(_ line: TakeoffLine) -> Bool {
        line.unit.isEmpty || line.name.hasPrefix("Площадь") || line.name.hasPrefix("Стены без") || line.name.hasPrefix("Земляные работы")
            || line.name.hasPrefix("Отмостка")
    }

    static func unitPrice(_ line: TakeoffLine) -> Double? {
        guard !isNote(line), !isSheets(line) else { return nil }
        return table.first { line.name.hasPrefix($0.name) }?.price
    }

    /// Ориентир за список и сколько строк в него не вошло.
    static func total(_ lines: [TakeoffLine], materials: Double = 1) -> (sum: Double, unknown: Int) {
        var sum = 0.0, unknown = 0
        for line in lines where !isNote(line) && !isSheets(line) {
            if let price = unitPrice(line) { sum += price * line.quantity * materials } else { unknown += 1 }
        }
        return (HouseWear.rounded(sum), unknown)
    }

    /// Что уйдёт в список покупок: штучные листы — своей строкой с длиной, их же площадь «к закупке» — нет.
    static func shopping(_ lines: [TakeoffLine]) -> [TakeoffLine] {
        let sheets = lines.contains(where: isSheets)
        return lines.filter { line in !isNote(line) && !(sheets && line.name.hasSuffix(": всего")) }
    }

    /// Цена строки списка покупок: у листов — их доля площади к закупке.
    static func shoppingPrice(_ line: TakeoffLine, in all: [TakeoffLine]) -> Double? {
        guard isSheets(line) else { return unitPrice(line) }
        guard line.quantity > 0, let whole = all.first(where: { $0.name.hasSuffix(": всего") }), let price = unitPrice(whole) else { return nil }
        return (price * whole.quantity / line.quantity).rounded()
    }
}

// MARK: - Что показать: крыша, стены, всё

enum TakeoffPart: String, CaseIterable, Identifiable {
    case roof, walls, all
    var id: String { rawValue }
    /// Русский ключ.
    var title: String {
        switch self {
        case .roof: return "Крыша"
        case .walls: return "Фасад"
        case .all: return "Всё"
        }
    }

    func includes(_ line: TakeoffLine) -> Bool {
        switch self {
        case .roof: return line.section == "Кровля" || line.section == "Водосток и снег"
        case .walls: return line.section == "Фасад"
        case .all: return true
        }
    }

    /// Откуда строки в списке покупок: у крыши, фасада и остального свои места. Сначала «Крыша», потом «Всё» — кровля заменится, а
    /// не удвоится.
    static func sources(_ lines: [TakeoffLine]) -> [(key: String, title: String, lines: [TakeoffLine])] {
        let rest = lines.filter { !roof.includes($0) && !walls.includes($0) }
        return [("house-roof", roof.title, lines.filter(roof.includes)), ("house-walls", walls.title, lines.filter(walls.includes)), ("house-rest", "Дом снаружи", rest)]
            .filter { !$0.lines.isEmpty }
    }
}
