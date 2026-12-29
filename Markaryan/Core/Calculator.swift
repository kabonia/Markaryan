import Foundation

struct FieldSpec: Identifiable {
    let id: String
    let title: String
    let unit: String
    let initial: String
    var allowsZero = false
}

enum CalculationCategory: String, CaseIterable, Identifiable {
    case foundation, walls, roof, finishing, outdoor
    var id: String { rawValue }
    var title: String {
        switch self {
        case .foundation: return "Фундамент и бетон"
        case .walls: return "Стены и каркас"
        case .roof: return "Кровля и утепление"
        case .finishing: return "Отделка"
        case .outdoor: return "Участок"
        }
    }
}

enum CalculationKind: String, CaseIterable, Codable, Identifiable {
    case slab, strip, piles, concreteMix, rebar, masonry, drywall, roof, insulation, screed, plaster, paint, tiles, fence
    /// Квартира: обои, ламинат, плинтус, гидроизоляция, наливной пол, откосы, электроточки, грунтовка.
    case wallpaper, laminate, skirting, waterproofing, selfLeveling, slopes, electricPoints, primer
    /// Арочный навес или свод: покрытие по дуге, листы гнутся поперёк (поликарбонат, профлист).
    case archRoof
    var id: String { rawValue }
    var category: CalculationCategory {
        switch self {
        case .slab, .strip, .piles, .concreteMix, .rebar: return .foundation
        case .masonry, .drywall: return .walls
        case .roof, .insulation, .archRoof: return .roof
        case .screed, .plaster, .paint, .tiles: return .finishing
        case .wallpaper, .laminate, .skirting, .waterproofing, .selfLeveling, .slopes, .electricPoints, .primer: return .finishing
        case .fence: return .outdoor
        }
    }
    var title: String {
        switch self {
        case .slab: return "Фундаментная плита"
        case .strip: return "Ленточный фундамент"
        case .piles: return "Бетонные сваи"
        case .masonry: return "Кладка блоков"
        case .screed: return "Стяжка пола"
        case .plaster: return "Штукатурка"
        case .paint: return "Покраска"
        case .tiles: return "Плитка"
        case .rebar: return "Арматура"
        case .roof: return "Двускатная кровля"
        case .concreteMix: return "Бетон своими руками"
        case .drywall: return "Гипсокартон"
        case .insulation: return "Утеплитель"
        case .fence: return "Забор из профнастила"
        case .wallpaper: return "Обои"
        case .laminate: return "Ламинат"
        case .skirting: return "Плинтус"
        case .waterproofing: return "Гидроизоляция"
        case .selfLeveling: return "Наливной пол"
        case .slopes: return "Откосы"
        case .electricPoints: return "Электроточки"
        case .primer: return "Грунтовка"
        case .archRoof: return "Навес и свод по дуге"
        }
    }
    var icon: String {
        switch self {
        case .slab, .strip: return "square.3.layers.3d"
        case .piles: return "cylinder.split.1x2"
        case .masonry: return "square.grid.3x3"
        case .screed: return "square.stack.3d.down.right"
        case .plaster: return "rectangle.fill"
        case .paint: return "paintbrush.pointed"
        case .tiles: return "square.grid.2x2"
        case .rebar: return "line.3.horizontal"
        case .roof: return "house"
        case .concreteMix: return "drop.halffull"
        case .drywall: return "rectangle.split.3x1"
        case .insulation: return "thermometer.snowflake"
        case .fence: return "rectangle.split.3x3"
        case .wallpaper: return "rectangle.stack"
        case .laminate: return "rectangle.grid.1x2"
        case .skirting: return "ruler"
        case .waterproofing: return "drop.triangle"
        case .selfLeveling: return "water.waves"
        case .slopes: return "window.vertical.closed"
        case .electricPoints: return "powerplug"
        case .primer: return "paintbrush"
        case .archRoof: return "rainbow"
        }
    }
    var summary: String {
        switch self {
        case .slab, .strip: return "Объём бетона · опалубка · стоимость"
        case .piles: return "Объём бетона · запас · стоимость"
        case .masonry: return "Блоки · кубометры · клей или раствор"
        case .screed, .plaster: return "Толщина · расход · мешки смеси"
        case .paint: return "Слои · расход · упаковки"
        case .tiles: return "Упаковки · плиточный клей"
        case .rebar: return "Масса · прутки к покупке"
        case .roof: return "Площадь покрытия · конёк"
        case .concreteMix: return "Цемент · песок · щебень · вода на замес"
        case .drywall: return "Листы · слои · саморезы"
        case .insulation: return "Объём · толщина · упаковки"
        case .fence: return "Листы · столбы · лаги · бетон"
        case .wallpaper: return "Полосы · раппорт · рулоны"
        case .laminate: return "Упаковки · подложка · плинтус"
        case .skirting: return "Планки · углы · соединители"
        case .waterproofing: return "Мастика · слои · лента"
        case .selfLeveling: return "Толщина · расход · мешки"
        case .slopes: return "Панели · профили · погонные метры"
        case .electricPoints: return "Точки · кабель · подрозетники"
        case .primer: return "Слои · расход · канистры"
        case .archRoof: return "Площадь по дуге · листы · торцы"
        }
    }
    var priceUnit: String {
        switch self {
        case .slab, .strip, .piles: return "₽/м³"
        case .masonry: return "₽/блок"
        case .screed, .plaster: return "₽/мешок"
        case .paint: return "₽/банка"
        case .tiles: return "₽/упаковка"
        case .rebar: return "₽/кг"
        case .roof: return "₽/м²"
        case .concreteMix: return "₽/мешок цемента"
        case .drywall, .fence: return "₽/лист"
        case .insulation: return "₽/упаковка"
        case .wallpaper: return "₽/рулон"
        case .laminate: return "₽/упаковка"
        case .skirting: return "₽/планка"
        case .waterproofing: return "₽/ведро"
        case .selfLeveling: return "₽/мешок"
        case .slopes: return "₽/панель"
        case .electricPoints: return "₽/м кабеля"
        case .primer: return "₽/канистра"
        case .archRoof: return "₽/лист"
        }
    }
    /// Единица цены работы: за м², м³, пог. м, точку или тонну.
    var laborUnit: String {
        switch self {
        case .slab, .strip, .piles, .concreteMix: return "₽/м³"
        case .rebar: return "₽/т"
        case .fence, .skirting, .slopes: return "₽/пог. м"
        case .electricPoints: return "₽/точку"
        case .masonry, .drywall, .roof, .archRoof, .insulation, .screed, .plaster, .paint, .tiles, .wallpaper, .laminate, .waterproofing, .selfLeveling, .primer: return "₽/м²"
        }
    }
    /// Код работы в прайсе работ (WorksPriceBook в StudioPriceBook.swift): по нему поле «Цена работы» заполняется
    /// ориентиром × регион или вашей ценой. nil — в прайсе такой работы нет, цену вводят сами.
    var laborCode: String? {
        switch self {
        case .screed: return "rough.screed.semidry"
        case .plaster: return "rough.plaster.gypsum"
        case .paint: return "finish.paint"
        case .tiles: return "finish.tile.floor"
        case .drywall: return "rough.gkl.sheathing"
        case .wallpaper: return "finish.wallpaper"
        case .laminate: return "finish.laminate"
        case .skirting: return "finish.skirting"
        case .waterproofing: return "rough.waterproofing"
        case .selfLeveling: return "rough.selfLeveling"
        case .slopes: return "win.slopes"
        case .electricPoints: return "el.point"
        case .primer: return "rough.primer"
        case .slab, .strip, .piles, .concreteMix, .rebar, .masonry, .roof, .archRoof, .insulation, .fence: return nil
        }
    }
    /// Запас по умолчанию, %: обои считаются целыми полосами, ламинат 7 %, плинтус 5 %, остальное 10 %.
    var defaultReserve: String {
        switch self {
        case .wallpaper: return "0"
        case .laminate: return "7"
        case .skirting, .selfLeveling: return "5"
        default: return "10"
        }
    }
    var note: String {
        switch self {
        case .slab: return "Прямоугольная плита постоянной толщины, без рёбер. Опалубка — торцы по периметру. Толщину и армирование задаёт проектировщик. Для заводского бетона обычно хватает запаса 3–5%."
        case .strip: return "Суммарная длина лент измеряется по осевым линиям, пересечения не должны учитываться дважды. Сечение постоянное; без ступеней и уширений. Опалубка — две боковые стороны на всю высоту."
        case .piles: return "Цилиндрические сваи одинакового диаметра без уширений. Ростверк рассчитывается отдельно."
        case .masonry: return "Кладка в один блок по толщине стены. Количество — по лицевой площади с учётом швов; без армопоясов и перемычек. Шов до 5 мм — клей (1,5 кг на 1 м² × 1 мм шва, ≈25–30 кг на 1 м³ газобетона), толще — цементно-песчаный раствор (1,8 кг)."
        case .screed, .plaster: return "Введите расход с упаковки вашей смеси на 1 м² при толщине 1 мм. Значение по умолчанию — пример, а не характеристика выбранного материала."
        case .paint: return "Введите расход краски на один слой с упаковки. Впитываемость основания может изменить фактический расход."
        case .tiles: return "Расчёт по площади, без раскладки. Для диагональной укладки и сложного рисунка увеличьте запас до 15%. Расход клея — с мешка: обычно 3–4 кг/м² при зубе 6 мм, 5–6 кг/м² при зубе 8–10 мм, 7–8 кг/м² для крупного формата."
        case .rebar: return "Теоретическая масса стержня (сталь 7850 кг/м³, совпадает с ГОСТ: Ø12 — 0,888 кг/м). Прутки к покупке считаются раскроем: сколько целых отрезков выходит из одного прутка; длинные стержни — со стыками. Нахлёсты включайте в длину стержня или в запас. Базы режут пруток 11,7 м пополам — по 5,85 м."
        case .roof: return "Симметричная двускатная крыша над прямоугольным планом. Свес вводится как горизонтальная проекция с каждой стороны. Без ендов, труб и окон. Нахлёсты листов закладывайте в запас: металлочерепица и профлист 10–15%, мягкая черепица 5–10%."
        case .concreteMix: return "Пропорции по массе; по умолчанию — ориентир М200 на цементе М400 (1 : 2,8 : 4,8, В/Ц 0,6). Расход цемента на 1 м³ считается из пропорций методом абсолютных объёмов (цемент 3100, песок и щебень 2650 кг/м³, воздух 2%), поэтому смесь всегда даёт ровно заданный объём. Песок и щебень — сухие; влажный песок тяжелее, воду тогда уменьшают. Для несущих конструкций — заводской бетон."
        case .drywall: return "Расчёт листов по площади обшивки с учётом слоёв. Каркас, подвесы и шпаклёвка считаются отдельно."
        case .insulation: return "Объём утеплителя по площади и толщине. Объём упаковки указан на этикетке (например, 0,288 м³ = 8 плит 1200 × 600 × 50 мм)."
        case .fence: return "Прямой забор без ворот и калиток. Длина столба = высота забора + заглубление (0,8–1,2 м, ниже глубины промерзания). Диаметр лунки 0 — столбы забиваются без бетона. Саморезы — ориентир: 6 на лист на каждый ряд лаг."
        case .wallpaper: return "Полоса — высота стены и 5 см на обрезку, с рисунком — до целого раппорта. Из рулона выходит целое число полос, остаток идёт на места над дверями и у окон. Обои одной партии — возьмите рулон про запас."
        case .laminate: return "Упаковки — по площади с запасом на подрезку (7 % прямая укладка, 10–15 % по диагонали). Подложка — с нахлёстом 5 %. Плинтус — по периметру без дверей, планками по 2,5 м."
        case .skirting: return "Периметр без дверных проёмов, планками целиком. Углы и соединители — для пластикового плинтуса; деревянный и МДФ запиливают под 45°."
        case .waterproofing: return "Обмазочная гидроизоляция: пол, заход на стены 20 см (в душевой зоне — на высоту 2 м), 2 слоя. Расход — с ведра, обычно 1,0–1,5 кг/м² на слой. Лента — во все примыкания пола к стенам."
        case .selfLeveling: return "Расход с мешка вашей смеси на 1 м² при толщине 1 мм: обычно 1,5–1,8 кг. Тонкие финишные смеси — от 2–3 мм, толстые базовые — до 50–100 мм."
        case .slopes: return "Откосы из сэндвич‑панели ПВХ: две стороны и верх каждого окна. Панель 3 × 1,5 м, стартовый и F‑профиль — по 3 м. Штукатурные откосы считают по погонным метрам без панелей."
        case .electricPoints: return "Точка — розетка, выключатель или вывод под светильник: штроба, кабель от распределительной коробки или щита, подрозетник и механизм. Кабеля на точку — 6–9 м в квартире. Отдельные линии на плиту и бойлер считайте отдельно."
        case .archRoof: return "Свод — дуга окружности по пролёту и подъёму (полукруг — подъём равен половине пролёта). Листы кладут поперёк и гнут по дуге: из листа выходит целое число полос длиной в дугу, длинная дуга — со стыком. Полезная ширина — ширина листа минус нахлёст (сотовый поликарбонат 2,1 м — около 2,05 м). Торцы — два сегмента под дугой. Минимальный радиус гиба смотрите у производителя: для поликарбоната 8 мм — около 1,4 м."
        case .primer: return "Расход с канистры: 0,1–0,2 л/м² на слой, по впитывающему основанию — больше. Перед штукатуркой, шпаклёвкой, покраской и плиткой — по слою."
        }
    }
    var fields: [FieldSpec] {
        func f(_ id: String, _ title: String, _ unit: String, _ initial: String, _ zero: Bool = false) -> FieldSpec {
            FieldSpec(id: id, title: title, unit: unit, initial: initial, allowsZero: zero)
        }
        var result: [FieldSpec]
        switch self {
        case .slab: result = [f("length", "Длина", "м", "10"), f("width", "Ширина", "м", "8"), f("thickness", "Толщина", "мм", "250")]
        case .strip: result = [f("length", "Общая длина лент", "м", "40"), f("width", "Ширина ленты", "мм", "400"), f("height", "Полная высота ленты", "мм", "1200")]
        case .piles: result = [f("diameter", "Диаметр", "мм", "300"), f("height", "Длина сваи", "м", "3"), f("count", "Количество свай", "шт.", "12")]
        case .masonry: result = [f("length", "Общая длина стен", "м", "40"), f("height", "Высота стен", "м", "3"), f("openings", "Площадь проёмов", "м²", "18", true), f("blockLength", "Длина блока", "мм", "600"), f("blockHeight", "Высота блока", "мм", "200"), f("blockWidth", "Толщина блока (стены)", "мм", "300"), f("joint", "Толщина шва", "мм", "3", true)]
        case .screed: result = [f("area", "Площадь пола", "м²", "50"), f("thickness", "Толщина слоя", "мм", "50"), f("consumption", "Расход на 1 м² × 1 мм", "кг", "2"), f("package", "Масса мешка", "кг", "25")]
        case .plaster: result = [f("area", "Площадь стен", "м²", "100"), f("openings", "Площадь проёмов", "м²", "15", true), f("thickness", "Средняя толщина", "мм", "10"), f("consumption", "Расход на 1 м² × 1 мм", "кг", "0,85"), f("package", "Масса мешка", "кг", "30")]
        case .paint: result = [f("area", "Площадь поверхности", "м²", "100"), f("openings", "Площадь проёмов", "м²", "15", true), f("layers", "Количество слоёв", "шт.", "2"), f("consumption", "Расход на 1 м² на слой", "л", "0,15"), f("package", "Объём банки", "л", "10")]
        case .tiles: result = [f("area", "Площадь укладки", "м²", "25"), f("package", "Площадь в упаковке", "м²", "1,44"), f("glue", "Расход плиточного клея", "кг/м²", "5", true), f("glueBag", "Масса мешка клея", "кг", "25")]
        case .rebar: result = [f("diameter", "Диаметр стержня", "мм", "12"), f("length", "Длина одного стержня", "м", "5,85"), f("count", "Количество стержней", "шт.", "20"), f("stock", "Длина прутка при покупке", "м", "11,7")]
        case .roof: result = [f("length", "Длина дома", "м", "12"), f("width", "Ширина дома", "м", "8"), f("overhang", "Свес с каждой стороны", "м", "0,5", true), f("angle", "Угол ската", "°", "30")]
        case .concreteMix: result = [f("volume", "Объём бетона", "м³", "5"), f("sand", "Песок, частей на 1 часть цемента", "ч.", "2,8"), f("gravel", "Щебень, частей на 1 часть цемента", "ч.", "4,8"), f("water", "Водоцементное отношение", "В/Ц", "0,6"), f("package", "Масса мешка цемента", "кг", "50")]
        case .drywall: result = [f("area", "Площадь обшивки", "м²", "40"), f("openings", "Площадь проёмов", "м²", "4", true), f("layers", "Слоёв гипсокартона", "шт.", "1"), f("sheetLength", "Длина листа", "м", "2,5"), f("sheetWidth", "Ширина листа", "м", "1,2"), f("screws", "Саморезов на лист", "шт.", "30", true)]
        case .insulation: result = [f("area", "Площадь утепления", "м²", "100"), f("thickness", "Толщина слоя", "мм", "100"), f("package", "Объём упаковки", "м³", "0,288")]
        case .fence: result = [f("length", "Длина забора", "м", "30"), f("height", "Высота забора", "м", "2"), f("sheetWidth", "Полезная ширина листа", "м", "1,15"), f("postStep", "Шаг столбов", "м", "2,5"), f("rails", "Рядов лаг", "шт.", "2"), f("postDepth", "Заглубление столба", "м", "1"), f("hole", "Диаметр лунки под бетон", "мм", "200", true)]
        case .wallpaper: result = [f("perimeter", "Периметр комнаты", "м", "16"), f("height", "Высота стен", "м", "2,7"), f("openings", "Ширина дверей и окон", "м", "2,5", true), f("rollWidth", "Ширина рулона", "м", "1,06"), f("rollLength", "Длина рулона", "м", "10,05"), f("rapport", "Раппорт рисунка", "см", "0", true)]
        case .laminate: result = [f("area", "Площадь пола", "м²", "20"), f("package", "Площадь в упаковке", "м²", "2"), f("underlay", "Подложка в рулоне (0 — без подложки)", "м²", "10", true), f("perimeter", "Периметр для плинтуса (0 — без плинтуса)", "м", "18", true), f("doors", "Ширина дверных проёмов", "м", "0,9", true)]
        case .skirting: result = [f("perimeter", "Периметр комнаты", "м", "18"), f("doors", "Ширина дверных проёмов", "м", "0,9", true), f("plank", "Длина планки", "м", "2,5"), f("corners", "Углов (внутренних и внешних)", "шт.", "4", true)]
        case .waterproofing: result = [f("area", "Площадь пола", "м²", "4"), f("perimeter", "Периметр пола", "м", "8"), f("upturn", "Заход на стены", "м", "0,2", true), f("shower", "Душевая зона на стенах", "м²", "0", true), f("coats", "Количество слоёв", "шт.", "2"), f("consumption", "Расход на 1 м² на слой", "кг", "1,2"), f("package", "Масса ведра", "кг", "15")]
        case .selfLeveling: result = [f("area", "Площадь пола", "м²", "20"), f("thickness", "Толщина слоя", "мм", "10"), f("consumption", "Расход на 1 м² × 1 мм", "кг", "1,6"), f("package", "Масса мешка", "кг", "25")]
        case .slopes: result = [f("width", "Ширина окна", "м", "1,3"), f("height", "Высота окна", "м", "1,4"), f("count", "Количество окон", "шт.", "3"), f("depth", "Глубина откоса", "мм", "250")]
        case .electricPoints: result = [f("sockets", "Розеток", "шт.", "12", true), f("switches", "Выключателей", "шт.", "4", true), f("lights", "Выводов под светильники", "шт.", "6", true), f("cable", "Кабеля на точку", "м", "7")]
        case .primer: result = [f("area", "Площадь грунтования", "м²", "50"), f("coats", "Количество слоёв", "шт.", "1"), f("consumption", "Расход на 1 м² на слой", "л", "0,15"), f("package", "Объём канистры", "л", "10")]
        case .archRoof: result = [f("span", "Пролёт (ширина по низу)", "м", "4"), f("rise", "Подъём дуги", "м", "1"), f("length", "Длина навеса", "м", "6"), f("sheetWidth", "Полезная ширина листа", "м", "2,05"), f("sheetLength", "Длина листа", "м", "6")]
        }
        result.append(f("reserve", "Запас материала", "%", defaultReserve, true))
        result.append(f("price", "Цена материала (необязательно)", priceUnit, "", true))
        result.append(f("labor", "Цена работы (необязательно)", laborUnit, "", true))
        return result
    }
}

/// Обои полосами — один счёт на калькулятор и материалы комнаты.
struct WallpaperCount: Equatable {
    /// Полоса с обрезкой, м.
    let stripLength: Double
    let strips: Int
    let perRoll: Int
    let rolls: Int
    /// Рулона хватает хотя бы на одну полосу.
    let fits: Bool

    /// `walls` — ширина стен без дверей и окон, `openings` — ширина самих дверей и окон, м.
    init(walls: Double, openings: Double, height: Double, rapportCm: Double = 0, rollWidth: Double = 1.06, rollLength: Double = 10.05, reserve: Double = 1) {
        let cut = height + 0.05, rapport = max(0, rapportCm) / 100
        stripLength = rapport > 0 ? ((cut / rapport) - 1e-9).rounded(.up) * rapport : cut
        let whole = Int((rollLength / stripLength + 1e-9).rounded(.down))
        fits = whole >= 1
        perRoll = max(1, whole)
        var count = Int((max(0, walls) / rollWidth * reserve - 1e-9).rounded(.up))
        // Над дверью, над и под окном нужны куски до 1,1 м: из короткого остатка рулона их не выкроить.
        if count > 0, rollLength - Double(perRoll) * stripLength < 1.1 { count += Int((max(0, openings) / rollWidth / 2 - 1e-9).rounded(.up)) }
        strips = count
        rolls = Int((Double(count) / Double(perRoll) - 1e-9).rounded(.up))
    }
}

struct ResultLine: Codable, Identifiable {
    var id: String { label }
    let label: String
    let value: Double
    let unit: String
    var formatted: String { "\(CalculationEngine.format(value)) \(unit)" }
}
struct CalculationResult: Codable {
    let lines: [ResultLine]
    let formula: String
    /// Материалы по введённой цене; nil — цены нет.
    let cost: Double?
    /// Работа по введённой цене работы (`labor` × объём работ); nil — цены работы нет. Старые расчёты читаются без неё.
    var labor: Double? = nil
    /// Объём работ, за который берётся цена работы (м², м³, пог. м, точки, т), и его единица.
    var workQuantity: Double? = nil
    var workUnit: String? = nil
    /// Материалы и работа вместе; nil — нет ни одной цены.
    var total: Double? { cost == nil && labor == nil ? nil : (cost ?? 0) + (labor ?? 0) }
}
struct CalculationFailure: Error, LocalizedError {
    let message: String
    /// Название поля, если ошибка о нём: в тексте на его месте «%@» — так строку можно перевести.
    var field: String? = nil
    var errorDescription: String? { text { $0 } }
    /// Текст на языке приложения: `translate` — перевод по каталогу.
    func text(_ translate: (String) -> String) -> String {
        guard let field else { return translate(message) }
        return translate(message).replacingOccurrences(of: "%@", with: translate(field))
    }
}
enum CalculationEngine {
    /// Язык чисел и валюта: по умолчанию русские («1 234,5», ₽); приложение при запуске ставит страну пользователя.
    static var locale = Locale(identifier: "ru_RU") { didSet { formatter = makeFormatter() } }
    static var currencySymbol = "₽"
    /// NumberFormatter is expensive to create; long estimates format hundreds of values per render.
    private static var formatter: NumberFormatter = makeFormatter()
    private static func makeFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 3
        return formatter
    }
    /// Whole units of money: «12 500 ₽» / «12,500 $». Пробел перед знаком неразрывный: ₽ не уезжает на другую строку.
    static func money(_ value: Double) -> String {
        "\(formatter.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded())))\u{00A0}\(currencySymbol)"
    }
    /// Цена за единицу числом: дешевле ста — с копейками, если они есть, иначе у саморезов вышло бы «1 200 шт × 0».
    static func unitPrice(_ value: Double) -> String { format(abs(value) < 100 ? (value * 100).rounded() / 100 : value.rounded()) }
    static func unitMoney(_ value: Double) -> String { unitPrice(value) + "\u{00A0}" + currencySymbol }
    /// Число из поля ввода: «1 234,5», «1234.5», «1,234.5» (американский разделитель тысяч), «1.234,5».
    static func parse(_ text: String) -> Double? {
        var clean = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00a0}", with: "").replacingOccurrences(of: "\u{202f}", with: "")
        if let comma = clean.lastIndex(of: ","), let dot = clean.lastIndex(of: ".") {
            // Оба знака: последний — дробный, первый — разделитель тысяч.
            if comma > dot { clean = clean.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
            else { clean = clean.replacingOccurrences(of: ",", with: "") }
        } else {
            clean = clean.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(clean), value.isFinite else { return nil }
        return value
    }
    static func format(_ value: Double) -> String {
        formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
    /// Число для поля ввода. В английском и китайском тысячи делит запятая: «2,200» `parse` прочёл бы как 2,2 — цена
    /// работы становилась в тысячу раз меньше. Пробел между тысячами (русский) остаётся: его `parse` пропускает.
    static func inputText(_ value: Double) -> String {
        let text = format(value)
        guard let mark = formatter.groupingSeparator, !mark.isEmpty, mark != formatter.decimalSeparator,
              !mark.trimmingCharacters(in: .whitespaces).isEmpty else { return text }
        return text.replacingOccurrences(of: mark, with: "")
    }
    /// Штуки к покупке, вверх. Хвост двоичной дроби (132,00000000000003) — не лишний мешок.
    private static func whole(_ value: Double) -> Double { ceil(value - 1e-9) }
    static func calculate(_ kind: CalculationKind, values: [String: String]) throws -> CalculationResult {
        var numbers: [String: Double] = [:]
        for field in kind.fields {
            let raw = values[field.id] ?? ""
            if (field.id == "price" || field.id == "labor") && raw.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            // Пустое необязательное поле — это ноль, а не ошибка.
            if field.allowsZero && raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { numbers[field.id] = 0; continue }
            guard let value = parse(raw), value >= 0, (field.allowsZero || value > 0), value <= 1_000_000_000 else {
                throw CalculationFailure(message: field.allowsZero ? "Проверьте поле «%@»: введите неотрицательное число." : "Проверьте поле «%@»: введите положительное число.", field: field.title)
            }
            if ["count", "layers", "rails", "coats", "corners", "sockets", "switches", "lights"].contains(field.id) && value.rounded() != value {
                throw CalculationFailure(message: "«%@» должно быть целым числом.", field: field.title)
            }
            numbers[field.id] = value
        }
        func v(_ key: String) -> Double { numbers[key] ?? 0 }
        guard v("reserve") <= 100 else { throw CalculationFailure(message: "Запас должен быть от 0 до 100%.") }
        let factor = 1 + v("reserve") / 100
        var lines: [ResultLine] = []
        var quantity: Double = 0
        /// Объём работ для цены работы (единица — `kind.laborUnit`).
        var work: Double = 0
        var formula = ""
        func add(_ label: String, _ value: Double, _ unit: String) { lines.append(ResultLine(label: label, value: value, unit: unit)) }
        switch kind {
        case .slab, .strip, .piles:
            let base: Double
            if kind == .slab { base = v("length") * v("width") * v("thickness") / 1000; formula = "V = длина × ширина × толщина" }
            else if kind == .strip { base = v("length") * v("width") / 1000 * v("height") / 1000; formula = "V = общая длина × ширина × высота" }
            else { base = Double.pi * pow(v("diameter") / 2000, 2) * v("height") * v("count"); formula = "V = π × (диаметр / 2)² × длина × количество" }
            quantity = base * factor
            work = base
            add("Объём по геометрии", base, "м³"); add("Бетон с запасом", quantity, "м³")
            if kind == .slab { add("Опалубка по периметру", 2 * (v("length") + v("width")) * v("thickness") / 1000, "м²") }
            if kind == .strip { add("Опалубка, две стороны", 2 * v("length") * v("height") / 1000, "м²") }
        case .masonry:
            let area = v("length") * v("height") - v("openings")
            guard area > 0 else { throw CalculationFailure(message: "Проёмы должны занимать меньше общей площади стен.") }
            let face = (v("blockLength") + v("joint")) * (v("blockHeight") + v("joint")) / 1_000_000
            quantity = whole(area / face * factor)
            work = area
            add("Площадь кладки", area, "м²"); add("Блоки с запасом", quantity, "шт.")
            let width = v("blockWidth") / 1000
            let blockVolume = v("blockLength") * v("blockHeight") / 1_000_000 * width
            add("Блоки, объём к покупке", quantity * blockVolume, "м³")
            if v("joint") > 0 {
                // Joint share of the wall: everything that is not block face, times wall thickness.
                let joints = area * width * (1 - v("blockLength") * v("blockHeight") / 1_000_000 / face)
                let isGlue = v("joint") <= 5
                let mix = joints * (isGlue ? 1500 : 1800) * factor
                add(isGlue ? "Клей для блоков" : "Сухая смесь для раствора", mix, "кг")
                add("Мешки по 25 кг", whole(mix / 25), "шт.")
            }
            formula = "N = площадь без проёмов / ((длина блока + шов) × (высота блока + шов)) × запас, вверх. Клей/раствор = объём швов × 1500 (клей, шов до 5 мм) или 1800 кг/м³ (раствор) × запас"
        case .screed, .plaster:
            let area = v("area") - v("openings")
            guard area > 0 else { throw CalculationFailure(message: "Проёмы должны занимать меньше площади поверхности.") }
            let mass = area * v("thickness") * v("consumption") * factor
            quantity = whole(mass / v("package"))
            work = area
            add("Рабочая площадь", area, "м²"); add("Геометрический объём слоя", area * v("thickness") / 1000, "м³")
            add("Сухая смесь с запасом", mass, "кг"); add("Мешки к покупке", quantity, "шт.")
            formula = "Масса = площадь × толщина в мм × расход × запас. Мешки = масса / масса мешка, вверх"
        case .paint:
            let area = v("area") - v("openings")
            guard area > 0 else { throw CalculationFailure(message: "Проёмы должны занимать меньше площади поверхности.") }
            let liters = area * v("layers") * v("consumption") * factor
            quantity = whole(liters / v("package"))
            work = area
            add("Рабочая площадь", area, "м²"); add("Краска с запасом", liters, "л"); add("Банки к покупке", quantity, "шт.")
            formula = "Литры = площадь × слои × расход × запас. Банки округляются вверх"
        case .tiles:
            let area = v("area") * factor
            quantity = whole(area / v("package"))
            work = v("area")
            add("Площадь с запасом", area, "м²"); add("Упаковки к покупке", quantity, "шт."); add("Площадь в упаковках", quantity * v("package"), "м²")
            if v("glue") > 0 {
                let glue = v("area") * v("glue") * factor
                add("Плиточный клей", glue, "кг"); add("Мешки клея", whole(glue / v("glueBag")), "шт.")
            }
            formula = "Упаковки = площадь × запас / площадь упаковки, вверх. Клей = площадь × расход × запас"
        case .rebar:
            let length = v("length") * v("count")
            let kgPerMeter = Double.pi * pow(v("diameter") / 2000, 2) * 7850
            let mass = length * kgPerMeter * factor
            add("Общая длина без запаса", length, "м"); add("Масса одного метра", kgPerMeter, "кг/м"); add("Масса с запасом", mass, "кг")
            // Cutting: whole pieces from one stock bar; pieces longer than the bar are joined, so they go by length.
            let piecesPerBar = floor(v("stock") / v("length") + 1e-9)
            let bars = piecesPerBar >= 1
                ? ceil(ceil(v("count") * factor - 1e-9) / piecesPerBar)
                : whole(length * factor / v("stock"))
            quantity = bars * v("stock") * kgPerMeter
            work = length * kgPerMeter / 1000
            add("Прутков к покупке", bars, "шт."); add("Масса к покупке", quantity, "кг")
            formula = "Масса = π × (диаметр / 2)² × 7850 кг/м³ × длина × количество × запас. Прутки = стержни с запасом / целых отрезков из прутка, вверх; цена — по массе целых прутков"
        case .roof:
            guard v("angle") > 0 && v("angle") < 75 else { throw CalculationFailure(message: "Для этого расчёта угол ската должен быть больше 0° и меньше 75°.") }
            let slope = (v("width") / 2 + v("overhang")) / cos(v("angle") * Double.pi / 180)
            let area = 2 * slope * (v("length") + 2 * v("overhang"))
            quantity = area * factor
            work = area
            add("Длина ската со свесом", slope, "м"); add("Площадь двух скатов", area, "м²"); add("Покрытие с запасом", quantity, "м²")
            add("Длина конька", v("length") + 2 * v("overhang"), "м")
            add("Высота конька над стенами", v("width") / 2 * tan(v("angle") * Double.pi / 180), "м")
            formula = "Площадь = (длина + 2 × свес) × (ширина + 2 × свес) / cos(угол)"
        case .archRoof:
            guard v("rise") <= 2 * v("span") else { throw CalculationFailure(message: "Подъём дуги больше двух пролётов — проверьте размеры.") }
            let arc = ArcMath.length(chord: v("span"), rise: v("rise"))
            let area = arc * v("length")
            let sheets = ArcMath.sheetsAlongArc(arc: arc, length: v("length") * factor, sheetWidth: v("sheetWidth"), sheetLength: v("sheetLength"))
            quantity = Double(sheets.sheets)
            work = area
            add("Длина дуги", arc, "м"); add("Радиус дуги", ArcMath.radius(chord: v("span"), rise: v("rise")), "м")
            add("Площадь покрытия по дуге", area, "м²"); add("Площадь в плане", v("span") * v("length"), "м²")
            add("Полос поперёк навеса", Double(sheets.strips), "шт."); add("Листы к покупке", quantity, "шт.")
            add("Два торца под дугой", 2 * ArcMath.segmentArea(chord: v("span"), rise: v("rise")), "м²")
            formula = "R = (пролёт²/4 + подъём²) / (2 × подъём); дуга = R × 4·atan(2 × подъём / пролёт); площадь = дуга × длина. Полосы = длина × запас / полезная ширина листа, вверх; из листа — целое число полос длиной в дугу"
        case .concreteMix:
            let volume = v("volume") * factor
            // Absolute volumes: 1 kg of cement brings cement, sand, gravel and water; 2% of the volume is air.
            let litersPerKgCement = 1 / 3.1 + (v("sand") + v("gravel")) / 2.65 + v("water")
            let cementPerCubicMeter = 980 / litersPerKgCement
            let cement = volume * cementPerCubicMeter
            quantity = whole(cement / v("package"))
            work = v("volume")
            add("Бетон с запасом", volume, "м³"); add("Цемент", cement, "кг"); add("Мешки цемента", quantity, "шт.")
            add("Песок", cement * v("sand"), "кг"); add("Песок, насыпной объём ≈", cement * v("sand") / 1500, "м³")
            add("Щебень", cement * v("gravel"), "кг"); add("Щебень, насыпной объём ≈", cement * v("gravel") / 1450, "м³")
            add("Вода", cement * v("water"), "л")
            add("Цемент на 1 м³ по пропорциям", cementPerCubicMeter, "кг")
            formula = "Цемент на 1 м³ = 980 л / (1/3,1 + (песок + щебень)/2,65 + В/Ц); песок и щебень = цемент × части; вода = цемент × В/Ц. Насыпная плотность: песок 1500, щебень 1450 кг/м³"
        case .drywall:
            let area = v("area") - v("openings")
            guard area > 0 else { throw CalculationFailure(message: "Проёмы должны занимать меньше площади обшивки.") }
            let sheetArea = v("sheetLength") * v("sheetWidth")
            quantity = whole(area * v("layers") * factor / sheetArea)
            work = area * v("layers")
            add("Площадь обшивки", area, "м²"); add("Листы с запасом", quantity, "шт."); add("Саморезы", quantity * v("screws"), "шт.")
            formula = "Листы = площадь без проёмов × слои × запас / площадь листа, вверх. Саморезы = листы × саморезы на лист"
        case .insulation:
            let volume = v("area") * v("thickness") / 1000 * factor
            quantity = whole(volume / v("package"))
            work = v("area")
            add("Объём утеплителя с запасом", volume, "м³"); add("Упаковки к покупке", quantity, "шт.")
            formula = "Объём = площадь × толщина × запас. Упаковки = объём / объём упаковки, вверх"
        case .fence:
            quantity = whole(v("length") / v("sheetWidth") * factor)
            work = v("length")
            let posts = whole(v("length") / v("postStep")) + 1
            add("Площадь забора", v("length") * v("height"), "м²"); add("Листы профнастила", quantity, "шт.")
            add("Столбы", posts, "шт."); add("Лаги (профтруба)", v("length") * v("rails") * factor, "м")
            add("Труба на столбы", posts * (v("height") + v("postDepth")), "м")
            if v("hole") > 0 { add("Бетон для столбов", Double.pi * pow(v("hole") / 2000, 2) * v("postDepth") * posts * factor, "м³") }
            add("Кровельные саморезы ≈", quantity * v("rails") * 6, "шт.")
            formula = "Листы = длина / полезная ширина × запас, вверх. Столбы = длина / шаг, вверх, + 1. Лаги = длина × ряды × запас. Бетон = π × (лунка / 2)² × заглубление × столбы × запас"
        case .wallpaper:
            let run = v("perimeter") - v("openings")
            guard run > 0 else { throw CalculationFailure(message: "Двери и окна должны быть уже периметра комнаты.") }
            let count = WallpaperCount(walls: run, openings: v("openings"), height: v("height"), rapportCm: v("rapport"), rollWidth: v("rollWidth"),
                                       rollLength: v("rollLength"), reserve: factor)
            guard count.fits else { throw CalculationFailure(message: "Рулон короче одной полосы: проверьте высоту стен, раппорт и длину рулона.") }
            let strip = count.stripLength, strips = Double(count.strips), perRoll = Double(count.perRoll)
            quantity = Double(count.rolls)
            work = run * v("height")
            add("Площадь оклейки", work, "м²"); add("Длина полосы", strip, "м"); add("Полос", strips, "шт.")
            add("Полос из рулона", perRoll, "шт."); add("Рулоны к покупке", quantity, "шт.")
            formula = "Полосы = (периметр − двери и окна) / ширина рулона × запас, вверх. Полоса = высота + 5 см на обрезку, с рисунком — до целого раппорта. Из рулона = длина рулона / полоса, вниз. Рулоны = полосы / полос из рулона, вверх. Остаток рулона короче 1,1 м — на места над дверями и у окон добавлены полосы"
        case .laminate:
            let area = v("area") * factor
            quantity = ceil(area / v("package") - 1e-9)
            work = v("area")
            add("Площадь с запасом", area, "м²"); add("Упаковки к покупке", quantity, "шт."); add("Площадь в упаковках", quantity * v("package"), "м²")
            if v("underlay") > 0 {
                let underlay = v("area") * 1.05
                add("Подложка с нахлёстом", underlay, "м²"); add("Рулоны подложки", ceil(underlay / v("underlay") - 1e-9), "шт.")
            }
            if v("perimeter") > 0 {
                let run = max(0, v("perimeter") - v("doors")) * 1.05
                add("Плинтус с запасом", run, "м"); add("Плинтус, планки 2,5 м", ceil(run / 2.5 - 1e-9), "шт.")
            }
            formula = "Упаковки = площадь × запас / площадь упаковки, вверх. Подложка = площадь × 1,05. Плинтус = (периметр − двери) × 1,05 / 2,5 м, вверх"
        case .skirting:
            let run = v("perimeter") - v("doors")
            guard run > 0 else { throw CalculationFailure(message: "Двери должны быть уже периметра комнаты.") }
            let length = run * factor
            quantity = ceil(length / v("plank") - 1e-9)
            work = run
            add("Длина плинтуса", run, "м"); add("Длина с запасом", length, "м"); add("Планки к покупке", quantity, "шт.")
            if v("corners") > 0 { add("Углы", v("corners"), "шт.") }
            if quantity > 1 { add("Соединители ≈", max(0, quantity - 1), "шт.") }
            formula = "Длина = (периметр − двери) × запас. Планки = длина / длина планки, вверх. Соединители ≈ планки − 1"
        case .waterproofing:
            let area = v("area") + v("perimeter") * v("upturn") + v("shower")
            let mass = area * v("coats") * v("consumption") * factor
            quantity = ceil(mass / v("package") - 1e-9)
            work = area
            add("Площадь обмазки", area, "м²"); add("Мастика с запасом", mass, "кг"); add("Вёдра к покупке", quantity, "шт.")
            add("Гидроизоляционная лента", v("perimeter") * factor, "м")
            formula = "Площадь = пол + периметр × заход + душевая зона. Мастика = площадь × слои × расход × запас. Лента = периметр × запас"
        case .selfLeveling:
            let mass = v("area") * v("thickness") * v("consumption") * factor
            quantity = ceil(mass / v("package") - 1e-9)
            work = v("area")
            add("Площадь пола", v("area"), "м²"); add("Смесь с запасом", mass, "кг"); add("Мешки к покупке", quantity, "шт.")
            formula = "Масса = площадь × толщина в мм × расход × запас. Мешки = масса / масса мешка, вверх"
        case .slopes:
            let run = (2 * v("height") + v("width")) * v("count")
            let area = run * v("depth") / 1000
            quantity = ceil(area * factor / 4.5 - 1e-9)
            work = run
            add("Длина откосов", run, "м"); add("Площадь откосов", area, "м²"); add("Сэндвич‑панели 3 × 1,5 м", quantity, "шт.")
            add("Стартовый профиль, 3 м", ceil(run * factor / 3 - 1e-9), "шт."); add("F‑профиль, 3 м", ceil(run * factor / 3 - 1e-9), "шт.")
            formula = "Длина = (2 × высота + ширина) × окна. Панели = длина × глубина × запас / 4,5 м², вверх. Профили = длина × запас / 3 м, вверх"
        case .electricPoints:
            let points = v("sockets") + v("switches") + v("lights")
            guard points > 0 else { throw CalculationFailure(message: "Укажите хотя бы одну розетку, выключатель или светильник.") }
            let cable = points * v("cable") * factor
            quantity = cable
            work = points
            add("Электроточек", points, "шт."); add("Кабель с запасом", cable, "м")
            add("Подрозетники", v("sockets") + v("switches"), "шт."); add("Механизмы (розетки и выключатели)", v("sockets") + v("switches"), "шт.")
            formula = "Точки = розетки + выключатели + светильники. Кабель = точки × кабеля на точку × запас. Подрозетники и механизмы = розетки + выключатели"
        case .primer:
            let liters = v("area") * v("coats") * v("consumption") * factor
            quantity = ceil(liters / v("package") - 1e-9)
            work = v("area") * v("coats")
            add("Площадь грунтования", v("area"), "м²"); add("Грунт с запасом", liters, "л"); add("Канистры к покупке", quantity, "шт.")
            formula = "Литры = площадь × слои × расход × запас. Канистры = литры / объём канистры, вверх"
        }
        let cost = numbers["price"].map { $0 * quantity }
        let labor = numbers["labor"].map { $0 * work }
        guard lines.allSatisfy({ $0.value.isFinite && $0.value < 1e15 }), cost == nil || (cost!.isFinite && cost! < 1e15),
              labor == nil || (labor!.isFinite && labor! < 1e15) else {
            throw CalculationFailure(message: "Получились слишком большие значения. Проверьте размеры и единицы измерения.")
        }
        return CalculationResult(lines: lines, formula: formula, cost: cost, labor: labor, workQuantity: work, workUnit: kind.laborUnit.replacingOccurrences(of: "₽/", with: ""))
    }
}

struct SavedCalculation: Codable, Identifiable {
    let id: UUID
    let date: Date
    let object: String
    let kind: CalculationKind
    let values: [String: String]
    let result: CalculationResult
    var measurementNote: String? = nil
    var report: String { reportText { $0 } }
    /// Текст для «Отправить» на языке приложения: `t` — перевод по каталогу.
    func reportText(_ t: (String) -> String) -> String {
        var parts = [t("СТРОЙПЛАН 3D · СТРОИТЕЛЬНЫЙ РАСЧЁТ"), object, t(kind.title), date.formatted(date: .numeric, time: .shortened), "", t("ИСХОДНЫЕ ДАННЫЕ")]
        parts += kind.fields.compactMap { field in
            guard let value = values[field.id], !value.isEmpty else { return nil }
            return "\(t(field.title)): \(value) \(t(field.unit))"
        }
        if let measurementNote { parts += ["", t(measurementNote)] }
        parts += ["", t("РЕЗУЛЬТАТ")] + result.lines.map { "\(t($0.label)): \(CalculationEngine.format($0.value)) \(t($0.unit))" }
        if let cost = result.cost { parts.append(t("Материалы") + ": " + CalculationEngine.money(cost)) }
        if let labor = result.labor { parts.append(t("Работа") + ": " + CalculationEngine.money(labor)) }
        if result.labor != nil, let total = result.total { parts.append(t("Итого с работой") + ": " + CalculationEngine.money(total)) }
        let priced = result.labor == nil ? "Стоимость только материалов по введённой цене, без работ и доставки." : "Стоимость материалов и работ по введённым ценам, без доставки."
        parts += ["", t(priced), t(kind.note), t("Оценка количества материалов, не проектный расчёт несущих конструкций."), "", "—", t("Посчитано в приложении «СтройПлан 3D»")]
        return parts.joined(separator: "\n")
    }
}


extension CalculationKind {
    /// Строки результата, которые реально покупают. Промежуточные величины (объём по геометрии,
    /// масса до округления в мешки) в закупку и поиск цен не идут — иначе один материал считается дважды.
    var purchasableLabels: Set<String> {
        switch self {
        case .slab, .strip, .piles: return ["Бетон с запасом"]
        case .masonry: return ["Блоки с запасом", "Мешки по 25 кг"]
        case .screed, .plaster: return ["Мешки к покупке"]
        case .paint: return ["Банки к покупке"]
        case .tiles: return ["Упаковки к покупке", "Мешки клея"]
        case .rebar: return ["Масса к покупке"]
        case .roof: return ["Покрытие с запасом"]
        case .archRoof: return ["Листы к покупке"]
        case .concreteMix: return ["Мешки цемента", "Песок", "Щебень"]
        case .drywall: return ["Листы с запасом", "Саморезы"]
        case .insulation: return ["Упаковки к покупке"]
        case .fence: return ["Листы профнастила", "Столбы", "Лаги (профтруба)", "Бетон для столбов"]
        case .wallpaper: return ["Рулоны к покупке"]
        case .laminate: return ["Упаковки к покупке", "Рулоны подложки", "Плинтус, планки 2,5 м"]
        case .skirting: return ["Планки к покупке", "Углы", "Соединители ≈"]
        case .waterproofing: return ["Вёдра к покупке", "Гидроизоляционная лента"]
        case .selfLeveling: return ["Мешки к покупке"]
        case .slopes: return ["Сэндвич‑панели 3 × 1,5 м", "Стартовый профиль, 3 м", "F‑профиль, 3 м"]
        case .electricPoints: return ["Кабель с запасом", "Подрозетники", "Механизмы (розетки и выключатели)"]
        case .primer: return ["Канистры к покупке"]
        }
    }
}

extension CalculationKind {
    /// Строка результата, к которой относится «Цена материала» (за рулон, упаковку, планку…): для закупки.
    var pricedLabel: String? {
        switch self {
        case .wallpaper: return "Рулоны к покупке"
        case .laminate: return "Упаковки к покупке"
        case .skirting: return "Планки к покупке"
        case .waterproofing: return "Вёдра к покупке"
        case .selfLeveling: return "Мешки к покупке"
        case .slopes: return "Сэндвич‑панели 3 × 1,5 м"
        case .electricPoints: return "Кабель с запасом"
        case .primer: return "Канистры к покупке"
        case .archRoof: return "Листы к покупке"
        case .slab, .strip, .piles, .concreteMix, .rebar, .masonry, .drywall, .roof, .insulation, .screed, .plaster, .paint, .tiles, .fence: return nil
        }
    }
}

extension CalculationResult {
    func purchasableLines(for kind: CalculationKind) -> [ResultLine] {
        lines.filter { $0.value > 0 && kind.purchasableLabels.contains($0.label) }
    }
}

// MARK: - Дуга окружности по хорде и подъёму (свод, арка, торец навеса)

enum ArcMath {
    /// Радиус дуги: R = (c²/4 + h²) / 2h.
    static func radius(chord: Double, rise: Double) -> Double { (chord * chord / 4 + rise * rise) / (2 * rise) }
    /// Центральный угол, рад: θ = 4·atan(2h / c) — верно и для дуги больше полукруга (h > c/2).
    static func angle(chord: Double, rise: Double) -> Double { 4 * atan(2 * rise / chord) }
    static func length(chord: Double, rise: Double) -> Double { radius(chord: chord, rise: rise) * angle(chord: chord, rise: rise) }
    /// Площадь сегмента под дугой: R²(θ − sin θ) / 2.
    static func segmentArea(chord: Double, rise: Double) -> Double {
        let r = radius(chord: chord, rise: rise), t = angle(chord: chord, rise: rise)
        return r * r * (t - sin(t)) / 2
    }
    /// Листы на свод: кладут поперёк, каждый гнут по дуге. Полос = длина / полезная ширина, вверх; из листа выходит
    /// целое число полос длиной в дугу; дуга длиннее листа — полоса из нескольких листов со стыком.
    static func sheetsAlongArc(arc: Double, length: Double, sheetWidth: Double, sheetLength: Double) -> (strips: Int, sheets: Int) {
        // Абсурдные размеры (лист в доли микрона) не помещаются в Int: отдаём «слишком много», расчёт покажет ошибку.
        guard length / sheetWidth < 1e9, arc / sheetLength < 1e9, sheetLength / arc < 1e9 else { return (Int(1e18), Int(1e18)) }
        let strips = Int(ceil(length / sheetWidth - 1e-9))
        if arc <= sheetLength + 1e-9 {
            let perSheet = max(1, Int(floor(sheetLength / arc + 1e-9)))
            return (strips, Int(ceil(Double(strips) / Double(perSheet))))
        }
        return (strips, strips * Int(ceil(arc / sheetLength - 1e-9)))
    }
}
