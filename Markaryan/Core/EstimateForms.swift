import Foundation

// MARK: - Анкеты «Дом» и «Навес, ангар, забор»: что ответил человек
// Ответы хранятся на iPhone (`houseParams.v1`, `metalParams.v1`) и вместе с посчитанной сметой (`SavedEstimate.answers`), поэтому
// старые записи обязаны открываться. Чистый Foundation (Tests/RepairQuote/Doc); экраны и запрос на сервер —
// HouseEstimateViews.swift и MetalEstimateViews.swift.

struct HouseParams: Codable, Equatable {
    var length = 12.0
    var width = 10.0
    var floors = 1
    /// Высота каждого этажа (от пола до пола следующего), 2,2…8 м; используются первые `floors`.
    var floorHeights: [Double] = [2.8, 2.8, 2.8]
    var basement = false
    var basementHeight = 2.7
    var basementWalls = "monolith"
    var basementInsulate = true
    /// Фундамент — можно сочетать: «сваи + плита», «лента + плита», «УШП на сваях»…
    var foundations: [String] = ["strip"]
    var walls = "gasblock"
    /// Толщина стены, мм; 0 — типовая для выбранного материала.
    var wallThick = 0
    var slabs = "monolith"
    var roof = "gable"
    var roofCover = "metaltile"
    var pitch = 30.0
    var roofInsulation = "attic"
    var facade = "bark"
    var facadeInsulation = "none"
    var facadeInsulationThick = 100
    var soundPartitions = false
    var soundSlabs = false
    var finish = "rough"
    var electric = true
    var water = true
    var sewer = "septic"
    var heating = "gas"
    var well = false
    /// 0 — counted from the area.
    var bathrooms = 0
    var vat = false
    /// Налоговый режим исполнителя (`TaxMode.rawValue`); nil — сохранено раньше: по флагу `vat`.
    var taxMode: String? = nil
    var contingency = 5.0

    init() {}

    private enum Legacy: String, CodingKey { case floorHeight, foundation }

    /// Сохранённые раньше параметры (одна высота этажа, один фундамент, «штукатурка») открываются без потерь.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: Legacy.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        length = v(.length, 12); width = v(.width, 10); floors = min(3, max(1, v(.floors, 1)))
        let h = ((try? old.decodeIfPresent(Double.self, forKey: .floorHeight)) ?? nil) ?? 2.8
        var heights: [Double] = v(.floorHeights, [h, h, h])
        while heights.count < 3 { heights.append(heights.last ?? h) }
        floorHeights = heights.map { min(8, max(2.2, $0)) }
        basement = v(.basement, false); basementHeight = min(8, max(2.2, v(.basementHeight, 2.7)))
        basementWalls = v(.basementWalls, "monolith"); basementInsulate = v(.basementInsulate, true)
        let oneFoundation = ((try? old.decodeIfPresent(String.self, forKey: .foundation)) ?? nil) ?? "strip"
        foundations = v(.foundations, [oneFoundation]).filter { HouseOptions.foundation.map(\.0).contains($0) }
        if foundations.isEmpty { foundations = ["strip"] }
        walls = v(.walls, "gasblock"); if !HouseOptions.walls.map(\.0).contains(walls) { walls = "gasblock" }
        wallThick = v(.wallThick, 0)
        slabs = v(.slabs, "monolith"); roof = v(.roof, "gable"); roofCover = v(.roofCover, "metaltile"); pitch = v(.pitch, 30)
        roofInsulation = v(.roofInsulation, roof == "mansard" ? "roof" : "attic")
        facade = v(.facade, "bark"); if facade == "plaster" { facade = "bark" }
        facadeInsulation = v(.facadeInsulation, "none"); facadeInsulationThick = v(.facadeInsulationThick, 100)
        soundPartitions = v(.soundPartitions, false); soundSlabs = v(.soundSlabs, false)
        finish = v(.finish, "rough"); electric = v(.electric, true); water = v(.water, true)
        sewer = v(.sewer, "septic"); heating = v(.heating, "gas"); well = v(.well, false)
        bathrooms = v(.bathrooms, 0); vat = v(.vat, false); contingency = v(.contingency, 5)
        taxMode = v(.taxMode, nil as String?)
    }

    /// Режим налогов сметы: выбранный, у старых параметров — «НДС 22 % сверху» по флагу `vat`.
    var tax: TaxMode { TaxMode(parsing: taxMode) ?? (vat ? .vatOnTop : .noVAT) }

    var heights: [Double] { Array(floorHeights.prefix(floors)) }
    var area: Double { length * width * Double(floors) }
    var basementArea: Double { basement ? length * width : 0 }
    var heavyWalls: Bool { HouseOptions.heavyWalls.contains(walls) }
    /// Тяжёлым стенам нужно жёсткое основание: лента, плита, УШП, буронабивные сваи с ростверком или цоколь.
    var rigidBase: Bool { basement || foundations.contains { ["strip", "slab", "ushp", "bored"].contains($0) } }
    var needsRigidBase: Bool { heavyWalls && !rigidBase }
    var thickness: Int {
        let list = HouseOptions.thickness[walls] ?? []
        return list.contains(wallThick) ? wallThick : (HouseOptions.defaultThickness[walls] ?? 300)
    }
    var flatRoof: Bool { roof == "flat" }

    /// Выбор фундамента с теми же правилами, что и в расчёте: УШП — сама плита, один вид свай, столбы — отдельно.
    mutating func toggleFoundation(_ f: String) {
        var set = foundations
        if set.contains(f) {
            set.removeAll { $0 == f }
            if set.isEmpty { return }
        } else {
            set.append(f)
            switch f {
            case "ushp": set.removeAll { ["strip", "slab", "columns"].contains($0) }
            case "strip", "slab": set.removeAll { ["ushp", "columns"].contains($0) }
            case "piles": set.removeAll { ["bored", "columns"].contains($0) }
            case "bored": set.removeAll { ["piles", "columns"].contains($0) }
            case "columns": set = ["columns"]
            default: break
            }
        }
        foundations = HouseOptions.foundation.map(\.0).filter(set.contains)
    }

    /// Смена кровли: покрытие и утепление — подходящие этой форме.
    mutating func setRoof(_ r: String) {
        let wasFlat = flatRoof
        roof = r
        if flatRoof && !["pvc", "bitumen"].contains(roofCover) { roofCover = "pvc" }
        if !flatRoof && (wasFlat || ["pvc", "bitumen"].contains(roofCover)) { roofCover = "metaltile" }
        if r == "mansard" { roofInsulation = "roof" }
        pitch = min(60, max(r == "shed" ? 5 : 10, pitch))
    }

    /// Фундамент словами — как его называют строители (так же, как в смете).
    var foundationTitle: String {
        let has = { (f: String) in foundations.contains(f) }
        let pile = has("bored") ? "буронабивные сваи" : has("piles") ? "винтовые сваи" : ""
        if basement { return "плита и стены цокольного этажа (\(basementWalls == "fbs" ? "блоки ФБС" : "монолит"))" + (pile.isEmpty ? "" : " на сваях (\(pile))") }
        if has("ushp") { return pile.isEmpty ? "утеплённая шведская плита (УШП)" : "УШП на сваях (\(pile))" }
        if has("slab") && has("strip") { return pile.isEmpty ? "лента с монолитной плитой" : "лента с плитой на сваях (\(pile))" }
        if has("slab") { return pile.isEmpty ? "монолитная плита" : "свайно‑плитный (\(pile) + монолитная плита)" }
        if has("strip") { return pile.isEmpty ? "ленточный" : "свайно‑ростверковый (\(pile) + лента)" }
        if has("columns") { return "столбчатый" }
        return has("bored") ? "буронабивные сваи с монолитным ростверком" : "винтовые сваи"
    }

    /// Что значит выбранное сочетание — одна понятная фраза для экрана.
    var foundationHint: String {
        let has = { (f: String) in foundations.contains(f) }
        let pile = has("piles") || has("bored")
        if basement { return "С цоколем фундамент — это плита и стены цокольного этажа." }
        if has("ushp") { return pile ? "УШП на сваях: утеплённая плита опирается на сваи — для слабых грунтов." : "УШП — утеплённая плита с тёплым полом и коммуникациями внутри." }
        if has("strip") && has("slab") { return "Лента по контуру и плита внутри, связаны монолитно." }
        if pile && has("strip") { return "Свайно‑ростверковый: сваи до плотного грунта, сверху лента‑ростверк." }
        if pile && has("slab") { return "Свайно‑плитный: сетка свай через 2 м, сверху монолитная плита." }
        if has("strip") { return "Ленточный — классика под любые стены." }
        if has("slab") { return "Монолитная плита — для слабых и пучинистых грунтов." }
        if has("columns") { return "Столбчатый — для лёгких построек: каркас, брус, баня." }
        if has("bored") { return "Буронабивные сваи с монолитным ростверком — держат и тяжёлые стены." }
        return "Винтовые сваи — быстро и недорого, но только под лёгкие стены."
    }

    var description: String {
        func t(_ list: [(String, String)], _ v: String) -> String { list.first { $0.0 == v }?.1 ?? v }
        let f = CalculationEngine.format
        let hs = heights.map { f($0) }
        let heightText = Set(hs).count == 1 ? "высота этажа \(hs[0]) м" : "высота этажей \(hs.joined(separator: " / ")) м"
        var parts = [
            "Жилой дом \(f(length))×\(f(width)) м, \(floors) эт.\(basement ? " + цокольный этаж" : ""), \(heightText), площадь \(f(area)) м²\(basement ? " + цоколь \(f(basementArea)) м²" : "").",
            "Фундамент: \(foundationTitle). Стены: \(t(HouseOptions.walls, walls).lowercased()) \(thickness) мм.",
        ]
        if basement {
            parts.append("Цокольный этаж высотой \(f(basementHeight)) м, стены — \(basementWalls == "fbs" ? "блоки ФБС" : "монолит")\(basementInsulate ? ", гидроизоляция, утепление и дренаж" : "").")
        }
        parts.append(flatRoof ? "Кровля плоская: \(t(HouseOptions.flatCover, roofCover).lowercased())."
                              : "Кровля \(t(HouseOptions.roof, roof).lowercased()), \(t(HouseOptions.roofCover, roofCover).lowercased()), уклон \(Int(pitch))°, \(t(HouseOptions.roofInsulation, roofInsulation).lowercased()).")
        let ins = facadeInsulation == "none" ? "без утепления" : "утепление — \(facadeInsulation == "wool" ? "минвата" : "пенопласт") \(facadeInsulationThick) мм"
        parts.append("Фасад: \(t(HouseOptions.facade, facade).lowercased()), \(ins). Отделка: \(t(HouseOptions.finish, finish).lowercased()).")
        if floors > 1 || basement { parts.append("Межэтажные перекрытия: \(t(HouseOptions.slabs, slabs).lowercased()).") }
        if soundPartitions || soundSlabs {
            parts.append("Шумоизоляция: " + [soundPartitions ? "перегородки" : nil, soundSlabs ? "перекрытия" : nil].compactMap { $0 }.joined(separator: " и ") + ".")
        }
        var eng: [String] = []
        if electric { eng.append("электрика") }
        if water { eng.append("водопровод") }
        if sewer != "none" { eng.append(sewer == "septic" ? "септик" : "канализация в центральную сеть") }
        if heating != "none" { eng.append(heating == "gas" ? "отопление газовым котлом" : "отопление электрокотлом") }
        if well { eng.append("скважина") }
        if !eng.isEmpty { parts.append("Инженерия: \(eng.joined(separator: ", ")).") }
        return parts.joined(separator: " ")
    }
}

enum HouseOptions {
    static let foundation = [("strip", "Лента"), ("slab", "Плита"), ("ushp", "УШП"), ("piles", "Винтовые сваи"), ("bored", "Буронабивные сваи"), ("columns", "Столбы")]
    static let walls = [("gasblock", "Газобетон"), ("foam", "Пеноблок"), ("polystyrene", "Полистиролбетон"), ("keramzit", "Керамзитоблок"),
                        ("arbolit", "Арболит"), ("brick", "Кирпич"), ("ceramic", "Керамоблок"), ("icf", "Несъёмная опалубка"),
                        ("sip", "СИП‑панели"), ("frame", "Каркас"), ("timber", "Брус"), ("log", "Бревно")]
    static let heavyWalls: Set<String> = ["gasblock", "foam", "polystyrene", "keramzit", "arbolit", "brick", "ceramic", "icf"]
    /// Толщины, мм — как в расчёте на сервере; первая по умолчанию — `defaultThickness`.
    static let thickness: [String: [Int]] = [
        "gasblock": [200, 250, 300, 375, 400, 500], "foam": [200, 300, 400], "polystyrene": [250, 300, 375], "keramzit": [190, 390],
        "arbolit": [200, 300, 400], "brick": [250, 380, 510, 640], "ceramic": [250, 380, 440, 510], "icf": [250, 300],
        "sip": [174, 224], "frame": [150, 200], "timber": [150, 200], "log": [200, 220, 240, 260],
    ]
    static let defaultThickness: [String: Int] = ["gasblock": 400, "foam": 300, "polystyrene": 300, "keramzit": 390, "arbolit": 300, "brick": 510,
                                                  "ceramic": 380, "icf": 250, "sip": 174, "frame": 200, "timber": 150, "log": 220]
    static let slabs = [("monolith", "Монолит"), ("hollow", "Пустотные плиты"), ("wood", "Дерево")]
    static let roof = [("gable", "Двускатная"), ("hip", "Вальмовая"), ("half_hip", "Полувальмовая"), ("tent", "Шатровая"),
                       ("shed", "Односкатная"), ("mansard", "Мансардная"), ("cross", "Многощипцовая"), ("flat", "Плоская")]
    static let roofCover = [("metaltile", "Металлочерепица"), ("softroof", "Гибкая черепица"), ("profroof", "Профнастил"), ("seamroof", "Фальц"),
                            ("ceramic", "Керамическая черепица"), ("cement", "Цементно‑песчаная черепица"), ("composite", "Композитная черепица"), ("ondulin", "Ондулин")]
    static let flatCover = [("pvc", "ПВХ‑мембрана"), ("bitumen", "Наплавляемая кровля")]
    static let roofInsulation = [("attic", "Холодный чердак"), ("roof", "Тёплые скаты"), ("none", "Без утепления")]
    static let roofInsulationNote = ["attic": "Утепляем перекрытие последнего этажа, чердак холодный.",
                                     "roof": "Утеплитель между стропилами, пароизоляция и подшивка — под жилую мансарду.",
                                     "none": "Без утепления — только для неотапливаемых построек."]
    static let facade = [("bark", "Короед"), ("stone", "Камешковая штукатурка"), ("paint", "Покраска"), ("facing", "Облицовочный кирпич"),
                         ("clinker", "Клинкерная плитка"), ("siding", "Сайдинг"), ("metal_siding", "Металлосайдинг"), ("fibrocement", "Фиброцемент"),
                         ("porcelain", "Керамогранит"), ("planken", "Планкен"), ("none", "Без отделки")]
    static let facadeInsulation = [("none", "Без утепления"), ("wool", "Минвата"), ("eps", "Пенопласт")]
    static let insulationThick = [50, 100, 150, 200]
    static let ventFacades: Set<String> = ["siding", "metal_siding", "fibrocement", "porcelain", "planken"]
    static let finish = [("shell", "Коробка"), ("rough", "Черновая"), ("turnkey", "Под ключ")]
    static let sewer = [("septic", "Септик"), ("central", "Центральная"), ("none", "Нет")]
    static let heating = [("gas", "Газ"), ("electric", "Электро"), ("none", "Нет")]
    static let finishNote = ["shell": "Фундамент, стены, перекрытия, кровля, окна и входная дверь.",
                             "rough": "Плюс штукатурка стен и стяжка — под чистовую отделку (white box).",
                             "turnkey": "Плюс плитка, ламинат, покраска, потолки и межкомнатные двери."]

    /// Как устроен выбранный фасад — одна фраза.
    static func facadeNote(_ p: HouseParams) -> String {
        let insulated = p.facadeInsulation != "none"
        if ventFacades.contains(p.facade) {
            if p.facadeInsulation == "eps" { return "Вентфасад: подсистема, утеплитель, ветрозащита, зазор. Пенопласт в вентфасад не ставят — посчитаем минвату той же толщины." }
            return insulated ? "Вентфасад: подсистема, минвата, ветрозащита, вентзазор и облицовка." : "Вентфасад на подсистеме без утеплителя: ветрозащита, зазор и облицовка."
        }
        switch p.facade {
        case "facing": return insulated ? "Облицовочный кирпич с зазором; утеплитель — плиты между стеной и кладкой, гибкие связи." : "Облицовочный кирпич с вентзазором на гибких связях."
        case "none": return insulated ? "Утеплитель с базовым армирующим слоем, без декоративной отделки." : "Стены без отделки фасада."
        default: return insulated ? "«Мокрый» фасад: утеплитель на клей и дюбели, армирующая сетка, грунт и финишный слой." : "Штукатурный фасад прямо по стене: грунт, армирование и финишный слой."
        }
    }
}

struct MetalParams: Codable, Equatable {
    var type = "canopy"
    var length = 6.0
    var width = 4.0
    var height = 2.7
    var roof = "single"
    var cover = "polycarb"
    var walls = "profwall"
    var floor = true
    var gates = 1
    var wickets = 1
    var doors = 1
    var filling = "profwall"
    var paint = true
    var vat = false
    /// Налоговый режим исполнителя (`TaxMode.rawValue`); nil — сохранено раньше: по флагу `vat`.
    var taxMode: String? = nil
    var contingency = 5.0

    init() {}

    /// Сохранённые раньше параметры открываются без потерь: каждое поле читается отдельно, нет поля — значение по умолчанию.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        type = v(.type, "canopy"); length = v(.length, 6); width = v(.width, 4); height = v(.height, 2.7)
        roof = v(.roof, "single"); cover = v(.cover, "polycarb"); walls = v(.walls, "profwall"); floor = v(.floor, true)
        gates = v(.gates, 1); wickets = v(.wickets, 1); doors = v(.doors, 1); filling = v(.filling, "profwall"); paint = v(.paint, true)
        vat = v(.vat, false); taxMode = v(.taxMode, nil as String?); contingency = v(.contingency, 5)
    }

    /// Режим налогов сметы: выбранный, у старых параметров — «НДС 22 % сверху» по флагу `vat`.
    var tax: TaxMode { TaxMode(parsing: taxMode) ?? (vat ? .vatOnTop : .noVAT) }
}

enum MetalOptions {
    static let type = [("canopy", "Навес"), ("hangar", "Ангар / склад"), ("fence", "Забор")]
    static let roof = [("single", "Односкатная"), ("gable", "Двускатная"), ("arch", "Арочная")]
    static let cover = [("polycarb", "Поликарбонат"), ("profroof", "Профнастил"), ("metaltile", "Металлочерепица")]
    static let walls = [("profwall", "Профлист (холодный)"), ("sandwich", "Сэндвич‑панели (тёплый)"), ("open", "Без стен")]
    static let filling = [("profwall", "Профнастил"), ("picket", "Евроштакетник"), ("mesh3d", "3D‑сетка")]
    static let note = ["canopy": "Навес для машины, террасы или площадки: стойки на бетонных опорах, стропила или фермы, обрешётка, кровля, водосток.",
                       "hangar": "Каркасное здание — склад, ангар, гараж, мастерская: рамы с шагом 6 м на фундаментах, прогоны, стены и кровля, ворота, пол.",
                       "fence": "Забор на столбах 60×60 с шагом 2,5 м, лаги, заполнение, ворота и калитки."]
}

// MARK: - Короткая анкета: на виду размеры, этажи, стены и отделка, остальное свёрнуто — там уже стоит обычное

extension HouseParams {
    /// Свёрнутые разделы анкеты, по порядку.
    enum Part: String, CaseIterable, Identifiable {
        case foundation, slabs, roof, facade, sound, engineering, taxes
        var id: String { rawValue }
        /// Ключ каталога строк.
        var title: String {
            switch self {
            case .foundation: return "Фундамент"
            case .slabs: return "Межэтажные перекрытия"
            case .roof: return "Крыша"
            case .facade: return "Фасад"
            case .sound: return "Шумоизоляция"
            case .engineering: return "Инженерия"
            case .taxes: return "Налоги и резерв"
            }
        }
    }

    /// Перекрытия спрашиваем, только когда они есть: второй этаж или цоколь.
    var parts: [Part] { Part.allCases.filter { $0 != .slabs || floors > 1 || basement } }

    /// В разделе то, что стояло с самого начала.
    func isUsual(_ part: Part) -> Bool {
        let usual = HouseParams()
        switch part {
        case .foundation: return foundations == usual.foundations
        case .slabs: return slabs == usual.slabs
        case .roof: return roof == usual.roof && roofCover == usual.roofCover && pitch == usual.pitch && roofInsulation == usual.roofInsulation
        case .facade:
            return facade == usual.facade && facadeInsulation == usual.facadeInsulation
                && (facadeInsulation == "none" || facadeInsulationThick == usual.facadeInsulationThick)
        case .sound: return !soundPartitions && !soundSlabs
        case .engineering:
            return electric == usual.electric && water == usual.water && sewer == usual.sewer && heating == usual.heating && well == usual.well && bathrooms == usual.bathrooms
        case .taxes: return tax == usual.tax && contingency == usual.contingency
        }
    }

    /// Подпись свёрнутой строки: «Фундамент, крыша, фасад, инженерия — обычные» или «Вы изменили: фасад, инженерия» (уже переведено).
    var foldedText: String {
        let changed = parts.filter { !isUsual($0) }
        guard !changed.isEmpty else { return PriceText.tr("Фундамент, крыша, фасад, инженерия — обычные") }
        return String(format: PriceText.tr("Вы изменили: %@"), changed.map { PriceText.tr($0.title).lowercased() }.joined(separator: ", "))
    }

    /// Почему посчитать нельзя — под кнопкой (ключ); nil — можно. Длина и ширина — как вписаны в поля.
    func problem(length: Double?, width: Double?) -> String? {
        if needsRigidBase { return "Под эти стены нужен другой фундамент — смотрите подсказку в «Фундаменте»." }
        return (length ?? 0) >= 4 && (width ?? 0) >= 4 ? nil : "Впишите длину и ширину дома — от 4 м."
    }

    /// Раздел, где это исправляют: свёрнутый раскрываем сами.
    var problemPart: Part? { needsRigidBase ? .foundation : nil }

    /// Название сохранённой сметы — со стенами и отделкой: «Дом 12×10 м, 1 эт., 120 м², газобетон, под ключ». Иначе два расчёта
    /// одного дома в «Моих сметах» не различить.
    func savedTitle(_ title: String) -> String {
        var parts = title.isEmpty ? [] : [title]
        // «СИП‑панели» — сокращение, маленькими не пишем.
        if let name = HouseOptions.walls.first(where: { $0.0 == walls })?.1 { parts.append(name.hasPrefix("СИП") ? name : name.lowercased()) }
        if finish != "rough", let name = HouseOptions.finish.first(where: { $0.0 == finish })?.1 { parts.append(name.lowercased()) }
        return parts.joined(separator: ", ")
    }

    /// Чего в смете дома нет — строка под суммой: «Не вошло: чистовая отделка, проект и согласования…» (уже переведено). Последние
    /// пять сервер не считает никогда — даже в доме «под ключ».
    var missingText: String {
        var out: [String] = []
        if finish == "shell" { out.append("черновая и чистовая отделка") }
        if finish == "rough" { out.append("чистовая отделка") }
        if facade == "none" { out.append("отделка фасада") }
        if !electric { out.append("электрика") }
        if !water { out.append("водопровод") }
        if sewer == "none" { out.append("канализация") }
        if heating == "none" { out.append("отопление") }
        // Перекрытия сервер считает, а лестницу — нет.
        if floors > 1 || basement || roof == "mansard" { out.append("внутренняя лестница") }
        out += ["проект и согласования", "подключение к сетям", "благоустройство участка", "ванна, унитаз и раковина", "мебель и техника"]
        return String(format: PriceText.tr("Не вошло: %@"), out.map(PriceText.tr).joined(separator: ", "))
    }

    /// Только то, от чего зависит сумма: высота этажа, которого нет, и стены отключённого цоколя — как обычные. По этим ответам
    /// сохранённая смета узнаёт себя: включили и выключили цоколь — это та же смета, а не вторая.
    var counted: HouseParams {
        var p = self
        let usual = HouseParams()
        // 10×12 и 12×10 — один дом.
        if width > length { p.length = width; p.width = length }
        for index in p.floorHeights.indices where index >= floors { p.floorHeights[index] = usual.floorHeights[0] }
        if basement {
            // Фундамент дома с цоколем — сам цоколь; выбирают только сваи под ним.
            p.foundations = foundations.filter { $0 == "piles" || $0 == "bored" }
            if p.foundations.isEmpty { p.foundations = usual.foundations }
        } else {
            p.basementHeight = usual.basementHeight
            p.basementWalls = usual.basementWalls
            p.basementInsulate = usual.basementInsulate
        }
        p.wallThick = thickness
        // Перекрытий нет или стены лёгкие — тогда балки деревянные при любом выборе.
        if (floors == 1 && !basement) || (!heavyWalls && !basement) { p.slabs = usual.slabs }
        if floors == 1 && !basement && roof != "mansard" { p.soundSlabs = false }
        // Пенопласт в вентфасад не ставят: посчитана минвата.
        if facadeInsulation == "eps", HouseOptions.ventFacades.contains(facade) { p.facadeInsulation = "wool" }
        if facadeInsulation == "none" { p.facadeInsulationThick = usual.facadeInsulationThick }
        // У ломаной крыши скаты по чертежу мансарды.
        if flatRoof || roof == "mansard" { p.pitch = usual.pitch }
        if flatRoof || roof == "mansard" { p.roofInsulation = usual.roofInsulation }
        // Санузлы — это точки воды и плитка: ни того, ни другого нет — их число ни при чём.
        if !water && finish != "turnkey" { p.bathrooms = usual.bathrooms }
        p.taxMode = tax.rawValue
        p.vat = tax == .vatOnTop
        return p
    }
}

extension MetalParams {
    var isFence: Bool { type == "fence" }
    /// До какой длины считаем, м: забор идёт вокруг всего участка.
    static let longestFence = 1_000.0
    var longest: Double { isFence ? Self.longestFence : 200 }

    /// Почему посчитать нельзя — под кнопкой (ключ); nil — можно. Размеры — как вписаны в поля.
    func problem(length: Double?, width: Double?, height: Double?) -> String? {
        let l = length ?? 0, w = width ?? 0, h = height ?? 0
        if isFence { return l >= 4 && h >= 1 ? nil : "Впишите длину забора — от 4 м, и высоту — от 1 м." }
        return l >= 2 && w >= 2 && h >= 1 ? nil : "Впишите длину и ширину — от 2 м, и высоту — от 1 м."
    }

    /// Название сохранённой сметы — с тем, что отличает варианты: «Навес 6×4 м, высота 2,7 м, поликарбонат».
    func savedTitle(_ title: String) -> String {
        let word: String?
        switch type {
        case "canopy": word = MetalOptions.cover.first { $0.0 == cover }?.1.lowercased()
        case "hangar": word = MetalOptions.walls.first { $0.0 == walls }?.1.lowercased()
        case "fence": word = MetalOptions.filling.first { $0.0 == filling }?.1.replacingOccurrences(of: "Е", with: "е").replacingOccurrences(of: "П", with: "п")
        default: word = nil
        }
        // Десятичная точка — от сервера: «высота 2.7 м» по‑русски пишут с запятой.
        let clean = title.replacingOccurrences(of: #"(\d)\.(\d)"#, with: "$1,$2", options: .regularExpression)
        return [clean, word ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Только то, от чего зависит сумма: ширина забора и ворота навеса на неё не влияют (как `HouseParams.counted`).
    var counted: MetalParams {
        var p = self
        let usual = MetalParams()
        if type != "canopy" { p.roof = usual.roof; p.cover = usual.cover }
        if type != "hangar" { p.walls = usual.walls; p.floor = usual.floor; p.doors = usual.doors }
        if type == "canopy" { p.gates = usual.gates }
        if !isFence { p.wickets = usual.wickets; p.filling = usual.filling } else { p.width = usual.width }
        p.taxMode = tax.rawValue
        p.vat = tax == .vatOnTop
        return p
    }
}
