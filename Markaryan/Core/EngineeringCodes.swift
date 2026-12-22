import Foundation

// MARK: - Нормы по стране
// Схема строится одинаково — точки по мебели, трассы, щит, — а группы, автоматы, сечения, защита от утечки, зоны
// ванной, расстановка розеток, уклоны и воздухообмен берутся из набора норм страны объекта: Россия (ПУЭ, СП, ГОСТ Р),
// ЕС (IEC 60364, EN), Испания (REBT), США (NEC, IPC, ASHRAE), Китай (GB). Где пункт нормы известен точно — «норма»,
// где это практика или укрупнённый расчёт — «рекомендация».

/// Набор норм.
enum EngStandard: String, CaseIterable, Codable, Hashable {
    case ru, iec, es, us, cn

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .ru: return "Россия — ПУЭ, СП, ГОСТ Р"
        case .iec: return "ЕС — IEC 60364, EN"
        case .es: return "Испания — REBT, CTE"
        case .us: return "США — NEC, IPC"
        case .cn: return "Китай — GB"
        }
    }

    /// Коротко — для подписи под схемой: «ПУЭ», «IEC», «REBT», «NEC», «GB».
    var short: String {
        switch self {
        case .ru: return "ПУЭ"
        case .iec: return "IEC"
        case .es: return "REBT"
        case .us: return "NEC"
        case .cn: return "GB"
        }
    }

    /// Страны ЕС, ЕЭЗ, Великобритания и Швейцария: базовые правила IEC 60364 (у каждой — свои национальные добавки).
    static let europe: Set<String> = ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT",
                                      "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "SE", "IS", "LI", "NO", "GB", "CH"]

    /// Выбор по стране (объекта или устройства), иначе по языку: русский — Россия, испанский — Испания, китайский — Китай,
    /// остальные — IEC. Страны ЕАЭС, где действуют ПУЭ и СП, — российский набор.
    static func detect(region: String?, language: String) -> EngStandard {
        if let region = region?.uppercased(), !region.isEmpty {
            switch region {
            case "RU", "BY", "KZ", "KG", "AM": return .ru
            case "ES": return .es
            case "US": return .us
            case "CN": return .cn
            default: if europe.contains(region) { return .iec }
            }
        }
        let lang = language.lowercased()
        if lang.hasPrefix("ru") { return .ru }
        if lang.hasPrefix("es") { return .es }
        if lang.hasPrefix("zh") { return .cn }
        return .iec
    }
}

/// Параметры расчёта и проверки по набору норм.
struct EngRules {
    let standard: EngStandard

    init(_ standard: EngStandard) { self.standard = standard }

    /// Напряжение групп, В: 230 — Россия, ЕС, Испания, Китай; 120 — США (мощные приборы — 240 В, два полюса).
    var voltage: Double { standard == .us ? 120 : 230 }

    /// Линия группы: автомат, характеристика, сечение (мм²), кабель, полюса, напряжение.
    struct Line: Equatable {
        var breaker: Int
        var curve: String
        var section: Double
        var cable: String
        var poles = 1
        var voltage: Double
    }

    /// Сечения проводников США в мм²: 14 AWG — 2,08, 12 AWG — 3,31, 10 AWG — 5,26, 8 AWG — 8,37.
    static let awg14 = 2.08, awg12 = 3.31, awg10 = 5.26, awg8 = 8.37

    func line(_ duty: EngCircuit.Duty) -> Line {
        switch standard {
        case .ru:
            let (breaker, section): (Int, Double) = duty == .lighting ? (10, 1.5) : (duty == .hob ? (32, 6) : (16, 2.5))
            return Line(breaker: breaker, curve: "C", section: section, cable: EngElectric.cable(section), voltage: 230)
        case .iec:
            let (breaker, section): (Int, Double) = duty == .lighting ? (10, 1.5) : (duty == .hob ? (32, 6) : (16, 2.5))
            return Line(breaker: breaker, curve: "C", section: section, cable: "Cu 3×" + EngRules.decimal(section) + " mm²", voltage: 230)
        case .es:
            // REBT ITC‑BT‑25, табл. 1: C1 — 10 А, 1,5 мм²; C2, C5 — 16 А, 2,5 мм²; C3 — 25 А, 6 мм²; C4 — 20 А, 4 мм²;
            // C8 (отопление) и C9 (кондиционер) — 25 А, 6 мм².
            let pair: (breaker: Int, section: Double)
            switch duty {
            case .lighting: pair = (10, 1.5)
            case .sockets, .kitchen, .bathroom: pair = (16, 2.5)
            case .hob, .oven, .floorHeating, .airConditioner: pair = (25, 6)
            case .dishwasher, .washer, .boiler: pair = (20, 4)
            }
            return Line(breaker: pair.breaker, curve: "C", section: pair.section, cable: "H07V‑K 3×" + EngRules.decimal(pair.section) + " mm²", voltage: 230)
        case .us:
            // NEC 210.11(C) и 240.4(D): свет — 15 А (14 AWG), розетки, кухня, ванная, прачечная — 20 А (12 AWG);
            // 240 В: варочная — 40 А (8 AWG), духовка и водонагреватель — 30 А (10 AWG), кондиционер — 20 А (12 AWG).
            switch duty {
            case .lighting: return Line(breaker: 15, curve: "", section: EngRules.awg14, cable: "NM‑B 14/2", voltage: 120)
            case .sockets, .kitchen, .bathroom, .washer, .dishwasher, .floorHeating:
                return Line(breaker: 20, curve: "", section: EngRules.awg12, cable: "NM‑B 12/2", voltage: 120)
            case .hob: return Line(breaker: 40, curve: "", section: EngRules.awg8, cable: "NM‑B 8/3", poles: 2, voltage: 240)
            case .oven: return Line(breaker: 30, curve: "", section: EngRules.awg10, cable: "NM‑B 10/3", poles: 2, voltage: 240)
            case .boiler: return Line(breaker: 30, curve: "", section: EngRules.awg10, cable: "NM‑B 10/2", poles: 2, voltage: 240)
            case .airConditioner: return Line(breaker: 20, curve: "", section: EngRules.awg12, cable: "NM‑B 12/2", poles: 2, voltage: 240)
            }
        case .cn:
            // GB 50096: ответвления — медь не меньше 2,5 мм²; номиналы — практика (рекомендация).
            let pair: (breaker: Int, section: Double)
            switch duty {
            case .lighting, .sockets, .dishwasher, .washer, .floorHeating, .oven: pair = (16, 2.5)
            case .kitchen, .bathroom, .boiler, .airConditioner: pair = (20, 4)
            case .hob: pair = (32, 6)
            }
            return Line(breaker: pair.breaker, curve: "C", section: pair.section, cable: "BV 3×" + EngRules.decimal(pair.section) + " mm²", voltage: 230)
        }
    }

    /// Защита группы от утечки.
    enum Guard: Equatable {
        /// Только автомат.
        case none
        /// За групповым УЗО (дифференциальным выключателем).
        case groupRCD
        /// Дифавтомат с током утечки, мА (в США — автомат GFCI, 5 мА).
        case rcbo(Int)
    }

    func guardFor(_ duty: EngCircuit.Duty, wet: Bool) -> Guard {
        switch standard {
        case .ru, .iec:
            if duty == .lighting && !wet { return .none }
            if wet || duty == .hob || duty.wet { return .rcbo(30) }
            return .groupRCD
        case .es:
            // ITC‑BT‑25: все цепи жилья — за дифференциальными выключателями 30 мА.
            return .groupRCD
        case .us:
            // NEC 210.8: ванные, кухня, прачечная, посудомоечная машина, тёплый пол — GFCI.
            if needsGFCI(duty) || (wet && duty == .sockets) { return .rcbo(5) }
            return .none
        case .cn:
            // GB 50096: розеточные группы — с УЗО, кроме настенного сплит‑кондиционера; ванная — все цепи.
            if duty == .lighting { return wet ? .rcbo(30) : .none }
            if duty == .airConditioner { return .none }
            return .rcbo(30)
        }
    }

    /// США, NEC 210.12(A): AFCI на группах 120 В жилых комнат, кухни, коридоров и прачечной.
    func afci(_ duty: EngCircuit.Duty) -> Bool {
        standard == .us && [.lighting, .sockets, .kitchen, .washer, .dishwasher].contains(duty)
    }

    /// Нужен ли GFCI (США) по назначению группы.
    func needsGFCI(_ duty: EngCircuit.Duty) -> Bool {
        standard == .us && [.bathroom, .kitchen, .washer, .dishwasher, .floorHeating].contains(duty)
    }

    /// Нужна ли защита от утечки группе по назначению (без учёта мокрых комнат).
    func needsLeakage(_ duty: EngCircuit.Duty) -> Bool {
        switch standard {
        case .ru, .iec: return [.sockets, .kitchen, .bathroom, .oven, .airConditioner, .hob, .dishwasher, .washer, .boiler, .floorHeating].contains(duty)
        case .es: return true
        case .us: return needsGFCI(duty)
        case .cn: return duty != .lighting && duty != .airConditioner
        }
    }

    /// Розеток на группу, светильников на группу, групп на одно УЗО.
    var socketsPerGroup: Int { standard == .es ? 20 : 10 }
    var wetSocketsPerGroup: Int { standard == .es ? 6 : 10 }
    var lightsPerGroup: Int { standard == .es ? 30 : (standard == .us ? 12 : 20) }
    var groupsPerRCD: Int { standard == .es ? 5 : 3 }

    /// Три фазы в доме — Россия и ЕС; в Испании, США и Китае жильё обычно на одной фазе (в США — 120/240 В).
    func phases(house: Bool) -> Int { house && (standard == .ru || standard == .iec) ? 3 : 1 }

    /// Реле напряжения на вводе — практика России.
    var voltageRelay: Bool { standard == .ru }

    /// Разрешённая мощность по умолчанию, кВт.
    func allowedPower(house: Bool, electricHob: Bool, heavy: Bool) -> Double {
        switch standard {
        case .ru, .iec: return house ? 15 : (electricHob ? 10 : 7)
        // ITC‑BT‑10: базовая электрификация — 5 750 Вт, повышенная (отопление, кондиционер, большой дом) — 9 200 Вт.
        case .es: return heavy || house ? 9.2 : 5.75
        // Ввод 100 А (квартира) или 200 А (дом) на 240 В.
        case .us: return house ? 48 : 24
        case .cn: return house ? 12 : 8
        }
    }

    /// Вводной автомат по мощности, А.
    func mainBreaker(_ kilowatts: Double, phases: Int) -> Int {
        switch standard {
        case .us:
            let amps = kilowatts * 1000 / 240
            return [100, 125, 150, 200, 225].first { Double($0) >= amps - 1e-9 } ?? 200
        case .es:
            let amps = kilowatts * 1000 / 230
            return [25, 32, 40, 50, 63].first { Double($0) >= amps - 1e-9 } ?? 63
        default:
            let amps = phases == 3 ? kilowatts * 1000 / (sqrt(3) * 400) : kilowatts * 1000 / 230
            return EngElectric.standard(amps)
        }
    }

    /// Длительно допустимый ток, А: в США — по NEC 240.4(D) (14 AWG — 15 А, 12 AWG — 20 А, 10 AWG — 30 А; 8 AWG NM‑B — 40 А),
    /// в остальных — медь в трубе по таблицам ПУЭ и IEC 60364‑5‑52.
    func ampacity(_ section: Double) -> Int {
        guard standard == .us else { return EngElectric.ampacity(section) }
        switch section {
        case ..<2.5: return 15
        case ..<4: return 20
        case ..<6: return 30
        case ..<10: return 40
        default: return 55
        }
    }

    /// Типовые размеры корпуса щита: модули DIN или места (spaces) щита США.
    var enclosures: [Int] { standard == .us ? [12, 20, 24, 30, 40, 42, 60] : EngPanel.sizes }

    // MARK: Ванная

    /// США: розетки — не ближе 0,9 м по горизонтали к ванне или душу до высоты 2,5 м над бортом (NEC 406.9(C)).
    static let usBathReach = 0.9
    static let usBathHeight = 2.5

    // MARK: Розетки вдоль стен (США)

    /// NEC 210.52(A): от любой точки стены до розетки — не больше 1,8 м; стена от 0,6 м — с розеткой.
    var wallSpacing: Double? { standard == .us ? 1.8 : nil }
    static let shortWall = 0.6
    /// NEC 210.52(C): над столешницей до розетки — не больше 0,6 м.
    var counterSpacing: Double? { standard == .us ? 0.6 : nil }

    // MARK: Канализация и вентиляция

    /// Наименьший уклон канализации по диаметру, доли: США — IPC 704.1 (до 65 мм — 2 %, больше — 1 %);
    /// остальные — значения СП 30.13330 (для ЕС, Испании и Китая — как рекомендация).
    func minSlope(diameter: Int) -> Double {
        if standard == .us { return diameter <= 65 ? 0.02 : 0.01 }
        return diameter <= 50 ? 0.03 : 0.02
    }

    /// Вытяжка, м³/ч: США — ASHRAE 62.2 (кухня 100 cfm, ванная 50 cfm); остальные — по СП 54 (кухня 60, с газом 90,
    /// санузел 25, совмещённый — 50).
    func exhaust(kitchen: Bool, gas: Bool, combined: Bool) -> Double {
        if standard == .us { return kitchen ? 170 : 85 }
        if kitchen { return gas ? 90 : 60 }
        return combined ? 50 : 25
    }

    // MARK: Подписи групп (Испания: цепи C1–C9)

    /// Цепь REBT для группы: «C1 — освещение» и т. д.; nil — подпись как в России.
    func spanishLabel(_ duty: EngCircuit.Duty) -> (key: String, label: String)? {
        guard standard == .es else { return nil }
        switch duty {
        case .lighting: return ("c1", "C1 — освещение")
        case .sockets: return ("c2", "C2 — розетки")
        case .hob, .oven: return ("c3", "C3 — плита и духовка")
        case .washer, .dishwasher, .boiler: return ("c4", "C4 — стиральная, посудомоечная, водонагреватель")
        case .kitchen, .bathroom: return ("c5", "C5 — розетки ванной и кухни")
        case .floorHeating: return ("c8", "C8 — отопление")
        case .airConditioner: return ("c9", "C9 — кондиционер")
        }
    }

    /// Испания: расчётная мощность цепи, кВт (ITC‑BT‑25, табл. 1 — ориентир).
    func spanishPower(_ key: String) -> Double? {
        switch key {
        case "c2": return 2.0
        case "c3": return 5.4
        case "c4": return 4.0
        case "c5": return 2.0
        default: return nil
        }
    }

    static func decimal(_ value: Double) -> String {
        let text = abs(value - value.rounded()) < 1e-9 ? String(Int(value.rounded())) : String(format: "%.1f", value)
        return text.replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Ссылки на нормы по стране

extension EngNorms {
    private static func n(_ id: String, _ document: String, _ clause: String?, _ status: EngNorm.Status, _ rule: String) -> EngNorm {
        EngNorm(id: id, document: document, clause: clause, status: status, rule: rule)
    }

    // Общие тексты для стран, где схема берёт ориентир из российских значений.
    static let riserGeneral = "Общие стояки и ответвления дома — менять только по согласованию с управляющей организацией."
    static let gasGeneral = "Газовое оборудование и трубы подключает только газовая служба или сертифицированный газовщик."
    static let heatGeneral = "Мощность радиаторов — около 100 Вт на 1 м²; точно — по расчёту теплопотерь."
    static let slopeGeneral = "Уклон канализации — по местным нормам; схема закладывает 0,03 для Ø40–50 и 0,02 для Ø75–110."
    static let ventGeneral = "Воздухообмен — по местным нормам; схема закладывает вытяжку 60 м³/ч из кухни (90 — с газовой плитой) и 25–50 м³/ч из санузла."

    // Нормы США и Китая без российского аналога.
    static let afci = EngNorm(id: "nec-210.12", document: "NEC", clause: "210.12(A)", status: .norm,
                              rule: "AFCI — на группах 120 В 15–20 А жилых комнат, кухни, коридоров и прачечной.")
    static let wallReceptacles = EngNorm(id: "nec-210.52a", document: "NEC", clause: "210.52(A)", status: .norm,
                                         rule: "Вдоль стен жилых комнат розетки ставят так, чтобы от любой точки стены до розетки было не больше 1,8 м; стена от 0,6 м — с розеткой.")
    static let counterReceptacles = EngNorm(id: "nec-210.52c", document: "NEC", clause: "210.52(C)", status: .norm,
                                            rule: "Над столешницей от любой точки до розетки — не больше 0,6 м; участок столешницы от 0,3 м — с розеткой.")
    static let spanishSockets = EngNorm(id: "rebt-sockets", document: "REBT ITC‑BT‑25", clause: nil, status: .recommendation,
                                        rule: "Розеток не меньше: гостиная и спальня — одна на 6 м², но не меньше трёх; ванная — одна; над кухонной столешницей — три.")
    static let chineseSplash = EngNorm(id: "gb-50096-splash", document: "GB 50096", clause: nil, status: .norm,
                                       rule: "Розетки кухни и ванной — брызгозащищённые; розетки ниже 1,8 м — с защитными шторками.")
    static let chineseSockets = EngNorm(id: "gb-50096-sockets", document: "GB 50096", clause: nil, status: .recommendation,
                                        rule: "Розеток не меньше: гостиная — три блока, спальня — два, кухня — два, ванная — один; отдельные — под стиральную машину, холодильник, вытяжку и кондиционер.")

    /// Тот же смысл правила в наборе страны: документ, пункт, статус и текст. Своего пункта нет — правило остаётся
    /// ориентиром («рекомендация»).
    static func localized(_ norm: EngNorm?, _ standard: EngStandard) -> EngNorm? {
        guard let norm else { return nil }
        guard standard != .ru else { return norm }
        if let mapped = catalog(standard)[norm.id] { return mapped }
        return EngNorm(id: norm.id, document: "Практика монтажа", clause: nil, status: .recommendation, rule: norm.rule)
    }

    /// Все правила набора — для справки «Нормы и как считаем».
    static func list(for standard: EngStandard) -> [EngNorm] {
        guard standard != .ru else { return EngNorms.all }
        var out: [EngNorm] = []
        var seen = Set<String>()
        for norm in EngNorms.all.compactMap({ localized($0, standard) }) + extras(standard) where !seen.contains(norm.id) {
            seen.insert(norm.id)
            out.append(norm)
        }
        return out
    }

    /// Правила набора без российского аналога.
    static func extras(_ standard: EngStandard) -> [EngNorm] {
        switch standard {
        case .us: return [afci, wallReceptacles, counterReceptacles]
        case .es: return [spanishSockets]
        case .cn: return [chineseSplash, chineseSockets]
        case .ru, .iec: return []
        }
    }

    /// Соответствие российских правил правилам страны (по id российского правила).
    static func catalog(_ standard: EngStandard) -> [String: EngNorm] {
        var out: [String: EngNorm] = [:]
        func put(_ norm: EngNorm) { out[norm.id] = norm }
        let practice = "Практика монтажа"
        switch standard {
        case .ru:
            for norm in EngNorms.all { put(norm) }
        case .iec:
            put(n(socketRCD.id, "IEC 60364‑4‑41", "411.3.3", .norm, "Розетки до 32 А — с дополнительной защитой УЗО на ток не более 30 мА."))
            put(n(bathZones.id, "IEC 60364‑7‑701", nil, .norm, bathZones.rule))
            put(n(bathIP.id, "IEC 60364‑7‑701", nil, .norm, bathIP.rule))
            put(n(bathRCD.id, "IEC 60364‑7‑701", nil, .norm, bathRCD.rule))
            put(n(breakerCable.id, "IEC 60364‑4‑43", "433.1", .norm, breakerCable.rule))
            put(n(floorHeating.id, "IEC 60364‑7‑753", nil, .recommendation, floorHeating.rule))
            put(n(sewerSlope.id, "EN 12056‑2", nil, .recommendation, slopeGeneral))
            put(n(heatPower.id, "EN 12831", nil, .recommendation, heatGeneral))
            put(n(ventRates.id, "EN 16798‑1", nil, .recommendation, ventGeneral))
            put(n(riserProperty.id, practice, nil, .recommendation, riserGeneral))
            put(n(gasWorks.id, practice, nil, .recommendation, gasGeneral))
        case .es:
            let differential = n(socketRCD.id, "REBT ITC‑BT‑25", nil, .norm,
                                 "Все цепи жилья — за дифференциальными выключателями 30 мА, не больше пяти цепей на один.")
            put(differential)
            put(n(wetAppliances.id, "REBT ITC‑BT‑25", nil, .norm, differential.rule))
            put(n(bathZones.id, "REBT ITC‑BT‑27", nil, .norm, bathZones.rule))
            put(n(bathIP.id, "REBT ITC‑BT‑27", nil, .norm, bathIP.rule))
            put(n(bathRCD.id, "REBT ITC‑BT‑25; ITC‑BT‑27", nil, .norm, bathRCD.rule))
            put(n(breakerCable.id, "REBT ITC‑BT‑19", nil, .norm, breakerCable.rule))
            put(n(cableSizes.id, "REBT ITC‑BT‑25", nil, .norm,
                  "Цепи жилья: C1 свет — 10 А, 1,5 мм²; C2 розетки — 16 А, 2,5 мм²; C3 плита и духовка — 25 А, 6 мм²; C4 стиральная и посудомоечная машины, водонагреватель — 20 А, 4 мм²; C5 розетки ванной и кухни — 16 А, 2,5 мм²."))
            put(n(groupSize.id, "REBT ITC‑BT‑25", nil, .norm,
                  "Точек на цепь не больше: C1 — 30, C2 — 20, C5 — 6; дифференциальный выключатель — не больше чем на пять цепей."))
            put(n(dedicatedLines.id, "REBT ITC‑BT‑25", nil, .norm,
                  "Плита и духовка — цепь C3; стиральная, посудомоечная машины и водонагреватель — C4; электроотопление — C8; кондиционер — C9."))
            put(n(panelPlace.id, "REBT ITC‑BT‑17", nil, .norm, "Щит — у входа в жильё, на высоте от 1,4 до 2 м."))
            put(n(sewerSlope.id, "CTE DB HS 5", nil, .recommendation, slopeGeneral))
            put(n(ventRates.id, "CTE DB HS 3", nil, .recommendation, ventGeneral))
            put(n(heatPower.id, "Укрупнённый расчёт", nil, .recommendation, heatGeneral))
            put(n(riserProperty.id, practice, nil, .recommendation, riserGeneral))
            put(n(gasWorks.id, practice, nil, .recommendation, gasGeneral))
            put(spanishSockets)
        case .us:
            put(n(socketRCD.id, "NEC", "210.8(A)", .norm, "GFCI — на розетках ванных, кухни, прачечной, гаража, улицы и в пределах 1,8 м от мойки."))
            put(n(wetAppliances.id, "NEC", "210.8(A), 210.8(D)", .norm, "Стиральная и посудомоечная машины — с GFCI."))
            put(n(bathZones.id, "NEC", "406.9(C), 404.4(C)", .norm,
                  "Розетки — не ближе 0,9 м по горизонтали к ванне или душу до высоты 2,5 м над бортом; выключатели — не внутри ванны и душа."))
            put(n(bathIP.id, "NEC", "410.10(D)", .norm, "Светильники над ванной и душем до высоты 2,5 м — для влажных помещений, под струями воды — для мокрых."))
            put(n(bathRCD.id, "NEC", "210.8(A), 210.11(C)(3)", .norm, "Розетки ванных — с GFCI, на отдельной группе 20 А."))
            put(n(breakerCable.id, "NEC", "240.4(D)", .norm, "Медь: 14 AWG — не больше 15 А, 12 AWG — не больше 20 А, 10 AWG — не больше 30 А."))
            put(n(cableSizes.id, "NEC", "210.11(C)", .norm,
                  "Кухня — не меньше двух групп 20 А для розеток столешницы, ванные и прачечная — по группе 20 А; плита, духовка и водонагреватель — 240 В."))
            put(n(groupSize.id, practice, nil, .recommendation, "На группу 15–20 А — обычно до 8–10 розеток."))
            put(n(panelPlace.id, "NEC", "110.26, 240.24", .norm, "Перед щитом — свободное место 0,9 м; щит не ставят в ванной и в шкафу для одежды."))
            put(n(floorHeating.id, "NEC", "424.44(G)", .norm, "Электрический тёплый пол в ванной и на кухне — с GFCI."))
            put(n(sewerSlope.id, "IPC", "704.1", .norm, "Канализация до 2½″ (65 мм) — уклон не меньше 2 %, от 3″ (75 мм) — не меньше 1 %."))
            put(n(ventRates.id, "ASHRAE 62.2", nil, .norm, "Местная вытяжка: кухня — 100 cfm (170 м³/ч), ванная — 50 cfm (85 м³/ч), при работе по включению."))
            put(n(heatPower.id, "Укрупнённый расчёт", nil, .recommendation, heatGeneral))
            put(n(riserProperty.id, practice, nil, .recommendation, riserGeneral))
            put(n(gasWorks.id, "NFPA 54", nil, .recommendation, gasGeneral))
            for norm in [afci, wallReceptacles, counterReceptacles] { put(norm) }
        case .cn:
            put(n(socketRCD.id, "GB 50096", nil, .norm, "Розеточные группы — с УЗО, кроме розетки настенного сплит‑кондиционера."))
            put(n(wetAppliances.id, "GB 50096", nil, .norm, "Розеточные группы — с УЗО, кроме розетки настенного сплит‑кондиционера."))
            put(n(bathZones.id, "GB/T 16895.13 (IEC 60364‑7‑701)", nil, .norm, bathZones.rule))
            put(n(bathIP.id, "GB/T 16895.13 (IEC 60364‑7‑701)", nil, .norm, bathIP.rule))
            put(n(bathRCD.id, "GB/T 16895.13 (IEC 60364‑7‑701)", nil, .norm, bathRCD.rule))
            put(n(breakerCable.id, "GB 50054", nil, .norm, breakerCable.rule))
            put(n(cableSizes.id, "GB 50096", nil, .norm, "Медь: ответвления в квартире — не меньше 2,5 мм², ввод — не меньше 10 мм²."))
            put(n(dedicatedLines.id, "GB 50096", nil, .recommendation, "Свет, розетки, кухня, ванная и кондиционеры — отдельными группами."))
            put(n(panelPlace.id, "GB 50096", nil, .norm, "Вводной автомат квартиры отключает и фазу, и ноль."))
            put(n(sewerSlope.id, "GB 50015", nil, .recommendation, slopeGeneral))
            put(n(ventRates.id, "GB 50736", nil, .recommendation, ventGeneral))
            put(n(heatPower.id, "Укрупнённый расчёт", nil, .recommendation, heatGeneral))
            put(n(riserProperty.id, practice, nil, .recommendation, riserGeneral))
            put(n(gasWorks.id, practice, nil, .recommendation, gasGeneral))
            for norm in [chineseSplash, chineseSockets] { put(norm) }
        }
        return out
    }
}
