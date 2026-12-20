import SwiftUI

// MARK: - «Смета дома»: a few choices → a full estimate from the geometry and the city's weekly real prices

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

    /// What goes to the server (and, in words, to the AI estimator for a check by documents).
    func payload(city: String, region: UserRegion?) -> [String: Any] {
        var body: [String: Any] = [
            "length": length, "width": width, "floors": floors, "floorHeights": heights, "floorHeight": heights.first ?? 2.8,
            "basement": ["on": basement, "height": basementHeight, "walls": basementWalls, "insulate": basementInsulate],
            "foundations": foundations, "foundation": foundations.first ?? "strip",
            "walls": walls, "wallThick": thickness, "slabs": slabs,
            "roof": roof, "roofCover": roofCover, "pitch": pitch, "roofInsulation": roofInsulation,
            "facade": facade, "facadeInsulation": ["material": facadeInsulation, "thickness": facadeInsulationThick],
            "sound": ["partitions": soundPartitions, "slabs": soundSlabs],
            "finish": finish, "city": city,
            "engineering": ["electric": electric, "water": water, "sewer": sewer, "heating": heating, "well": well],
            // Старый сервер читает только `vat` (22 % сверху), новый — `taxMode`.
            "options": ["vat": tax == .vatOnTop, "taxMode": tax.serverValue, "contingencyPct": contingency],
        ]
        if bathrooms > 0 { body["bathrooms"] = bathrooms }
        if let lat = region?.latitude, let lon = region?.longitude { body["lat"] = lat; body["lon"] = lon }
        // Область — для коэффициента города, которого нет в таблице сервера (как `RegionPriceFactor` на телефоне).
        if let region, !region.region.isEmpty, region.city.trimmingCharacters(in: .whitespacesAndNewlines) == city.trimmingCharacters(in: .whitespacesAndNewlines) {
            body["region"] = region.region
        }
        return body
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

enum HouseEstimateAPI {
    static func estimate(_ params: HouseParams, city: String, region: UserRegion?) async throws -> DocEstimateResult {
        try await post("v1/house/estimate", body: params.payload(city: city, region: region))
    }

    /// The parameter estimates (house, metal structures): computed on the server from the geometry and the weekly prices.
    static func post(_ path: String, body: [String: Any]) async throws -> DocEstimateResult {
        guard let base = AIServerConfig.marketURL else { throw DocEstimateError.noServer }
        var request = AIServerConfig.request(base, path, method: "POST", timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw DocEstimateError.server(AIErrorText.server(data, status: code))
        }
        return try JSONDecoder().decode(DocEstimateResult.self, from: data)
    }
}

struct HouseEstimateParamsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("houseParams.v1") private var saved = ""
    @State private var p = HouseParams()
    @State private var lengthText = "12"
    @State private var widthText = "10"
    @State private var busy = false
    @State private var error: String?
    @State private var result: DocEstimateResult?
    /// Последний расчёт: после возврата со сметы — «Кого позвать» и «Вызвать мастера» здесь же.
    @State private var lastResult: DocEstimateResult?
    @State private var aiSent = false
    @State private var sendingAI = false
    /// Оценка ИИ‑сметчика (ничего не списано): показываем цену и ждём «Запустить».
    @State private var aiQuote: (id: String, quote: DocEstimateQuote)?
    @State private var showQuote = false
    @FocusState private var focused: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HeroImageCard(image: Image("DemoPinesHero"), title: "Опишите дом — посчитаем всё",
                              subtitle: "Фундамент, стены, кровля, фасад и инженерия — по ценам вашего города",
                              tag: "Смета дома", height: 230)
                StepsBar(steps: ["Опишите дом", "Смета"], current: busy || result != nil ? 1 : 0,
                         hint: busy ? "считаем смету…" : "впишите размеры и выберите фундамент, стены и крышу — внизу «Рассчитать смету»")
                FeatureGuideCard(.houseEstimate)
                RegionChip()
                Text("Объёмы считаются по размерам дома: периметр, стены за вычетом окон, кровля по скатам, фундамент. Цены — реальные предложения вашего города, обновляются раз в неделю.")
                    .font(.subheadline).foregroundStyle(Theme.muted)

                ParamCard("Размеры и этажи", icon: "ruler.fill", palette: .blue) {
                    HStack(spacing: 12) {
                        numberField("Длина, м", text: $lengthText, id: "length")
                        numberField("Ширина, м", text: $widthText, id: "width")
                    }
                    if let note = sizeLimitNote {
                        Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.danger)
                    }
                    Stepper("Этажей: \(p.floors)", value: $p.floors, in: 1...3)
                    ForEach(0..<p.floors, id: \.self) { i in
                        HeightRow(title: String(format: "%lld этаж".tr, i + 1), value: $p.floorHeights[i])
                    }
                    Toggle("Цокольный этаж", isOn: $p.basement.animation(.snappy))
                    if p.basement {
                        HeightRow(title: "Цоколь".tr, value: $p.basementHeight)
                        OptionChips([("monolith", "Монолит"), ("fbs", "Блоки ФБС")], selection: $p.basementWalls, title: "Стены цоколя")
                        Text("ФБС — готовые бетонные блоки с завода: быстрее монолита, но нужен кран.").font(.caption).foregroundStyle(Theme.muted)
                        Toggle("Гидроизоляция, утепление и дренаж", isOn: $p.basementInsulate)
                    }
                    Text("Высота этажа — от пола до пола следующего, до 8 м: второй свет, гараж, мастерская.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Text(areaLine).font(.caption).foregroundStyle(Theme.muted)
                }
                ParamCard("Фундамент", icon: "square.stack.3d.down.right.fill", palette: .slate) {
                    MultiOptionChips(HouseOptions.foundation, selected: p.foundations) { p.toggleFoundation($0) }
                    Text("Можно сочетать: «сваи + плита», «сваи + лента», «лента + плита», «УШП на сваях».").font(.caption).foregroundStyle(Theme.muted)
                    Label(p.foundationHint.tr, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.ink)
                    Text("УШП — утеплённая плита с тёплым полом внутри. Буронабивные сваи — бетон, залитый в пробуренные скважины. Ростверк — балка, которая связывает сваи поверху.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    if p.needsRigidBase {
                        Label("Винтовые сваи и столбы не держат тяжёлые стены — добавьте плиту или ленту, выберите буронабивные сваи или лёгкие стены.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Theme.danger)
                    }
                }
                ParamCard("Стены", icon: "square.grid.3x3.fill", palette: .orange) {
                    OptionChips(HouseOptions.walls, selection: Binding(get: { p.walls }, set: { p.walls = $0; p.wallThick = 0 }))
                    OptionChips((HouseOptions.thickness[p.walls] ?? []).map { (String($0), String(format: "%lld мм".tr, $0)) },
                                selection: Binding(get: { String(p.thickness) }, set: { p.wallThick = Int($0) ?? 0 }), title: "Толщина стены")
                }
                if p.floors > 1 || p.basement { ParamCard("Межэтажные перекрытия", icon: "square.3.layers.3d", palette: .teal) { OptionChips(HouseOptions.slabs, selection: $p.slabs) } }
                ParamCard("Кровля", icon: "house.fill", palette: .blue) {
                    OptionChips(HouseOptions.roof, selection: Binding(get: { p.roof }, set: { p.setRoof($0) }))
                    if p.flatRoof {
                        OptionChips(HouseOptions.flatCover, selection: $p.roofCover, title: "Покрытие")
                    } else {
                        OptionChips(HouseOptions.roofCover, selection: $p.roofCover, title: "Покрытие")
                        Stepper("Уклон: \(Int(p.pitch))°", value: $p.pitch, in: (p.roof == "shed" ? 5 : 10)...60, step: 5)
                        OptionChips(HouseOptions.roofInsulation, selection: $p.roofInsulation, title: "Утепление")
                        Text((HouseOptions.roofInsulationNote[p.roofInsulation] ?? "").tr).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                ParamCard("Фасад", icon: "building.2.fill", palette: .amber) {
                    OptionChips(HouseOptions.facadeInsulation, selection: $p.facadeInsulation.animation(.snappy), title: "Утепление")
                    if p.facadeInsulation != "none" {
                        OptionChips(HouseOptions.insulationThick.map { (String($0), String(format: "%lld мм".tr, $0)) },
                                    selection: Binding(get: { String(p.facadeInsulationThick) }, set: { p.facadeInsulationThick = Int($0) ?? 100 }), title: "Толщина утеплителя")
                    }
                    OptionChips(HouseOptions.facade, selection: $p.facade, title: "Отделка фасада")
                    Label(HouseOptions.facadeNote(p).tr, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.ink)
                }
                ParamCard("Шумоизоляция", icon: "speaker.slash.fill", palette: .violet) {
                    Toggle("Перегородки", isOn: $p.soundPartitions)
                    if p.floors > 1 || p.basement { Toggle("Межэтажные перекрытия", isOn: $p.soundSlabs) }
                    Text("Минвата в перегородках, звукоизоляционный мат под стяжкой — тише между комнатами и этажами.").font(.caption).foregroundStyle(Theme.muted)
                }
                ParamCard("Отделка", icon: "paintbrush.pointed.fill", palette: .pink) {
                    OptionChips(HouseOptions.finish, selection: $p.finish)
                    Text((HouseOptions.finishNote[p.finish] ?? "").tr).font(.caption).foregroundStyle(Theme.muted)
                }
                ParamCard("Инженерия", icon: "bolt.fill", palette: .green) {
                    Toggle("Электрика", isOn: $p.electric)
                    Toggle("Водопровод", isOn: $p.water)
                    OptionChips(HouseOptions.sewer, selection: $p.sewer, title: "Канализация")
                    OptionChips(HouseOptions.heating, selection: $p.heating, title: "Отопление")
                    Toggle("Скважина на воду", isOn: $p.well)
                    Stepper(p.bathrooms == 0 ? "Санузлов: по площади" : "Санузлов: \(p.bathrooms)", value: $p.bathrooms, in: 0...6)
                }
                ParamCard("Налоги и резерв", icon: "percent", palette: .slate) {
                    taxPicker
                    Stepper("Непредвиденные: \(Int(p.contingency)) %", value: $p.contingency, in: 0...20)
                }

                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger) }
                if busy {
                    HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text("Считаем объёмы и цены…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
                        .frame(maxWidth: .infinity).padding(16).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)).shimmer()
                } else {
                    // Два пути расчёта — с пояснением и ценой: обычная смета бесплатно, ИИ‑сметчик — платно, цена до запуска.
                    PrimaryButton(title: "Рассчитать смету", icon: "sparkles") { Task { await calculate() } }
                        .opacity(canCalculate ? 1 : 0.5)
                        .maketDisabled(blockReason, dims: false)
                    if canCalculate {
                        Label("Бесплатно · по ценам вашего города", systemImage: "gift.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                    }
                    aiNote
                    if let lastResult, result == nil { HouseCrewSection(result: lastResult, title: houseTitle) { result = lastResult } }
                }
                // Как будет выглядеть дом с выбранными фасадом и кровлей — здесь же.
                HouseVisualCard(params: p)
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground(mesh: false)
        .navigationTitle("Смета дома").navigationBarTitleDisplayMode(.inline).featureIntro(.houseEstimate)
        .helperScreen("Смета дома", details: p.description)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .navigationDestination(item: $result) { r in DocEstimateResultView(result: r) }
        .onAppear(perform: load)
        .onChange(of: p) { _, new in if let data = try? JSONEncoder().encode(new) { saved = String(decoding: data, as: UTF8.self) } }
        .onChange(of: lengthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.length = min(x, 40) } }
        .onChange(of: widthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.width = min(x, 30) } }
        .confirmationDialog("Точный расчёт ИИ‑сметчиком", isPresented: $showQuote, titleVisibility: .visible) {
            Button("Запустить") { Task { await confirmAI() } }
            Button("Отмена", role: .cancel) { aiQuote = nil }
        } message: { Text(quoteMessage) }
        .task { await store.ensureRegion() }
    }

    /// До отправки — что это и сколько стоит; после — где появится результат и ссылка туда.
    @ViewBuilder private var aiNote: some View {
        if aiSent {
            Label("Готово через 10–30 минут — пришлём уведомление. Смета появится в «Смета по документам».", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Theme.success)
            NavigationLink { DocEstimateHubView() } label: { SecondaryActionLabel(title: "Открыть «Смета по документам»", icon: "doc.text") }
                .buttonStyle(PremiumPressStyle())
        } else {
            MaketChoiceCard(symbol: "doc.text.magnifyingglass", title: "Точный расчёт ИИ‑сметчиком",
                            detail: "Пересчитает дом по описанию с поиском цен под ваш объект. Готово через 10–30 минут — в «Смета по документам». Точную цену покажем до запуска.",
                            badge: "ИИ", badgeKind: .assistant,
                            disabledReason: sendingAI ? "Считаем позиции и цену…" : blockReason,
                            priceKind: "smeta", palette: .blue) {
                Task { await sendToAI() }
            }
        }
    }

    /// Почему расчёт недоступен — простыми словами; nil — можно считать.
    private var blockReason: String? {
        if p.needsRigidBase { return "Под эти стены нужен другой фундамент — смотрите подсказку в «Фундаменте»." }
        if !canCalculate { return "Впишите длину и ширину дома — от 4 м." }
        return nil
    }

    private var areaLine: String {
        var line = String(format: "Площадь дома %@ м² · на участке займёт %@ м²".tr, CalculationEngine.format(p.area), CalculationEngine.format(p.length * p.width))
        if p.basement { line += " · " + String(format: "цоколь %@ м²".tr, CalculationEngine.format(p.basementArea)) }
        return line
    }

    /// «Дом 12×10 м, 2 эт.» — заголовок задания мастеру.
    private var houseTitle: String {
        String(format: "Дом %@×%@ м, этажей: %lld".tr, CalculationEngine.format(p.length), CalculationEngine.format(p.width), p.floors)
    }

    private var canCalculate: Bool {
        (CalculationEngine.parse(lengthText) ?? 0) >= 4 && (CalculationEngine.parse(widthText) ?? 0) >= 4 && !p.needsRigidBase
    }

    private func load() {
        if let data = saved.data(using: .utf8), let old = try? JSONDecoder().decode(HouseParams.self, from: data) { p = old }
        lengthText = CalculationEngine.format(p.length); widthText = CalculationEngine.format(p.width)
    }

    private func calculate() async {
        focused = nil; busy = true; error = nil
        defer { busy = false }
        do {
            result = try await HouseEstimateAPI.estimate(p, city: store.projectCity, region: store.userRegion)
            lastResult = result
            Haptics.success()
            store.track("house_estimate")
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось посчитать. Проверьте интернет и попробуйте ещё раз."
        }
    }

    /// Размеры больше 40 × 30 м считаются как 40 × 30 — сказать об этом, а не обрезать молча.
    private var sizeLimitNote: String? {
        let length = CalculationEngine.parse(lengthText) ?? 0, width = CalculationEngine.parse(widthText) ?? 0
        guard length > 40 || width > 30 else { return nil }
        return "Смета дома считает до 40 × 30 м — расчёт идёт по 40 × 30. Для большего здания — «Смета по документам».".tr
    }

    private var aiTitle: String { "Дом \(CalculationEngine.format(p.length))×\(CalculationEngine.format(p.width))" }
    private var aiOptions: DocEstimateResult.Options {
        .init(vat: p.tax == .vatOnTop, vatPct: p.tax.rate > 0 ? p.tax.rate : 22, deliveryPct: 0,
              contingencyPct: p.contingency, deliveryMode: "lines", taxMode: p.tax.serverValue)
    }

    /// Сначала бесплатная оценка (сколько позиций и кредитов), списание — только после «Запустить» в подтверждении.
    private func sendToAI() async {
        // Второе нажатие, пока запрос уходит, не должно создавать вторую задачу.
        guard !sendingAI else { return }
        sendingAI = true
        defer { sendingAI = false }
        focused = nil; error = nil
        do {
            switch try await DocEstimateCenter.shared.quote(title: aiTitle, city: store.projectCity, text: p.description, docs: [], options: aiOptions) {
            case .quoted(let id, let quote):
                aiQuote = (id, quote)
                showQuote = true
            case .started:
                // Старый сервер без оценок сразу запустил расчёт.
                aiSent = true
                Haptics.success()
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось отправить. Попробуйте ещё раз."
        }
    }

    private func confirmAI() async {
        guard let pending = aiQuote, !sendingAI else { return }
        sendingAI = true
        defer { sendingAI = false }
        do {
            try await DocEstimateCenter.shared.confirm(pending.id, title: aiTitle, options: aiOptions)
            aiQuote = nil
            aiSent = true
            Haptics.success()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось запустить. Попробуйте ещё раз."
        }
    }

    private var quoteMessage: String {
        guard let quote = aiQuote?.quote else { return "" }
        if let pack = quote.packCredits {
            return pack == 0 ? "Расчёт покрывает ваш пакет смет.".tr
                : String(format: "Из пакета смет и ещё около %lld кредитов.".tr, pack)
        }
        let top = max(quote.maxCredits, quote.credits)
        return String(format: "Позиций: %lld. Около %lld кредитов, не больше %lld — итог по факту, лишнее вернётся.".tr, quote.positions, quote.credits, top)
    }

    private func numberField(_ title: String, text: Binding<String>, id: String) -> some View {
        NumberInputField(title: title, text: text, id: id, focused: $focused)
    }

    /// Налоги вместо переключателя НДС: самозанятый, УСН с НДС 5 / 7 %, НДС 22 % сверху или в том числе.
    private var taxPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Налоги").foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Picker("Налоги", selection: Binding(get: { p.tax }, set: { mode in
                    p.taxMode = mode.rawValue
                    p.vat = mode == .vatOnTop
                }).animation()) {
                    ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.accent)
            }
            Text(p.tax.estimateHint.tr).font(.caption).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// После расчёта дома: итог со ссылкой на смету, «Кого позвать» по специальностям и «Вызвать мастера» на весь дом.
struct HouseCrewSection: View {
    let result: DocEstimateResult
    let title: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { Haptics.tap(); open() } label: {
                HStack(spacing: 12) {
                    GradientIconTile("doc.text.fill", palette: .green, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Смета готова").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(CalculationEngine.money(result.totals.typical.total)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .padding(14)
                .softCard(radius: 20)
            }
            .buttonStyle(PremiumCardPressStyle())
            WhoToCallCard(scopes: CrewScopes.from(doc: result, title: title), city: result.city)
            CallMasterButton(scope: wholeScope)
        }
    }

    /// Весь дом одной бригаде: разделы сметы с объёмами работ, без цен.
    private var wholeScope: WorkScope {
        let lines = result.sections.map { ScopeLine(name: $0.title, quantity: nil, unit: "") }
        return WorkScope(trade: .general, title: title, lines: lines, place: result.city.isEmpty ? nil : result.city)
    }
}

/// Высота этажа: ползунок 2,2…8 м с шагом 10 см и кнопки «−/+» для точной подстройки.
struct HeightRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 2.2...8.0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Button { set(value - 0.1) } label: { Image(systemName: "minus.circle.fill") }.disabled(value <= range.lowerBound + 0.001)
                    .accessibilityLabel(Text(String(format: "Уменьшить: %@".tr, title)))
                Text(Units.length(value, digits: 1)).font(.subheadline.weight(.semibold)).monospacedDigit().frame(minWidth: 56)
                    .accessibilityHidden(true)
                Button { set(value + 0.1) } label: { Image(systemName: "plus.circle.fill") }.disabled(value >= range.upperBound - 0.001)
                    .accessibilityLabel(Text(String(format: "Увеличить: %@".tr, title)))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.orange)
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range, step: 0.1).tint(Theme.orange)
                .accessibilityLabel(title).accessibilityValue(Units.length(value, digits: 1))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: set(value + 0.1)
                    case .decrement: set(value - 0.1)
                    @unknown default: break
                    }
                }
        }
    }

    private func set(_ v: Double) { value = min(range.upperBound, max(range.lowerBound, (v * 10).rounded() / 10)); Haptics.tap() }
}

/// Несколько вариантов сразу (фундамент: «сваи + плита»).
struct MultiOptionChips: View {
    let options: [(String, String)]
    let selected: [String]
    let toggle: (String) -> Void
    init(_ options: [(String, String)], selected: [String], toggle: @escaping (String) -> Void) { self.options = options; self.selected = selected; self.toggle = toggle }

    var body: some View {
        ChipFlow(spacing: 8) {
            ForEach(options, id: \.0) { option in
                let on = selected.contains(option.0)
                Button { withAnimation(.snappy) { toggle(option.0) }; Haptics.tap() } label: {
                    HStack(spacing: 5) {
                        if on { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                        Text(option.1.tr).font(.subheadline.weight(on ? .semibold : .regular))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    .background(on ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
                    .shadow(color: Theme.accent.opacity(on ? 0.25 : 0), radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Chips that wrap onto the next line instead of running off the screen.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Shared pieces of the parameter screens

struct ParamCard<Content: View>: View {
    let title: String
    var icon: String? = nil
    var palette: IconPalette = .green
    @ViewBuilder var content: Content
    init(_ title: String, icon: String? = nil, palette: IconPalette = .green, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.palette = palette; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let icon { GradientIconTile(icon, palette: palette, size: 36) }
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            }
            content
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

struct OptionChips: View {
    let options: [(String, String)]
    @Binding var selection: String
    var title: String?
    init(_ options: [(String, String)], selection: Binding<String>, title: String? = nil) { self.options = options; _selection = selection; self.title = title }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title.tr).font(.caption).foregroundStyle(Theme.muted) }
            ChipFlow(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    let on = selection == option.0
                    Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = option.0 }; Haptics.selection() } label: {
                        Text(option.1.tr).font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .background(on ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
                            .shadow(color: Theme.accent.opacity(on ? 0.25 : 0), radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

struct NumberInputField: View {
    let title: String
    @Binding var text: String
    let id: String
    var focused: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.caption).foregroundStyle(Theme.muted)
            TextField("0", text: $text).keyboardType(.decimalPad).focused(focused, equals: id)
                .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).padding(12).fieldSurface(14)
        }
    }
}
