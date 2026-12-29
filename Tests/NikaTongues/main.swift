import Foundation

// Простые просьбы без сети на испанском и китайском (NikaTongues): каждый пример, который приложение показывает на этих языках,
// понимается так же, как русский. Run: sh Tests/run.sh

var passed = 0
var failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) {
    if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}

func file(_ path: String) -> String {
    let near = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../" + path).standardized
    return (try? String(contentsOfFile: path, encoding: .utf8)) ?? (try? String(contentsOf: near, encoding: .utf8)) ?? ""
}

/// Перевод строки; у слов об устройстве — «iPhone» или «iPad» — берём телефонный.
func unit(_ language: Any?) -> String? {
    let entry = language as? [String: Any]
    let phone = ((entry?["variations"] as? [String: Any])?["device"] as? [String: Any])?["other"] as? [String: Any]
    return ((entry?["stringUnit"] ?? phone?["stringUnit"]) as? [String: Any])?["value"] as? String
}

/// Перевод из каталога строк приложения: язык → ключ → значение.
let catalog: [String: [String: String]] = {
    var out: [String: [String: String]] = ["en": [:], "es": [:], "zh-Hans": [:]]
    guard let json = try? JSONSerialization.jsonObject(with: Data(file("Markaryan/Localizable.xcstrings").utf8)) as? [String: Any],
          let strings = json["strings"] as? [String: Any] else { return out }
    for (key, entry) in strings {
        guard let languages = (entry as? [String: Any])?["localizations"] as? [String: Any] else { continue }
        for language in out.keys { out[language]?[key] = unit(languages[language]) }
    }
    return out
}()
check(catalog["es"]!.count > 5000, "Localizable.xcstrings is read: \(catalog["es"]!.count)")

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
/// Вторник, 22 декабря 2026, 12:00.
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
func day(_ add: Int) -> Date { calendar.date(byAdding: .day, value: add, to: calendar.startOfDay(for: now))! }

/// Как в приложении: имена мест — на языке интерфейса, студия закрыта или открыта.
func context(_ language: String, studio: Bool = false, rooms: [String] = [], objects: [String] = []) -> AssistantContext {
    var c = AssistantContext(studioOpen: studio, studioMode: studio ? .inside : nil, roomNames: rooms, projectNames: rooms + objects, english: language != "ru",
                             features: AppGuide.names { language == "ru" ? $0 : catalog[language]?[$0] ?? $0 })
    c.deeds = true
    return c
}
func plan(_ text: String, _ language: String, studio: Bool = false, rooms: [String] = [], objects: [String] = []) -> AssistantPlan {
    AssistantParser.parse(text, context: context(language, studio: studio, rooms: rooms, objects: objects), now: now, calendar: calendar)
}
func commands(_ text: String, _ language: String, studio: Bool = false, rooms: [String] = [], objects: [String] = []) -> [AssistantCommand] {
    plan(text, language, studio: studio, rooms: rooms, objects: objects).steps.map(\.command)
}

// MARK: Узнаём язык

for (text, tongue) in [("Abre el presupuesto", NikaTongues.Tongue.spanish), ("Donde estan mis tickets", .spanish), ("打开预算", .chinese), ("用 3D 显示厨房", .chinese)] {
    check(NikaTongues.tongue(text) == tongue, "«\(text)»: the language")
}
for text in ["Открой смету", "Open the estimate", "Remove the rug in the bedroom", "Call the foreman", "Sala открыта", "Move the sofa to the window", "Add a task to call the tiler", "360"] {
    check(NikaTongues.tongue(text) == nil, "«\(text)» is not Spanish or Chinese")
}

// MARK: Каждый показанный пример — на своём языке

/// Одна и та же просьба: вид команды и числа — те же, слова человека — на его языке.
func alike(_ a: AssistantCommand, _ b: AssistantCommand) -> Bool {
    switch (a, b) {
    case (.ask(let x), .ask(let y)): return !x.isEmpty && !y.isEmpty
    case (.task(let x), .task(let y)), (.note(let x), .note(let y)): return !x.isEmpty && !y.isEmpty
    case (.spend(let x, let p), .spend(let y, let q)): return x == y && p == q
    case (.stores(let x), .stores(let y)): return (x == nil) == (y == nil)
    case (.studio(let x), .studio(let y)):
        switch (x, y) {
        case (.finish(let s, _, _), .finish(let t, _, _)): return s == t
        case (.removeItem(_, let r), .removeItem(_, let q)): return (r == nil) == (q == nil)
        case (.moveItem(_, let d, _, let t), .moveItem(_, let e, _, let u)): return d == e && (t == nil) == (u == nil)
        case (.rotateItem(_, let d), .rotateItem(_, let e)): return d == e
        case (.addWall(let r, _, _), .addWall(let q, _, _)): return (r == nil) == (q == nil)
        case (.addOpening(let k, _, let w, _), .addOpening(let l, _, let v, _)): return k == l && w == v
        default: return x == y
        }
    case (.openStudio(let p, let m), .openStudio(let q, let n)): return m == n && (p == nil) == (q == nil)
    default: return a == b
    }
}
func alike(_ a: NikaDeed?, _ b: NikaDeed?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case (.task(let x, let w, _)?, .task(let y, let v, _)?): return !x.isEmpty && !y.isEmpty && w == v
    case (.move(let m, let w)?, .move(let n, let v)?): return w == v && (m.name == nil) == (n.name == nil)
    case (.mark(let m)?, .mark(let n)?): return m.kind == n.kind && (m.name == nil) == (n.name == nil)
    case (.remark(let x, _)?, .remark(let y, _)?): return !x.isEmpty && !y.isEmpty
    case (.buy(let x)?, .buy(let y)?): return x.map(\.count) == y.map(\.count) && x.map(\.unit) == y.map(\.unit)
    case (.reach(let x)?, .reach(let y)?): return x.role == y.role && x.trade == y.trade && x.message == y.message && (x.text == nil) == (y.text == nil)
    case (.like(let x, let r, let s)?, .like(let y, let q, let t)?): return !x.isEmpty && !y.isEmpty && (r == nil) == (q == nil) && s == t
    case (.photo(let x)?, .photo(let y)?), (.recall(let x)?, .recall(let y)?): return !x.isEmpty && !y.isEmpty
    default: return false
    }
}
/// Комнаты образца — на языке приложения, как их и видит человек.
func rooms(_ phrase: String, _ language: String) -> [String] { phrase.contains("как в") ? ["Ванная", "Спальня"].map { language == "ru" ? $0 : catalog[language]?[$0] ?? $0 } : [] }
for (group, phrases) in NikaExamples.all + [("offline", NikaExamples.offline)] {
    for phrase in phrases {
        for studio in group == "studio" ? [true] : [false, true] {
            let russian = plan(phrase, "ru", studio: studio, rooms: rooms(phrase, "ru"))
            for language in ["en", "es", "zh-Hans"] {
                guard let said = catalog[language]?[phrase] else { check(false, "«\(phrase)» has no \(language) translation"); continue }
                let own = plan(said, language, studio: studio, rooms: rooms(phrase, language)), title = "[\(language)\(studio ? ", studio" : "")] «\(said)» = «\(phrase)»"
                check(own.steps.count == russian.steps.count && zip(own.steps, russian.steps).allSatisfy { alike($0.command, $1.command) && alike($0.deed, $1.deed) },
                      "\(title): \(own.steps.map { "\($0.command) \($0.deed.map { "\($0)" } ?? "")" }) instead of \(russian.steps.map { "\($0.command) \($0.deed.map { "\($0)" } ?? "")" })")
                check(own.confidence >= 0.5 || russian.confidence < 0.5, "\(title): understood without a network")
                if language != "en" {
                    let cyrillic = own.steps.contains { $0.title.unicodeScalars.contains { (0x400...0x52F).contains($0.value) } }
                    check(!cyrillic && own.steps.allSatisfy { !$0.title.isEmpty }, "\(title): the caption is in the same language — \(own.steps.map(\.title))")
                }
            }
        }
    }
}

// MARK: Каждое место — по имени на экране

let open = ["es": ["Abre", "Muéstrame", "¿Dónde está", "Oye Nika, abre"], "zh-Hans": ["打开", "显示", "帮我打开", "妮卡，打开"]]
for (language, verbs) in open {
    var byName: [String: [String]] = [:]
    for place in AppGuide.places { byName[catalog[language]![place.ru]!, default: []].append(place.id) }
    for place in AppGuide.places {
        let name = catalog[language]![place.ru]!, same = byName[name]!.map(AppGuide.command)
        for text in verbs.map({ $0 + (language == "es" ? " " : "") + name }) + [name] {
            let got = commands(text, language)
            check(got.count == 1 && same.contains(got[0]), "[\(language)] «\(text)» → \(got), not \(place.id)")
        }
    }
}
let known = Set(AppGuide.places.map(\.id) + AssistantTab.allCases.map(AppGuide.tabID))
for (text, language, id) in [("Abre los gastos", "es", "spending"), ("Muestra la lista de la compra", "es", "purchase"), ("Abre el diario", "es", "diary"), ("¿Dónde están las facturas?", "es", "receipt"),
                             ("Ve a las tareas", "es", "tasks"), ("Abre la configuración", "es", "settings"), ("Abre el dinero", "es", "tab.money"), ("看看支出", "zh-Hans", "spending"), ("购物清单", "zh-Hans", "purchase"),
                             ("发票在哪里", "zh-Hans", "receipt"), ("打开设置", "zh-Hans", "settings"), ("去首页", "zh-Hans", "tab.home"), ("看一下进度表", "zh-Hans", "schedule"),
                             // Имя Ники пишут и по‑китайски, и латиницей: «Nika 的声音» — место, а не обращение к ней.
                             ("打开妮卡的声音", "zh-Hans", "nikaSettings"), ("Nika 的声音", "zh-Hans", "nikaSettings"), ("打开 Nika 的声音", "zh-Hans", "nikaSettings"), ("妮卡，打开Nika的声音", "zh-Hans", "nikaSettings"),
                             ("Abre el vídeo del recorrido", "es", "walk"), ("Abre el vídeo del paseo", "es", "walk"), ("打开漫游视频", "zh-Hans", "walk")] {
    check(known.contains(id) && commands(text, language) == [AppGuide.command(id)], "[\(language)] «\(text)» → \(commands(text, language)), not \(id)")
}
// В интерфейсе на другом языке названия мест с экрана не приходят — остаются самые простые слова.
check(commands("Abre el presupuesto", "ru") == [.openFeature("estimate")] && commands("打开预算", "ru") == [.openFeature("estimate")], "the common words work in any interface")

// MARK: Свои комнаты и объекты

check(commands("Abre Dormitorio principal", "es", rooms: ["Salón", "Dormitorio principal"]) == [.openRoom("Dormitorio principal", part: nil)], "es: own room")
check(commands("Abre la Casa del lago", "es", objects: ["Casa del lago"]) == [.openRoom("Casa del lago", part: nil)], "es: own project: \(commands("Abre la Casa del lago", "es", objects: ["Casa del lago"]))")
check(commands("打开主卧", "zh-Hans", rooms: ["客厅", "主卧"]) == [.openRoom("主卧", part: nil)], "zh: own room")
let studioRooms = commands("Quita la alfombra del salón", "es", studio: true, rooms: ["Salón", "Cocina"])
check(studioRooms == [.studio(.removeItem(name: "rug", room: "Salón"))], "es: the room keeps its own name: \(studioRooms)")
check(commands("把客厅的地毯移走", "zh-Hans", studio: true, rooms: ["客厅", "厨房"]) == [.studio(.removeItem(name: "rug", room: "客厅"))], "zh: the room keeps its own name: \(commands("把客厅的地毯移走", "zh-Hans", studio: true, rooms: ["客厅", "厨房"]))")

// MARK: Записи объекта

func deed(_ text: String, _ language: String) -> NikaDeed? { plan(text, language).steps.first?.deed }
check(deed("Recuérdame mañana a las 9 llamar al alicatador", "es") == .task("Llamar al alicatador", when: NikaWhen(day: day(1), minutes: 540), who: nil), "es: reminder: \(String(describing: deed("Recuérdame mañana a las 9 llamar al alicatador", "es")))")
check(deed("提醒我明天9点给瓷砖工打电话", "zh-Hans") == .task("给瓷砖工打电话", when: NikaWhen(day: day(1), minutes: 540), who: nil), "zh: reminder: \(String(describing: deed("提醒我明天9点给瓷砖工打电话", "zh-Hans")))")
check(commands("Añade una tarea: comprar pegamento", "es") == [.task("Comprar pegamento")] && commands("Crea la tarea de medir la cocina", "es") == [.task("Medir la cocina")], "es: a task keeps the words")
check(commands("新建任务，买胶", "zh-Hans") == [.task("买胶")], "zh: a task keeps the words: \(commands("新建任务，买胶", "zh-Hans"))")
check(commands("Recuérdame mañana", "es").count == 1 && plan("Recuérdame mañana", "es").confidence < 0.5, "es: a reminder about nothing is not a task: \(commands("Recuérdame mañana", "es"))")
for (text, language, value, item) in [("Gasté 20 mil en azulejos", "es", 20_000.0, "Отделка"), ("Pagamos 1,5 millones por el tejado", "es", 1_500_000, "Кровля"), ("Apunta 3.500 en pintura", "es", 3500, "Отделка"),
                                      ("Compré azulejos por 12 000", "es", 12_000, "Отделка"), ("Gasté dos mil quinientos en cable", "es", 2500, "Cable"), ("瓷砖花了两万", "zh-Hans", 20_000, "Отделка"),
                                      ("买油漆花了 2000", "zh-Hans", 2000, "Отделка"), ("付了3千5百买水管", "zh-Hans", 3500, "Инженерия"), ("屋顶花了一百二十万", "zh-Hans", 1_200_000, "Кровля"), ("花了两万五买瓷砖", "zh-Hans", 25_000, "Отделка")] {
    check(commands(text, language) == [.spend(value, item: item)], "[\(language)] «\(text)» → \(commands(text, language))")
}
check(plan("Compré 20 sacos de cemento", "es").confidence < 0.5, "es: bags are not money")
check(commands("Presupuesto de un millón y medio", "es") == [.budget(1_500_000)] && commands("Pon el presupuesto en 800 mil", "es") == [.budget(800_000)] && commands("预算八十万", "zh-Hans") == [.budget(800_000)], "budget")
check(commands("Anota: llegó el laminado", "es") == [.note("Llegó el laminado")] && commands("记录：复合地板已送到", "zh-Hans") == [.note("复合地板已送到")], "notes keep the words")
check(deed("Añade tres rollos de papel a la lista de la compra", "es") == .buy([NikaPurchase(name: "Papel", count: 3, unit: "рулон")]), "es: to the shopping list: \(String(describing: deed("Añade tres rollos de papel a la lista de la compra", "es")))")
check(deed("把两袋胶加入采购清单", "zh-Hans") == .buy([NikaPurchase(name: "胶", count: 2, unit: "мешок")]), "zh: to the shopping list: \(String(describing: deed("把两袋胶加入采购清单", "zh-Hans")))")
check(deed("Marca la tarea de pintura como hecha", "es") == .mark(NikaMark(name: "Pintura", kind: .task)), "es: a task is done: \(String(describing: deed("Marca la tarea de pintura como hecha", "es")))")
check(deed("Pagué el anticipo", "es") == .mark(NikaMark(name: "Anticipo", kind: .payment)) && deed("标记预付款已付", "zh-Hans") == .mark(NikaMark(name: "预付款", kind: .payment)), "a paid stage: \(String(describing: deed("标记预付款已付", "zh-Hans")))")
check(deed("Aplaza la pintura al lunes", "es") == .move(NikaMark(name: "Pintura", kind: .task), to: NikaWhen(day: day(6), minutes: nil)), "es: a new due date: \(String(describing: deed("Aplaza la pintura al lunes", "es")))")
check(deed("Añade una observación: la puerta del baño no cierra", "es") == .remark("La puerta del baño no cierra", room: nil), "es: a remark")

// MARK: Люди и магазины

for (text, language, command) in [("Llama al electricista", "es", AssistantCommand.contact(role: nil, trade: "electrician", message: false)), ("Llama a mi fontanero", "es", .contact(role: nil, trade: "plumber", message: false)),
                                  ("Escribe a la diseñadora", "es", .contact(role: "designer", trade: nil, message: true)), ("给电工打电话", "zh-Hans", .contact(role: nil, trade: "electrician", message: false)),
                                  ("联系设计师", "zh-Hans", .contact(role: "designer", trade: nil, message: false)), ("给水管工发消息", "zh-Hans", .contact(role: nil, trade: "plumber", message: true)),
                                  ("¿Dónde comprar laminado?", "es", .stores(query: "tienda de laminado")), ("哪里买油漆", "zh-Hans", .stores(query: "油漆店")), ("Tiendas de construcción cerca", "es", .stores(query: nil))] {
    check(commands(text, language) == [command], "[\(language)] «\(text)» → \(commands(text, language))")
}
check(deed("Llama a Sergio", "es") == .reach(NikaReach(name: "Sergio")), "es: by name: \(String(describing: deed("Llama a Sergio", "es")))")
check(deed("告诉工长瓷砖到了", "zh-Hans") == .reach(NikaReach(role: "foreman", message: true, text: "瓷砖到了")), "zh: a message without a comma: \(String(describing: deed("告诉工长瓷砖到了", "zh-Hans")))")
check(commands("Hola Nika, llama a una persona real", "es") == [.support(operator: true)], "es: a real person")

// MARK: Не поняли — молчим, а не угадываем

for (text, language) in [("¿Qué tiempo hace en Madrid?", "es"), ("Cuéntame un chiste", "es"), ("¿Qué color elegir para la cocina?", "es"), ("Quita las manchas de grasa", "es"), ("今天天气怎么样", "zh-Hans"), ("我今天很累", "zh-Hans"),
                         ("加两扇窗", "zh-Hans"), ("厨房用什么颜色好", "zh-Hans"), ("Compra", "es"), ("一", "zh-Hans"), ("。", "zh-Hans"), ("¿", "es")] {
    for studio in [false, true] {
        let got = plan(text, language, studio: studio)
        check(got.confidence < 0.5 && got.steps.allSatisfy { if case .ask = $0.command { return true } else { return false } }, "[\(language)] «\(text)» is left to the assistant: \(got.steps.map(\.command)) \(got.confidence)")
    }
}
check(plan(String(repeating: "打开", count: 400), "zh-Hans").confidence < 0.5 && plan("Abre " + String(repeating: "el ", count: 300), "es").confidence < 0.5, "a long phrase does not hang")
check(commands("Cancela", "es") == [.cancel] && commands("取消", "zh-Hans") == [.cancel], "cancel")
for text in ["Add a café table", "Call Las Palmas hotel", "Put a sofa in Dormitorio", "Remove the rug"] {
    let spanish = plan(text, "es", studio: true), english = plan(text, "en", studio: true)
    check(spanish.steps == english.steps && spanish.confidence == english.confidence, "«\(text)» is English even in a Spanish interface: \(spanish.steps.map(\.command)) \(english.steps.map(\.command))")
}
check(commands("Open the estimate", "es") == [.openFeature("estimate")] && commands("Открой смету", "zh-Hans") == [.openFeature("estimate")], "Russian and English still work in a Spanish or Chinese interface")

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
