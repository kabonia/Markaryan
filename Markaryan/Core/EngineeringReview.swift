import Foundation

// MARK: - Проверка по строительным нормам: что не так и что сделать
// Модель выдаёт замечания словами инженера («Кабель пересекает трубу ближе 5 см — ПУЭ, п. 2.1.56») — такими они и
// остаются на листах мастеру. Человеку — то же обычными словами: что не так, что сделать и кто это сделает: сам хозяин
// («Решить вам») или мастер («Учтёт мастер»). Одинаковое — одной строкой: «Провод рядом с трубой — 7 мест».
// Чистая логика, проверяется тестами на Linux (Tests/Engineering).

/// Совет к замечанию. Тексты — ключи каталога строк.
struct EngAdvice: Equatable {
    /// Кто этим займётся.
    enum Who: String, CaseIterable {
        case you, electrician, plumber, heating
        /// Мастер, у которого замечание уже есть в листах.
        var isMaster: Bool { self != .you }
    }

    /// Ключ группы: замечания с одним советом складываются.
    let id: String
    /// Что не так.
    let title: String
    /// Что сделать.
    let action: String
    let who: Who

    /// Мастер по слою — когда замечание новое и своего совета у него нет.
    static func master(_ layer: EngLayer) -> Who {
        switch layer {
        case .power, .lighting, .lowVoltage: return .electrician
        case .coldWater, .hotWater, .sewer: return .plumber
        case .heating, .ventilation: return .heating
        case .gas: return .you
        }
    }

    /// Совет к замечанию модели. `device` — точка, к которой оно относится: в ванной розетку и выключатель переносят
    /// по‑разному. `standard` — нормы страны схемы.
    static func of(_ issue: EngIssue, device: EngDevice.Kind? = nil, standard: EngStandard = .ru) -> EngAdvice {
        func make(_ id: String, _ title: String, _ action: String, _ who: Who) -> EngAdvice {
            EngAdvice(id: id, title: title, action: action, who: who)
        }
        switch issue.code {
        // Санузел
        case "bathZone":
            if device?.isSwitch ?? false {
                return make("bathSwitch", "Выключатель слишком близко к воде", "Передвиньте его дальше от ванны и душа или вынесите за дверь.", .you)
            }
            return make("bathSocket", "Розетка слишком близко к воде", standard == .us
                        ? "Передвиньте её: до ванны или душа нужно не меньше 90 см." : "Передвиньте её: до ванны или душа нужно не меньше 60 см.", .you)
        case "bathIP":
            return make("bathIP", "Свет или вентилятор рядом с водой", "Выберите модель для влажных помещений: на коробке — IPX4, IP44 или выше.", .you)
        case "wetSocketIP":
            return make("wetSocketIP", "Обычная розетка в санузле", "Выберите розетку с крышкой и защитой IP44.", .you)
        // Щиток и линии
        case "noRCD", "socketNoRCD":
            return make("leak", "Линия без защиты от удара током", "Электрик поставит в щиток УЗО: оно отключает ток при утечке.", .electrician)
        case "noGFCI":
            return make("leak", "Линия без защиты от удара током", "Электрик поставит автомат GFCI: он отключает ток при утечке.", .electrician)
        case "noAFCI":
            return make("arc", "Линия без защиты от искрения", "Электрик поставит автомат AFCI: он отключает ток, если провод искрит.", .electrician)
        case "breakerCable":
            return make("breakerCable", "Автомат велик для этого кабеля", "Электрик возьмёт кабель толще или автомат меньше — так провод не перегреется.", .electrician)
        case "groupOverload":
            return make("overload", "На одной линии слишком много техники", "Электрик разделит её на две.", .electrician)
        case "groupSize":
            return make("groupSize", "Много розеток на одной линии", "Электрик может разделить их на две линии.", .electrician)
        case "dedicated":
            return make("dedicated", "Мощная техника на общей линии", "Электрик проведёт к ней отдельный кабель от щитка.", .electrician)
        case "rcdLoad":
            return make("rcdLoad", "Много линий на одном УЗО", "Электрик добавит ещё одно УЗО.", .electrician)
        case "kitchenCircuits":
            return make("kitchenCircuits", "На кухне мало линий для розеток", "Электрик проведёт вторую линию.", .electrician)
        case "panelReserve":
            return make("panelReserve", "В щитке почти нет запаса", "Электрик возьмёт корпус побольше.", .electrician)
        // Провода
        case "diagonal", "offWall", "notInZone":
            return make("route", "Провод идёт не по правилам", "Электрик проложит его под потолком и прямо вниз к розетке.", .electrician)
        case "doorCrossing", "openingCrossing":
            return make("opening", "Провод проходит через дверь или окно", "Электрик обведёт его вокруг проёма.", .electrician)
        case "cornerClearance":
            return make("corner", "Провод у самого угла, двери или окна", "Электрик отступит от края на 10 см.", .electrician)
        case "lowNearPower":
            return make("lowNearPower", "Интернет‑кабель рядом с силовым", "Электрик разведёт их на 5 см, чтобы не было помех.", .electrician)
        case "pipeClearance", "pipeCrossing", "cableProtection":
            return make("pipes", "Провод рядом с трубой", "Электрик отведёт его на 10 см или закроет защитной трубкой.", .electrician)
        case "cableHeat":
            return make("heat", "Провод рядом с горячей трубой", "Электрик отведёт его или возьмёт кабель, который не боится нагрева.", .electrician)
        case "gasClearance", "gasCrossing":
            return make("gasCable", "Провод рядом с газовой трубой", "Электрик уведёт его: вдоль трубы — на 40 см, поперёк — на 10 см.", .electrician)
        // Газ
        case "gasDevice":
            return make("gasDevice", "Розетка или выключатель у газовой трубы", "Передвиньте: до трубы нужно не меньше полуметра.", .you)
        case "gasWorks", "gasUntouched":
            return make("gasWorks", "Работы с газом", "Плиту и трубу переносит и подключает только газовая служба.", .you)
        // Розетки по нормам страны
        case "wallSpacing", "counterSpacing", "socketCount":
            return make("sockets", "Мало розеток", "Решите, где нужна ещё одна, и скажите электрику.", .you)
        // Отопление и вентиляция
        case "noRadiator":
            return make("noRadiator", "У окна нет радиатора", "Батарея есть — отметьте её в деталях комнаты. Нет — спросите мастера по отоплению.", .you)
        case "heatPower":
            return make("heatPower", "Радиатора может не хватить", "Мастер по отоплению подберёт батарею мощнее.", .heating)
        case "noExhaust":
            return make("noExhaust", "Нет вытяжки", "Спросите мастера, куда вывести вентиляцию из кухни и санузла.", .you)
        // Вода и канализация
        case "podium":
            return make("podium", "Не хватает высоты для слива", "Поднимите прибор на подиум или поставьте ближе к стояку.", .you)
        case "sinkFar":
            return make("sinkFar", "Мойка далеко от стояка", "Лучше поставить её ближе: длинная труба чаще засоряется.", .you)
        case "awayFromWall":
            return make("awayFromWall", "Прибор стоит не у стены", "Трубы к нему пойдут в полу — скажите об этом сантехнику до стяжки.", .you)
        case "towelRiser":
            return make("towelRiser", "Полотенцесушитель на общем стояке", "Перенести его можно только с согласованием. Электрический — куда угодно.", .you)
        case "riserMoved":
            return issue.severity == .note
                ? make("riserHouse", "Стояк перенесён", "Сантехник проверит уклон и оставит доступ для прочистки.", .plumber)
                : make("riserFlat", "Стояк перенесён", "В квартире он общий: верните его на место или согласуйте перенос.", .you)
        case "uphill":
            return make("uphill", "Слив идёт вверх", "Сантехник проложит трубу по‑другому, чтобы вода уходила.", .plumber)
        case "slopeLow":
            return make("slopeLow", "У слива маленький уклон", "Сантехник сделает его больше, чтобы вода не стояла.", .plumber)
        case "pipeDoor":
            return make("pipeDoor", "Труба проходит через дверь", "Сантехник уберёт её в пол или обведёт вокруг.", .plumber)
        default:
            return make(issue.code, issue.message, "Покажите это место мастеру.", master(issue.layer))
        }
    }
}

/// Одинаковые замечания одной строкой.
struct EngIssueGroup: Identifiable, Equatable {
    let advice: EngAdvice
    /// Сначала самые важные; первое показывается на плане по нажатию, остальные — листанием.
    let issues: [EngIssue]

    var id: String { advice.id }
    var count: Int { issues.count }
    var severity: MEPSeverity { issues.map(\.severity).min() ?? .note }

    /// «Провод рядом с трубой — 7 мест»; одно место — просто название. Уже переведено.
    var heading: String {
        let title = ScreenText.tr(advice.title)
        guard count > 1 else { return title }
        return ScreenText.fill("%@ — %@", title, ScreenText.count(count, "%@ место", "%@ места", "%@ мест"))
    }

    /// Комнаты, где это встретилось, — по порядку, без повторов: «Кухня, Ванная». Уже переведено.
    func rooms(_ plan: EngineeringPlan) -> String {
        var seen = Set<UUID>()
        let names = issues.compactMap { plan.room($0.roomID) }.filter { seen.insert($0.id).inserted }.map { ScreenText.tr($0.name) }
        guard let first = names.first else { return "" }
        return names.dropFirst().reduce(first) { ScreenText.fill("%@, %@", $0, $1) }
    }
}

/// Итог проверки для вкладки, шапки и красного кружка.
struct EngReview: Equatable {
    /// «Решить вам» и «Учтёт мастер»: у второго замечания уже есть в листах мастеру.
    let yours: [EngIssueGroup]
    let masters: [EngIssueGroup]

    init(_ plan: EngineeringPlan) {
        var order: [String] = []
        var found: [String: (advice: EngAdvice, issues: [EngIssue])] = [:]
        for issue in plan.issues {
            let advice = EngAdvice.of(issue, device: issue.target.flatMap(plan.device)?.kind, standard: plan.standard)
            if found[advice.id] == nil { order.append(advice.id); found[advice.id] = (advice, []) }
            found[advice.id]?.issues.append(issue)
        }
        // Порядок замечаний модели — сначала ошибки — сохраняется и внутри группы, и между группами.
        let groups = order.compactMap { found[$0] }.map { EngIssueGroup(advice: $0.advice, issues: $0.issues) }
        let sorted = groups.enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
        yours = sorted.filter { !$0.advice.who.isMaster }
        masters = sorted.filter { $0.advice.who.isMaster }
    }

    var groups: [EngIssueGroup] { yours + masters }

    /// Красный кружок на вкладке — только ошибки; предупреждения и подсказки его не зажигают.
    var errors: Int { groups.reduce(0) { $0 + $1.issues.filter { $0.severity == .error }.count } }

    /// Сколько строк ждут решения хозяина (подсказки — не решение, их не считаем).
    var decisions: Int { yours.filter { $0.severity != .note }.count }

    /// Кому отправить листы с замечаниями: мастера, которых они касаются.
    var toSend: [EngAdvice.Who] {
        EngAdvice.Who.allCases.filter { who in masters.contains { $0.advice.who == who } }
    }
}

/// Что сказать о схеме одной строкой — в шапке и в шторке. Пока считаем — не «без ошибок» и без галочки.
enum EngStatus: Equatable {
    case computing
    case noRooms
    case errors(Int)
    case decisions(Int)
    case fine

    /// `plan` — готовый расчёт; nil — его ещё нет. `computing` — идёт пересчёт после правки: старый итог уже неверен.
    static func of(_ plan: EngineeringPlan?, computing: Bool) -> EngStatus {
        guard let plan, !computing else { return .computing }
        guard !plan.isEmpty else { return .noRooms }
        let review = EngReview(plan)
        if review.errors > 0 { return .errors(review.errors) }
        return review.decisions > 0 ? .decisions(review.decisions) : .fine
    }

    /// Зелёная галочка — только когда расчёт готов и решать нечего.
    var tick: Bool { self == .fine }

    /// Уже переведено.
    var title: String {
        switch self {
        case .computing: return ScreenText.tr("Считаем схему…")
        case .noRooms: return ScreenText.tr("Сначала нужны комнаты")
        case .errors(let n): return ScreenText.count(n, "%@ ошибка", "%@ ошибки", "%@ ошибок")
        case .decisions(let n): return ScreenText.count(n, "%@ вопрос к вам", "%@ вопроса к вам", "%@ вопросов к вам")
        case .fine: return ScreenText.tr("Ошибок нет")
        }
    }

    /// Что дальше (ключ каталога строк).
    var hint: String {
        switch self {
        case .computing: return "Ставим розетки, трубы и щиток по вашему плану"
        case .noRooms: return "Снимите комнату или введите размеры — проводка и трубы посчитаются сами"
        case .errors, .decisions: return "Откройте «Проверку»: там написано, что сделать"
        case .fine: return "Схему можно отдавать мастерам"
        }
    }
}
