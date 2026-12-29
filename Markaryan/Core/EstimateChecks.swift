import Foundation

// MARK: - Проверка сметы без сети: дубли, единицы, пустые объёмы, забытые сопутствующие работы, давальческое без количества.
// Дополняет проверку аудитора сервера в той же карточке «Проверка сметы».

struct EstimateCheckWork: Hashable {
    var section: String
    var name: String
    var unit: String
    var quantity: Double
    var hasPrice: Bool
}

struct EstimateCheck: Hashable, Identifiable {
    /// Те же значения, что у аудитора сервера (`DocIssue.severity`): critical, warning, info.
    enum Severity: String { case critical, warning, info }
    var severity: Severity
    var text: SmetaText
    var hint: SmetaText?
    /// «Добавить»: как назвать свою строку (`SmetaOwnLine`), чтобы замечание ушло; nil — одной строкой не исправить.
    var addition: String? = nil
    /// Забыта мелочь, которую считают вместе с материалом: затирка, подложка, демпферная лента.
    var isConsumable = false
    var id: String { severity.rawValue + text.format + text.args.joined(separator: "|") }
}

enum EstimateChecks {
    static func run(works: [EstimateCheckWork], materials: [SupplyLine]) -> [EstimateCheck] {
        guard !works.isEmpty || !materials.isEmpty else { return [] }
        var out: [EstimateCheck] = []
        let workNames = works.map { SmetaMatch.normalize($0.name) }
        let materialNames = materials.map { SmetaMatch.normalize($0.input.name) }
        let allNames = workNames + materialNames
        // Сопутствующие работы ищем по тому, что делают, а не убирают: «Демонтаж плитки» не требует затирки,
        // «Снятие обоев» — грунта. Демонтаж и вывоз мусора — по всем названиям (`mentions`).
        let removal = "демонтаж|снятие|разборк|сбивк|отбивк|вывоз"
        let builtNames = workNames.filter { !SmetaMatch.has($0, removal) } + materialNames
        func has(_ pattern: String) -> Bool { builtNames.contains { SmetaMatch.has($0, pattern) } }
        func mentions(_ pattern: String) -> Bool { allNames.contains { SmetaMatch.has($0, pattern) } }
        func key(_ s: String) -> String { SmetaMatch.normalize(s).replacingOccurrences(of: "[^а-яa-z0-9]", with: "", options: .regularExpression) }

        // Дубли: та же работа, единица и раздел. Рейсы и смены — не работы: их бывает несколько.
        var seen: [String: Int] = [:]
        for w in works { seen[key(w.section) + "|" + key(w.name) + "|" + w.unit, default: 0] += 1 }
        var reported = Set<String>()
        for w in works {
            let k = key(w.section) + "|" + key(w.name) + "|" + w.unit
            if let n = seen[k], n > 1, w.section != "Техника и доставка", reported.insert(k).inserted {
                out.append(EstimateCheck(severity: .critical, text: SmetaText("Возможный дубль: «%@» — %@ раза в разделе «%@»", w.name, String(n), w.section),
                                         hint: SmetaText("Одна позиция дважды — частая причина завышения.")))
            }
        }
        for w in works {
            let n = SmetaMatch.normalize(w.name)
            if w.quantity <= 0 { out.append(EstimateCheck(severity: .warning, text: SmetaText("«%@»: не указан объём", w.name), hint: nil)) }
            if SmetaMatch.has(n, "кабел|провод|плинтус|гофр|штроб") && SmetaMatch.has(w.unit, "м2|м²|м3|м³") {
                out.append(EstimateCheck(severity: .warning, text: SmetaText("«%@»: единица %@, обычно — м", w.name, w.unit), hint: nil))
            }
            // Трубы, радиаторы, откосы, примыкания, плинтус и карнизы считают в м или шт — это верно.
            if SmetaMatch.has(n, "плитк|керамогранит|ламинат|штукатур|шпакл|окраск|покраск|стяжк|обо[ие]|облицов|гидроизол")
                && !SmetaMatch.has(n, "труб|радиатор|откос|примыкан|плинтус|карниз|галтел|молдинг")
                && SmetaMatch.has(w.unit, "^(м|шт)\\.?$") {
                out.append(EstimateCheck(severity: .warning, text: SmetaText("«%@»: единица «%@», площадные работы считают в м²", w.name, w.unit), hint: nil))
            }
        }
        for m in materials {
            if m.party == .client && m.input.quantity <= 0 {
                out.append(EstimateCheck(severity: .critical, text: SmetaText("Давальческое без количества: «%@»", m.input.name),
                                         hint: SmetaText("Заказчик не узнает, сколько покупать.")))
            }
        }
        let undecided = materials.filter { $0.party == .undecided }.count
        if undecided > 0 {
            out.append(EstimateCheck(severity: .warning, text: SmetaText("Не решено, кто покупает: %@ поз.", String(undecided)),
                                     hint: SmetaText("Пока они в оплате подрядчику. Выберите в «Закупке».")))
        }

        // Забытые сопутствующие работы.
        func need(_ condition: Bool, _ severity: EstimateCheck.Severity, _ text: String, _ hint: String, add addition: String? = nil, consumable: Bool = false) {
            if condition { out.append(EstimateCheck(severity: severity, text: SmetaText(text), hint: SmetaText(hint), addition: addition, isConsumable: consumable)) }
        }
        // Мокрая зона: санузел в любом падеже («в санузле»), ванная, душ (не «подушка»). Кухня — нет: фартук не требует гидроизоляции.
        let wet = (works.map(\.section) + works.map(\.name)).contains { SmetaMatch.has(SmetaMatch.normalize($0), "санузл|санузел|ванн|(^|[^а-я])душ|с/у|туалет") }
        // Гидроизоляция фундамента, подвала и крыши санузел не защищает.
        let outside = "фундамент|цокол|подвал|ростверк|кровл|крыш"
        let sealed = works.contains { SmetaMatch.has(SmetaMatch.normalize($0.name), "гидроизол") && !SmetaMatch.has(SmetaMatch.normalize($0.name), removal) && !SmetaMatch.has(SmetaMatch.normalize($0.section + " " + $0.name), outside) }
            || materialNames.contains { SmetaMatch.has($0, "гидроизол") && !SmetaMatch.has($0, outside) }
        let anyWork = !works.isEmpty
        need(has("штукатур|шпакл|окраск|покраск|обо[иея]") && !has("грунт"), .warning, "Нет грунтования",
             "Перед штукатуркой, шпаклёвкой и покраской основание грунтуют.", add: "Грунтование стен и потолков")
        need(has("плитк|керамогранит") && wet && !sealed, .critical, "Нет гидроизоляции в мокрой зоне",
             "Без гидроизоляции под плиткой в санузле — риск протечки к соседям.", add: "Гидроизоляция санузла")
        need(has("плитк|керамогранит|мозаик") && !has("затирк"), .warning, "Нет затирки швов",
             "Затирку покупают отдельно; цвет часто выбирает заказчик.", add: "Затирка швов", consumable: true)
        need(has("ламинат|паркет|кварцвинил") && !has("подложк"), .warning, "Нет подложки под напольное покрытие", "", add: "Подложка под напольное покрытие", consumable: true)
        need(anyWork && !mentions("мусор|отход|контейнер|вывоз"), mentions("демонтаж|разборк") ? .critical : .warning, "Нет вывоза мусора",
             "Демонтаж и отделка дают мусор: погрузка, вывоз, контейнер.", add: "Вывоз мусора")
        // Шпаклюют стены и потолки, а не металл, забор, фасад и трубы.
        let painted = builtNames.contains { SmetaMatch.has($0, "окраск|покраск") && !SmetaMatch.has($0, "металл|конструкц|забор|ворот|фасад|труб|радиатор") }
        need(painted && !has("шпакл|шпатл"), .warning, "Покраска без шпаклёвки",
             "Под покраску стены шпаклюют в 2 слоя со шлифовкой.", add: "Шпаклёвка под покраску")
        need(has("кабел|розетк|светильник") && !has("(^|[^а-я])щит|автомат|(^|[^а-я])узо([^а-я]|$)"), .info, "Электрощит не учтён",
             "Если проводка новая — нужен щит с автоматами и УЗО.", add: "Электрощит с автоматами и УЗО")
        need(has("стяжк") && !has("демпфер"), .info, "Нет демпферной ленты у стяжки", "Без неё стяжка трескается у стен.", add: "Демпферная лента", consumable: true)
        need(materials.contains { $0.party == .client } && anyWork, .info, "Давальческие материалы: пропишите порядок в договоре",
             "Акт передачи, хранение, отчёт о расходе и возврат остатков. Сроки поставок заказчика лучше привязать к графику.")
        let rank: [EstimateCheck.Severity: Int] = [.critical: 0, .warning: 1, .info: 2]
        return out.enumerated().sorted { (rank[$0.element.severity] ?? 3, $0.offset) < (rank[$1.element.severity] ?? 3, $1.offset) }.map(\.element)
    }
}
