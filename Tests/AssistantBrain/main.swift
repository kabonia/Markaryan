import Foundation

// Помощник 2.0: каталог инструментов → команды, разбор ответа сервера, память, речь кусками. Run: sh Tests/run.sh

var passed = 0
var failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) {
    if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}

let context = AssistantContext()
func action(_ name: String, _ args: [String: AssistantValue] = [:]) -> AssistantAction { AssistantAction(name, args: args) }
func mapped(_ name: String, _ args: [String: AssistantValue] = [:]) -> AssistantCommand? { AssistantActionMapper.command(action(name, args), context: context) }

/// Имя случая команды — switch без default: новая команда студии не скомпилируется, пока её нет в каталоге и тут.
func caseName(_ c: StudioCommand) -> String {
    switch c {
    case .mode: return "mode"
    case .add: return "add"
    case .deleteSelected: return "deleteSelected"
    case .duplicateSelected: return "duplicateSelected"
    case .rotateSelected: return "rotateSelected"
    case .finish: return "finish"
    case .daylight: return "daylight"
    case .camera: return "camera"
    case .level: return "level"
    case .undo: return "undo"
    case .redo: return "redo"
    case .measure: return "measure"
    case .render: return "render"
    case .walk: return "walk"
    case .cineTour: return "cineTour"
    case .removeItem: return "removeItem"
    case .selectItem: return "selectItem"
    case .moveItem: return "moveItem"
    case .rotateItem: return "rotateItem"
    case .resizeItem: return "resizeItem"
    case .recolorItem: return "recolorItem"
    case .replaceItem: return "replaceItem"
    case .addWall: return "addWall"
    case .removeWall: return "removeWall"
    case .setWallLength: return "setWallLength"
    case .setCeilingHeight: return "setCeilingHeight"
    case .addOpening: return "addOpening"
    case .removeOpening: return "removeOpening"
    case .listItems: return "listItems"
    case .listDetails: return "listDetails"
    case .open: return "open"
    case .viewPref: return "viewPref"
    case .units: return "units"
    case .mirrorItem: return "mirrorItem"
    case .elevateItem: return "elevateItem"
    case .renameRoom: return "renameRoom"
    case .addRoom: return "addRoom"
    case .deleteRoom: return "deleteRoom"
    case .searchCatalog: return "searchCatalog"
    case .aspect: return "aspect"
    }
}

func caseName(_ c: AssistantCommand) -> String {
    switch c {
    case .openTab: return "openTab"
    case .openFeature: return "openFeature"
    case .openRoom: return "openRoom"
    case .openStudio: return "openStudio"
    case .studio(let s): return "studio." + caseName(s)
    case .scan: return "scan"
    case .calculator: return "calculator"
    case .openDemo: return "openDemo"
    case .budget: return "budget"
    case .spend: return "spend"
    case .task: return "task"
    case .note: return "note"
    case .objectKind: return "objectKind"
    case .contact: return "contact"
    case .stores: return "stores"
    case .help: return "help"
    case .ask: return "ask"
    case .cancel: return "cancel"
    case .support: return "support"
    case .tour: return "tour"
    case .point: return "point"
    }
}

let allStudio: Set<String> = ["mode", "add", "deleteSelected", "duplicateSelected", "rotateSelected", "finish", "daylight", "camera", "level", "undo",
                              "redo", "measure", "render", "walk", "cineTour", "removeItem", "selectItem", "moveItem", "rotateItem", "resizeItem",
                              "recolorItem", "replaceItem", "addWall", "removeWall", "setWallLength", "setCeilingHeight", "addOpening", "removeOpening",
                              "listItems", "listDetails", "open", "viewPref", "units", "mirrorItem", "elevateItem", "renameRoom", "addRoom",
                              "deleteRoom", "searchCatalog", "aspect"]
let allGlobal: Set<String> = ["openTab", "openFeature", "openRoom", "openStudio", "scan", "calculator", "openDemo", "budget", "spend", "task", "note", "objectKind",
                              "contact", "stores", "support", "tour", "point", "cancel"]

// MARK: Каталог: формат и полнота

let globalTools = AssistantToolCatalog.global(context: context)
let studioTools = AssistantToolCatalog.studio
// Дела — только если приложение их умеет: иначе сервер вернул бы действие, которое некому сделать.
var doing = context
doing.deeds = true
let deedTools = AssistantToolCatalog.global(context: doing).filter { tool in !globalTools.contains { $0.name == tool.name } }.map(\.name)
check(Set(deedTools) == ["global.move", "global.mark", "global.remark", "global.buy", "global.work", "global.like", "global.photo", "global.recall"], "deeds: \(deedTools)")
check(globalTools.first { $0.name == "global.task" }?.args.keys.sorted() == ["text"] && AssistantToolCatalog.global(context: doing).first { $0.name == "global.task" }?.args.keys.sorted() == ["text", "when", "who"],
      "a due date and a person only when the app can keep them")
let allTools = globalTools + studioTools
check(Set(allTools.map(\.name)).count == allTools.count, "tool names are unique")
check(globalTools.allSatisfy { $0.name.hasPrefix("global.") } && studioTools.allSatisfy { $0.name.hasPrefix("studio.") }, "tool name scopes")
check(!globalTools.contains { $0.name == "global.help" || $0.name == "global.ask" }, "help and ask are not tools")
check(allTools.count <= AssistantLimits.toolCount, "catalog fits the server limit")
check(allTools.reduce(0) { $0 + AssistantLimits.estimate($1) } <= AssistantLimits.toolCharacters, "catalog fits the server size limit: \(allTools.reduce(0) { $0 + AssistantLimits.estimate($1) })")
let typePattern = try NSRegularExpression(pattern: "^(string|number|int|bool)\\?? — \\S")
for tool in allTools {
    check(!tool.description.isEmpty && tool.description.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }, "\(tool.name): Russian description")
    for (arg, text) in tool.args {
        let ok = typePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        check(ok, "\(tool.name).\(arg): «type — description», got «\(text)»")
    }
}

/// Пример значения аргумента по его описанию: известные имена — осмысленные значения, перечисления — первое из списка.
func sample(_ tool: AssistantTool, _ arg: String, _ text: String) -> AssistantValue {
    let strings: [String: String] = ["name": "диван", "room": "спальня", "project": "Дача", "color": "серый", "query": "дуб", "text": "Купить клей",
                                     "item": "плитка", "part": "estimate", "role": "foreman", "trade": "electrician", "near": "window", "toward": "окно",
                                     "direction": "left", "mode": "plan", "view": "top", "surface": "floor", "axis": "x"]
    let numbers: [String: Double] = ["at": 0.5, "hour": 18.5, "degrees": 45, "amount": 20000, "width": 0.9, "depth": 0.6, "height": 0.8,
                                     "meters": 2.7, "area": 20, "length": 4, "thickness": 50, "diameter": 12, "angle": 30, "volume": 2]
    let ints: [String: Double] = ["number": 2, "floor": 3, "wall": 2, "count": 4, "layers": 2]
    if text.hasPrefix("bool") { return .bool(true) }
    if text.hasPrefix("int") { return .number(ints[arg] ?? 2) }
    if text.hasPrefix("number") { return .number(numbers[arg] ?? 1) }
    if tool.name == "studio.replaceItem", arg == "kind" { return .string("кресло") }
    if tool.name == "global.point" { return .string("Чеки") }
    // «Открыть в разделе «Деньги»: Смета; …» — место из списка в описании.
    if arg == "place" { return .string(tool.description.components(separatedBy: ": ").dropFirst().joined(separator: ": ").components(separatedBy: ";")[0]) }
    if let value = strings[arg] { return .string(value) }
    let tail = text.components(separatedBy: " — ").dropFirst().joined(separator: " — ")
    let first = tail.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "(" }).first.map(String.init) ?? "x"
    return .string(first)
}

var coveredStudio = Set<String>()
var coveredGlobal = Set<String>()
for tool in allTools {
    var args: [String: AssistantValue] = [:]
    for (arg, text) in tool.args { args[arg] = sample(tool, arg, text) }
    guard let command = AssistantActionMapper.command(AssistantAction(tool.name, args: args), context: context) else {
        check(false, "\(tool.name) maps to a command with \(args)")
        continue
    }
    passed += 1
    let name = caseName(command)
    if tool.name.hasPrefix("studio.") {
        check(name.hasPrefix("studio."), "\(tool.name) → a studio command, got \(command)")
        coveredStudio.insert(String(name.dropFirst("studio.".count)))
        check("studio." + String(name.dropFirst("studio.".count)) == tool.name, "\(tool.name) → \(name)")
    } else {
        coveredGlobal.insert(name)
        check(tool.args["place"] != nil ? name == "openFeature" : "global." + name == tool.name, "\(tool.name) → \(name)")
    }
}
check(coveredStudio == allStudio, "every studio command has a tool: missing \(allStudio.subtracting(coveredStudio))")
check(coveredGlobal == allGlobal, "every global command has a tool: missing \(allGlobal.subtracting(coveredGlobal))")
// Места приложения: каждое названо в инструменте своего раздела, и Ника откроет его по этому имени.
let placeTools = globalTools.filter { $0.args["place"] != nil }
check(placeTools.map(\.name) == ["global.openHome", "global.openObjects", "global.openMoney", "global.openWorks", "global.openMore"], "a tool per section")
let listedPlaces = placeTools.flatMap { tool -> [String] in
    let tail = tool.args["place"]!.components(separatedBy: "ещё: ").dropFirst().joined()
    return (tool.description.components(separatedBy: ": ").dropFirst().joined(separator: ": ") + ";" + tail).components(separatedBy: ";")
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}
check(Set(listedPlaces) == Set(AppGuide.places.filter { !AssistantToolCatalog.ownTools.contains($0.id) }.map(\.ru)) && Set(listedPlaces).count == listedPlaces.count,
      "every place is listed once, nothing is lost")
for name in listedPlaces { check(mapped("global.openHome", ["place": .string(name)]) == AppGuide.command(AppGuide.place(named: name)?.id ?? "?"), "«\(name)» opens by its name") }
// Не входит всё — уступают редкие просьбы, а не последние в списке; порядок прежний.
let heavy = (0..<12).map { AssistantTool("screen.t\($0)", String(repeating: "д", count: 1_040)) }
let squeezed = AssistantLimits.tools([AssistantTool("global.point", String(repeating: "п", count: 900))] + heavy + [AssistantTool("global.tour", "Экскурсия"), AssistantTool("studio.undo", "Вернуть")])
check(squeezed.map(\.name) == heavy.map(\.name) + ["global.tour", "studio.undo"], "rare tools give way: \(squeezed.map(\.name))")
check(mapped("global.point", ["name": .string("Чеки")]) == .point("receipt") && mapped("global.point", ["name": .string("Настройки")]) == .openFeature("settings"), "point: a route or just open: \(String(describing: mapped("global.point", ["name": .string("Чеки")])))")

// Сервер режет описание до 400 знаков, аргумент — до 240: обрезанное Ника не увидит.
for tool in allTools {
    check(tool.description.count <= AssistantLimits.toolDescription, "\(tool.name): description is \(tool.description.count)")
    for (arg, text) in tool.args { check(text.count <= AssistantLimits.toolArgument, "\(tool.name).\(arg): \(text.count)") }
}
let customFeatures = AssistantToolCatalog.global(context: AssistantContext(features: ["walk": "Paseo en vídeo", "tab.objects": "Proyectos"]))
let customPlaces = customFeatures.filter { $0.args["place"] != nil }
check(customPlaces.count == 1 && customPlaces[0].description == "Открыть в «Proyectos»: Paseo en vídeo", "names come from the app's language: \(customPlaces)")
check(AssistantActionMapper.command(AssistantAction("global.openDesign", args: ["place": .string("Paseo en vídeo")]), context: AssistantContext(features: ["walk": "Paseo en vídeo"]))
      == .openFeature("walk"), "a place by its name in the app's language")

// MARK: Действия: приведение аргументов

check(mapped("studio.recolorItem", ["name": .string("диван"), "color": .string("серый")]) == .studio(.recolorItem(name: "диван", color: "#8C8C8C")), "colour word → hex")
check(mapped("studio.recolorItem", ["color": .string("#8a8a8a")]) == .studio(.recolorItem(name: nil, color: "#8A8A8A")), "hex colour, selected item")
check(mapped("studio.recolorItem", ["color": .string("красивый")]) == nil, "unknown colour → nil")
check(mapped("studio.removeItem") == .studio(.deleteSelected), "remove without a name → the selection")
check(mapped("studio.removeItem", ["name": .string("  ")]) == .studio(.deleteSelected), "blank name → the selection")
check(mapped("removeItem", ["name": .string("ковёр")]) == .studio(.removeItem(name: "ковёр", room: nil)), "bare tool name")
check(mapped("studio_remove_item", ["name": .string("ковёр"), "room": .string("здесь")]) == .studio(.removeItem(name: "ковёр", room: nil)), "snake case, «здесь» → current room")
check(mapped("studio.moveItem", ["name": .string("диван"), "meters": .string("50 см")]) == .studio(.moveItem(name: "диван", direction: nil, meters: 0.5, toward: nil)), "centimetres as text")
check(mapped("studio.moveItem", ["name": .string("диван"), "direction": .string("влево"), "toward": .string("window")]) == .studio(.moveItem(name: "диван", direction: "left", meters: nil, toward: "окно")), "Russian direction, English anchor")
check(mapped("studio.moveItem", ["name": .string("диван")]) == .studio(.selectItem(name: "диван", room: nil)), "move with nowhere to go selects")
check(mapped("studio.resizeItem", ["width": .number(120), "depth": .string("60 см")]) == .studio(.resizeItem(name: nil, width: 1.2, depth: 0.6, height: nil)), "sizes in centimetres")
check(mapped("studio.resizeItem", ["name": .string("стол")]) == nil, "resize without sizes → nil")
check(mapped("studio.rotateItem", ["name": .string("кровать"), "degrees": .string("-45")]) == .studio(.rotateItem(name: "кровать", degrees: -45)), "negative degrees as text")
check(mapped("studio.rotateItem", ["name": .string("кровать")]) == .studio(.rotateItem(name: "кровать", degrees: 90)), "default quarter turn")
check(mapped("studio.addWall", ["at": .number(50), "axis": .string("вдоль")]) == .studio(.addWall(room: nil, axis: "along", at: 0.5)), "percent and Russian axis")
check(mapped("studio.addWall") == .studio(.addWall(room: nil, axis: nil, at: nil)), "wall with defaults")
check(mapped("studio.setWallLength", ["number": .string("3"), "meters": .string("420 см")]) == .studio(.setWallLength(room: nil, number: 3, meters: 4.2)), "wall length from text")
check(mapped("studio.setWallLength", ["meters": .number(4)]) == nil, "wall length needs a wall number")
check(mapped("studio.setCeilingHeight", ["meters": .number(270)]) == .studio(.setCeilingHeight(room: nil, meters: 2.7)), "ceiling in centimetres")
check(mapped("studio.addOpening", ["kind": .string("окно"), "wall": .number(2), "width": .number(90)]) == .studio(.addOpening(kind: "window", room: nil, wall: 2, width: 0.9)), "window in Russian")
check(mapped("studio.removeOpening", ["kind": .string("арка")]) == .studio(.removeOpening(kind: "arch", room: nil, wall: nil)), "arch in Russian")
check(mapped("studio.add", ["kind": .string("диван"), "near": .string("окно")]) == .studio(.add(kind: "sofa", room: nil, near: "window")), "furniture word → kind")
check(mapped("studio.finish", ["surface": .string("стены"), "query": .string("серый"), "room": .string("здесь")]) == .studio(.finish(surface: .walls, query: "серый", room: nil)), "surface in Russian")
check(mapped("studio.daylight", ["hour": .string("18:30")]) == .studio(.daylight(hour: 18.5)), "clock time")
check(mapped("studio.camera", ["view": .string("сверху")]) == .studio(.camera(.top)), "camera in Russian")
check(mapped("studio.camera", ["view": .string("eye")]) == .studio(.open("camera-eye")), "eye level is a studio request")

// MARK: Студия: листы, вид и привязки, снимок, комнаты
check(mapped("studio.open", ["what": .string("смета")]) == .studio(.open("estimate")), "estimate in Russian")
check(mapped("studio.open", ["what": .string("settings")]) == .studio(.open("settings")), "settings raw")
check(mapped("studio.open", ["what": .string("каталог")]) == .studio(.open("sheet-furniture")), "catalog sheet")
check(mapped("studio.open", ["what": .string("catalog-search:торшер")]) == .studio(.searchCatalog("торшер")), "catalog search request")
check(mapped("studio.open", ["what": .string("черновик")]) == .studio(.open("draft")), "draft in Russian")
check(mapped("studio.open", ["what": .string("непонятно")]) == nil, "unknown request → nil")
check(mapped("studio.estimate") == .studio(.open("estimate")), "estimate tool alias")
check(mapped("studio.viewPref", ["pref": .string("snap_walls"), "on": .bool(false)]) == .studio(.viewPref("snapWalls", false)), "snap to walls off")
check(mapped("studio.viewPref", ["pref": .string("привязка к сетке"), "on": .string("да")]) == .studio(.viewPref("snapGrid", true)), "grid in Russian")
check(mapped("studio.viewPref", ["pref": .string("скрыть мебель")]) == .studio(.viewPref("hideFurniture", true)), "hide furniture, on by default")
check(mapped("studio.viewPref", ["pref": .string("lightBackground"), "on": .bool(true)]) == .studio(.viewPref("lightBackground", true)), "light studio background")
check(mapped("studio.hideFurniture", ["on": .bool(false)]) == .studio(.viewPref("hideFurniture", false)), "pref name as the tool")
check(mapped("studio.units", ["units": .string("метры")]) == .studio(.units("m")), "units in Russian")
check(mapped("studio.units", ["units": .string("millimeters")]) == .studio(.units("mm")), "units in English")
check(mapped("studio.aspect", ["aspect": .string("16x9")]) == .studio(.aspect("16:9")), "aspect with x")
check(mapped("studio.aspect", ["aspect": .string("вертикальный")]) == .studio(.aspect("9:16")), "vertical frame")
check(mapped("studio.aspect", ["aspect": .string("1:1")]) == nil, "unknown aspect → nil")
check(mapped("studio.elevateItem", ["name": .string("полка"), "meters": .string("0")]) == .studio(.elevateItem(name: "полка", meters: 0)), "to the floor")
check(mapped("studio.elevateItem", ["meters": .number(120)]) == .studio(.elevateItem(name: nil, meters: 1.2)), "height in centimetres")
check(mapped("studio.elevateItem", ["name": .string("полка")]) == nil, "elevate without height → nil")
check(mapped("studio.mirrorItem") == .studio(.mirrorItem(name: nil)), "mirror the selection")
check(mapped("studio.renameRoom", ["room": .string("спальня"), "name": .string("детская")]) == .studio(.renameRoom(room: "спальня", name: "Детская")), "rename capitalises")
check(mapped("studio.renameRoom", ["room": .string("спальня")]) == nil, "rename without a name → nil")
check(mapped("studio.addRoom", ["width": .number(3), "depth": .string("400 см")]) == .studio(.addRoom(name: nil, width: 3, depth: 4)), "add room sizes")
check(mapped("studio.addRoom") == .studio(.addRoom(name: nil, width: nil, depth: nil)), "add room, default size")
check(mapped("studio.deleteRoom", ["room": .string("здесь")]) == .studio(.deleteRoom(room: nil)), "delete the current room")
check(mapped("studio.searchCatalog", ["query": .string("диван")]) == .studio(.searchCatalog("диван")), "catalog search")
check(mapped("studio.searchCatalog") == .studio(.open("sheet-search")), "search without a query opens search")
check(AssistantVocabulary.studioViewLine(snapWalls: true, snapObjects: false, snapGrid: false, lockWalls: true, hideFurniture: false, dimsInside: true,
                                         dimsOutside: false, units: "m").contains("привязка к стенам вкл"), "view line for «что тут»")
check(mapped("studio.level", ["number": .number(2)]) == .studio(.level(2)) && mapped("studio.level", ["number": .number(0)]) == nil, "level from 1")
check(mapped("Studio/Remove-Item", ["name": .string("ковёр")]) == .studio(.removeItem(name: "ковёр", room: nil)) && mapped("global_tour") == .tour, "scope with other separators")
check(mapped("global.calculator", ["kind": .string("плитка"), "area": .string("20")]) == .calculator(kind: "tiles", values: ["area": 20]), "calculator by word")
check(mapped("global.calculator", ["kind": .string("screed"), "area": .number(20), "thickness": .string("5 см")]) == .calculator(kind: "screed", values: ["area": 20, "thickness": 50]), "thickness converted to the field unit")
check(mapped("global.calculator", ["kind": .string("пицца")]) == nil, "unknown calculator")
check(mapped("global.budget", ["amount": .string("1,5 млн")]) == .budget(1_500_000), "amount in words")
check(mapped("global.budget", ["amount": .number(0)]) == nil, "zero budget")
check(mapped("global.spend", ["amount": .number(5000), "item": .string("плитка")]) == .spend(5000, item: "Отделка"), "spend item → budget line")
check(mapped("global.openTab", ["tab": .string("смета")]) == .openTab(.money) && mapped("global.openTab", ["tab": .string("money")]) == .openTab(.money), "tab in Russian")
check(mapped("global.openTab", ["tab": .string("objects")]) == .openTab(.objects) && mapped("global.openTab", ["tab": .string("Объекты")]) == .openTab(.objects)
      && mapped("global.openTab", ["tab": .string("объект")]) == .openTab(.home) && mapped("global.openTab", ["tab": .string("работы")]) == .openTab(.works)
      && mapped("global.openTab", ["tab": .string("Поиск")]) == .openTab(.search), "the list of projects vs the open one")
check(mapped("global.openFeature", ["id": .string("Скан комнаты")]) == .scan(.room), "feature by name")
check(mapped("global.openFeature", ["id": .string("DESIGN")]) == .openFeature("design"), "feature id, any case")
check(mapped("global.openFeature", ["id": .string("телепорт")]) == nil, "unknown feature")
check(mapped("global.openMoney", ["place": .string("чеки")]) == .openFeature("receipt") && mapped("open_works", ["place": .string("Приемка")]) == .openFeature("acceptance"), "place in any form")
check(mapped("global.openMoney", ["place": .string("телепорт")]) == .openTab(.money) && mapped("global.openWorks") == .openTab(.works), "unknown place → its section")
check(mapped("global.openRoom", ["room": .string("Кухня"), "part": .string("смета")]) == .openRoom("Кухня", part: .estimate)
      && mapped("global.openRoom", ["room": .string("Спальня")]) == .openRoom("Спальня", part: nil) && mapped("global.openRoom") == nil, "room page")
check(mapped("global.support", ["operator": .string("да")]) == .support(operator: true), "operator as text")
check(mapped("global.support") == .support(operator: false), "support chat by default")
check(mapped("global.contact", ["role": .string("прораб")]) == .contact(role: "foreman", trade: nil, message: false), "role in Russian")
check(mapped("global.contact", ["trade": .string("электрик"), "message": .bool(true)]) == .contact(role: nil, trade: "electrician", message: true), "trade in Russian")
check(mapped("global.objectKind", ["kind": .string("квартира"), "floor": .number(7)]) == .objectKind(kind: "apartment", floor: 7), "object kind in Russian")
check(mapped("global.tour") == .tour && mapped("global.cancel") == .cancel && mapped("undo") == .studio(.undo), "commands without arguments")
check(mapped("calc.set", ["area": .number(20)]) == nil && mapped("") == nil && mapped("studio.teleport") == nil, "other screens and unknown tools → nil")

// MARK: Ответ сервера: терпимый разбор

func reply(_ json: String) -> AssistantReply? { try? JSONDecoder().decode(AssistantReply.self, from: Data(json.utf8)) }
let messy = reply(#"{"text":"Привет","actions":[{"tool":"studio.undo"},{"name":"studio.removeItem","arguments":"{\"name\":\"ковёр\"}"},5,{"name":""}],"remember":"Зовут Анна","forget":null,"expectReply":"true","emotion":"HAPPY"}"#)
check(messy?.say == "Привет", "say from «text»")
check(messy?.actions.map(\.name) == ["studio.undo", "studio.removeItem"], "broken actions are skipped: \(String(describing: messy?.actions))")
check(messy?.actions.last?.string("name") == "ковёр", "arguments as a JSON string")
check(messy?.remember == ["Зовут Анна"] && messy?.forget == [], "remember as one string, forget null")
check(messy?.expectReply == true && messy?.emotion == "neutral", "expectReply as text, unknown emotion")
let single = reply(#"{"say":"Ок","actions":{"name":"global.tour"},"expectReply":1,"emotion":"good"}"#)
check(single?.actions.map(\.name) == ["global.tour"] && single?.expectReply == true && single?.emotion == "good", "one action object, number as bool")
let bare = reply("{}")
check(bare?.say == "" && bare?.actions.isEmpty == true && bare?.expectReply == false, "empty reply")
check(reply(#"{"say":"x","actions":["studio.undo"]}"#)?.actions.first?.name == "studio.undo", "action as a plain string")
let full = AssistantReply(say: "Готово", actions: [action("studio.undo"), action("studio.removeItem", ["name": .string("ковёр"), "n": .number(2), "b": .bool(true)])],
                          remember: ["Зовут Анна"], forget: ["старое"], expectReply: true, emotion: "good")
let fullJSON = try String(decoding: JSONEncoder().encode(full), as: UTF8.self)
check(reply(fullJSON) == full, "reply round trip")
let tools = [AssistantTool("studio.removeItem", "Убрать"), AssistantTool("global.tour", "Экскурсия")]
let raw = AssistantReply(say: String(repeating: "а", count: 900), actions: [action("removeItem"), action("studio_remove_item"), action("calc.set"), action("GLOBAL.TOUR")],
                         remember: (0..<15).map { "факт \($0)" })
let limited = raw.limited(to: tools)
check(limited.actions.map(\.name) == ["studio.removeItem", "studio.removeItem", "global.tour"], "actions only from the sent tools, canonical names: \(limited.actions.map(\.name))")
check(limited.say.count == AssistantLimits.say && limited.say.hasSuffix("…") && limited.remember.count == 10, "say and facts clipped")

// MARK: Пределы запроса

let turns = (0..<15).map { AssistantTurn(role: $0 % 2 == 0 ? "user" : "ASSISTANT", text: "реплика \($0)") }
let history = AssistantLimits.history(turns)
check(history.count == 12 && history.first?.text == "реплика 3" && history.last?.text == "реплика 14", "last 12 turns")
check(history.allSatisfy { ["user", "assistant"].contains($0.role) }, "roles normalised")
let long = AssistantLimits.history([AssistantTurn(role: "user", text: String(repeating: "я", count: 1400)), AssistantTurn(role: "user", text: String(repeating: "б", count: 1400)),
                                    AssistantTurn(role: "user", text: String(repeating: "в", count: 1400)), AssistantTurn(role: "user", text: String(repeating: "г", count: 1400)),
                                    AssistantTurn(role: "user", text: String(repeating: "д", count: 1400))])
check(long.count == 4 && long.reduce(0) { $0 + $1.text.count } <= AssistantLimits.historyCharacters && long.first?.text.first == "б", "history fits 6000 characters")
check(AssistantLimits.memory((0..<50).map { "факт \($0)" }).count == 40, "40 facts at most")
check(AssistantLimits.tools([AssistantTool("a.x", "1"), AssistantTool("a.x", "2"), AssistantTool("", "3")]).map(\.description) == ["1"], "tools deduplicated")
check(AssistantLimits.language("ru-RU") == "ru" && AssistantLimits.language("zh-Hans") == "zh" && AssistantLimits.language("es_ES") == "es" && AssistantLimits.language("de") == "ru", "language codes")
check(AssistantLimits.clip("  привет  ", 10) == "привет" && AssistantLimits.clip("абвгдежзик", 5) == "абвг…", "clip")

// MARK: Звук

check(AssistantAudio.looksLikeAudio(Data([0x49, 0x44, 0x33, 0x04, 0, 0, 0, 0])), "ID3 mp3")
check(AssistantAudio.looksLikeAudio(Data([0xFF, 0xFB, 0x90, 0x64])), "MPEG frame")
check(AssistantAudio.looksLikeAudio(Data("RIFF\u{0}\u{0}\u{0}\u{0}WAVEfmt ".utf8)), "WAV")
check(!AssistantAudio.looksLikeAudio(Data(#"{"error":"x"}"#.utf8)) && !AssistantAudio.looksLikeAudio(Data()), "JSON is not audio")

// MARK: Память о человеке

var memory = AssistantMemoryStore()
let t0 = Date(timeIntervalSince1970: 1_000)
var result = memory.merge(remember: ["Меня зовут Анна", "Любит серый цвет", "  "], forget: [], now: t0)
check(memory.facts.count == 2 && result.added == 2, "two facts remembered")
result = memory.merge(remember: ["меня зовут  Анна!"], forget: [], now: t0.addingTimeInterval(10))
check(memory.facts.count == 2 && result.added == 0, "the same fact is not repeated")
memory.merge(remember: ["Зовут Анна"], forget: [], now: t0.addingTimeInterval(20))
check(memory.facts.count == 2 && memory.facts.contains { $0.text == "Зовут Анна" } && !memory.facts.contains { $0.text == "Меня зовут Анна" }, "a contained fact is replaced by the new one")
memory.merge(remember: ["Анна"], forget: [], now: t0.addingTimeInterval(30))
check(memory.facts.count == 3, "a one-word fact does not swallow a longer one")
result = memory.merge(remember: [], forget: ["серый цвет"], now: t0.addingTimeInterval(40))
check(result.removed == 1 && !memory.facts.contains { $0.text.contains("серый") }, "forget by part of the fact")
memory.merge(remember: ["Ремонт в двушке на 7 этаже"], forget: [], now: t0.addingTimeInterval(50))
memory.merge(remember: [], forget: ["ремонт двушки"], now: t0.addingTimeInterval(60))
check(!memory.facts.contains { $0.text.contains("двушке") }, "forget by word stems")
check(memory.facts.contains { $0.text == "Зовут Анна" }, "unrelated facts stay")
memory.merge(remember: ["Обращаться на ты"], forget: ["всё"], now: t0.addingTimeInterval(70))
check(memory.facts.map(\.text) == ["Обращаться на ты"], "forget everything, then remember")
var big = AssistantMemoryStore()
for i in 0..<70 { big.merge(remember: ["Факт номер \(i) про объект"], forget: [], now: Date(timeIntervalSince1970: Double(i))) }
check(big.facts.count == AssistantMemoryStore.cap, "60 facts at most")
check(!big.facts.contains { $0.text == "Факт номер 0 про объект" } && big.facts.contains { $0.text == "Факт номер 69 про объект" }, "the least recently used go first")
let prompt = big.promptFacts(limit: 40)
check(prompt.count == 40 && prompt.first == "Факт номер 69 про объект", "prompt facts: newest first, 40 at most")
check(big.promptFacts(limit: 40, maxCharacters: 50).count == 2, "prompt facts fit the character limit")
let storedJSON = #"{"facts":["Зовут Анна",{"text":"Любит серый"},5,{"id":"not-a-uuid","text":"Дача"},{"text":""}]}"#
let stored = try? JSONDecoder().decode(AssistantMemoryStore.self, from: Data(storedJSON.utf8))
check(stored?.facts.map(\.text) == ["Зовут Анна", "Любит серый", "Дача"], "lenient memory: strings, objects, broken items")
check((try? JSONDecoder().decode(AssistantMemoryStore.self, from: Data(#"["а б", "в г"]"#.utf8)))?.facts.count == 2, "memory as a bare array")
let roundTrip = try JSONDecoder().decode(AssistantMemoryStore.self, from: JSONEncoder().encode(big))
check(roundTrip == big, "memory round trip")

// MARK: Речь кусками

check(SpeechChunker.clean("**Итого:** 5 000 ₽ за 20 м² 😊") == "Итого: 5 000 руб. за 20 кв. м", "clean: markdown, rouble, square metres, emoji: «\(SpeechChunker.clean("**Итого:** 5 000 ₽ за 20 м² 😊"))»")
check(SpeechChunker.clean("Размер 3x4 м, ⟦id:42⟧ см. [ссылку](https://x.ru)") == "Размер 3 на 4 м, см. ссылку", "clean: ×, marks, links: «\(SpeechChunker.clean("Размер 3x4 м, ⟦id:42⟧ см. [ссылку](https://x.ru)"))»")
check(SpeechChunker.clean("# Заголовок\n- первый пункт\n- второй") == "Заголовок. первый пункт. второй.", "clean: headings and bullets")
check(SpeechChunker.clean("Объём 2 м³ ≈ 4 мешка → хватит") == "Объём 2 куб. м около 4 мешка — хватит", "clean: cubic metres, ≈, arrow: «\(SpeechChunker.clean("Объём 2 м³ ≈ 4 мешка → хватит"))»")
check(SpeechChunker.clean("Area 20 m² × 2") == "Area 20 square meters by 2", "clean in English: «\(SpeechChunker.clean("Area 20 m² × 2"))»")
check(SpeechChunker.clean("Смотрите https://example.com/a?b=1 тут") == "Смотрите тут", "clean: URLs")
// Реплика — целиком одним куском: отдельные предложения модель каждый раз играет заново, голос прыгал посреди ответа.
check(SpeechChunker.pieces("Привет! Это первый ответ. **Второе** предложение здесь 😊") == ["Привет! Это первый ответ. Второе предложение здесь"], "the reply is one piece")
check(SpeechChunker.split("Площадь 20 кв. м. Цена 5 тыс. руб. за метр.") == ["Площадь 20 кв. м.", "Цена 5 тыс. руб. за метр."], "abbreviations do not end sentences")
check(SpeechChunker.split("Длина 2.5 метра. Ширина 3.") == ["Длина 2.5 метра.", "Ширина 3."], "decimal point is not a sentence end")
check(SpeechChunker.pieces("😊 **").isEmpty && SpeechChunker.pieces("").isEmpty, "nothing to say")
// Язык приложения, а не буквы: английская фраза с русским названием комнаты читается по‑английски; футы и дюймы — словами.
check(SpeechChunker.clean("Done: wall 2 in «Гостиная», 12 m².", language: "en") == "Done: wall 2 in “Гостиная”, 12 square meters.", "en with a Russian room name")
check(SpeechChunker.clean("Wall 3: 12′ 0″. Ceiling: 8′ 10 ½″.", language: "en") == "Wall 3: 12 feet. Ceiling: 8 feet 10 and a half inches.", "feet and inches aloud")
check(SpeechChunker.clean("Painting: 200 sq ft, 5 ½″ gap", language: "en") == "Painting: 200 square feet, 5 and a half inches gap", "sq ft and half inches")
check(SpeechChunker.clean("Sofa 1,80 × 0,90 m, 0,45 m to the wall, ₽54,900", language: "en") == "Sofa 1.80 by 0.90 m, 0.45 m to the wall, 54,900 rubles", "decimal comma in English")
check(SpeechChunker.clean("Sofá «Luna» 1,80 m", language: "es") == "Sofá «Luna» 1,80 m", "Spanish keeps «» and the decimal comma")
check(SpeechChunker.clean("Готово: «Гостиная», 2,5 м", language: "ru") == "Готово: «Гостиная», 2,5 м", "Russian unchanged")
check(SpeechChunker.split("Opening “House in the Pines.” Next step.") == ["Opening “House in the Pines.”", "Next step."], "closing curly quote stays with its sentence")
// Футы и дюймы — словами на языке голоса: «1 inch», «2 фута 11 с половиной дюймов», «pies», «英尺».
check(SpeechChunker.clean("Make wall 3 8′ 1″ long? Move 1′ 0 ½″, then ½″.", language: "en")
      == "Make wall 3 8 feet 1 inch long? Move 1 foot and a half inch, then half an inch.", "en: 1 inch, 1 foot, half an inch")
check(SpeechChunker.clean("1 sq ft, 1,312 sq ft, 20.5 yd³", language: "en") == "1 square foot, 1,312 square feet, 20.5 cubic yards", "en: square foot, cubic yards")
check(SpeechChunker.clean("Стена 3: 13′ 1 ½″, проём 2′ 11 ½″, 21′ 2″, покраска 215 sq ft, 2,5 sq ft", language: "ru")
      == "Стена 3: 13 футов полтора дюйма, проём 2 фута 11 с половиной дюймов, 21 фут 2 дюйма, покраска 215 квадратных футов, 2,5 квадратного фута",
      "ru: feet and inches in Russian words")
check(SpeechChunker.clean("¿Hacer la pared 3 de 8′ 1″ de largo? 12 m², 200 sq ft", language: "es")
      == "¿Hacer la pared 3 de 8 pies 1 pulgada de largo? 12 metros cuadrados, 200 pies cuadrados", "es: pies, pulgadas, metros cuadrados")
check(SpeechChunker.clean("改为 8′ 1″，2′ 11 ½″，200 sq ft", language: "zh") == "改为 8英尺1英寸，2英尺11.5英寸，200平方英尺", "zh: 英尺 and 英寸")
let words = Array(repeating: "слово", count: 240)
let parts = SpeechChunker.pieces(words.joined(separator: " "))
check(parts.count == 3 && parts.allSatisfy { $0.count <= SpeechChunker.limit }, "without full stops: by words, within the server limit: \(parts.map(\.count))")
check(parts.joined(separator: " ").split(separator: " ").map(String.init) == words, "long text: nothing lost")
let advice = String(repeating: "Сначала выровняйте стены по маякам, потом загрунтуйте их и дайте высохнуть сутки. ", count: 14)
let large = SpeechChunker.pieces(advice)
check(large.count == 2 && large.allSatisfy { $0.count <= SpeechChunker.limit && $0.hasSuffix("сутки.") } && large[0].count > 560, "a very long reply: large parts, only at the end of a sentence: \(large.map(\.count))")

// MARK: Словари для разбора

check(AssistantVocabulary.furnitureKind("диваны") == "sofa" && AssistantVocabulary.furnitureKind("sofa") == "sofa" && AssistantVocabulary.furnitureKind("ковёр") == "decor", "furniture kinds")
check(AssistantVocabulary.furnitureKind("кухня") == "kitchen" && AssistantVocabulary.furnitureKind("облако") == nil, "kitchen; unknown")
check(AssistantVocabulary.calculatorKind("плитка") == "tiles" && AssistantVocabulary.calculatorKind("screed") == "screed", "calculator kinds")
check(AssistantVocabulary.contactTrade("электрик") == "electrician" && AssistantVocabulary.contactRole("прораб") == "foreman" && AssistantVocabulary.contactRole("УК") == "management", "contacts")
check(AssistantVocabulary.spendItem("плитка") == "Отделка" && AssistantVocabulary.spendItem("Кровля") == "Кровля" && AssistantVocabulary.spendItem("подарок") == "подарок", "spend items")

// MARK: Числа, посторонняя речь, второй круг

check(AssistantNumber.parse("20,000") == 20_000 && AssistantNumber.parse("1,500,000") == 1_500_000, "thousands with commas")
check(AssistantNumber.parse("1.500.000") == 1_500_000 && AssistantNumber.parse("1 500") == 1_500, "thousands with dots and spaces")
check(AssistantNumber.parse("2,5") == 2.5 && AssistantNumber.parse("0,125") == 0.125 && AssistantNumber.parse("2.5 м") == 2.5, "decimals")
check(AssistantNumber.parse("1,234.5") == 1234.5 && AssistantNumber.parse("1.234,5") == 1234.5, "mixed separators")
check(AssistantNumber.parse("-90") == -90 && AssistantNumber.parse("−15") == -15 && AssistantNumber.parse("abc") == nil, "signs and garbage")
check(AssistantValue.string("бюджет 20,000").number == 20_000 && AssistantValue.string("2,5 м").number == 2.5, "AssistantValue numbers")
check(AssistantActionMapper.number(.string("1,500,000")) == 1_500_000, "mapper: grouped number")
check(AssistantVocabulary.amount("budget 20,000") == 20_000 && AssistantVocabulary.amount("2,5 метра") == 2.5, "offline parser: grouped number and decimal")
check(AssistantNumber.ungroup("на 0,125 и 2,5") == "на 0,125 и 2,5" && AssistantNumber.ungroup("20,000 и 1.500.000") == "20000 и 1500000", "ungroup keeps decimals")

let quiet = reply(#"{"addressed":false,"say":"","actions":[]}"#)
check(quiet?.addressed == false && quiet?.isMeaningful == false, "not addressed")
check(reply(#"{"say":"Привет"}"#)?.addressed == true && reply(#"{"say":"Привет","addressed":"true"}"#)?.isMeaningful == true, "old server: addressed by default")
check(reply(#"{"addressed":true,"say":"","actions":[]}"#)?.isMeaningful == false, "empty reply is not meaningful")
check(AssistantSpeech.isNoise("угу", expectingReply: false) && AssistantSpeech.isNoise("Ну да", expectingReply: false), "interjections are noise")
check(!AssistantSpeech.isNoise("да", expectingReply: true) && !AssistantSpeech.isNoise("убери ковёр", expectingReply: false), "answers and requests are not")
check(AssistantSpeech.isNoise("а", expectingReply: true) && AssistantSpeech.isNoise(" ,. ", expectingReply: true), "one letter or nothing")
check(!AssistantSpeech.isNoise("停", expectingReply: false) && AssistantSpeech.isNoise("嗯", expectingReply: false), "Chinese: one character can be a request")
// «Сколько комнат?» — «3»: ответ; без вопроса одна цифра — обрывок.
check(!AssistantSpeech.isNoise("3", expectingReply: true) && !AssistantSpeech.isNoise("5.", expectingReply: true)
      && AssistantSpeech.isNoise("3", expectingReply: false), "one digit answers a question")
// Ника ждёт ответа и тогда, когда сервер не сказал expectReply, а её фраза — вопрос.
check(AssistantSpeech.expectsReply(AssistantReply(say: "Какой бюджет?")) && AssistantSpeech.expectsReply(AssistantReply(say: "预算多少？"))
      && AssistantSpeech.expectsReply(AssistantReply(say: "Открыла смету.", expectReply: true))
      && !AssistantSpeech.expectsReply(AssistantReply(say: "Открыла смету.")), "a question expects a reply")
// По имени — к Нике (и «Ники», «Нике»); «Никита» — другое имя.
check(AssistantSpeech.names("Ника", in: "Ника, открой смету") && AssistantSpeech.names("Ника", in: "спроси у Ники бюджет")
      && !AssistantSpeech.names("Ника", in: "Никита пришёл") && !AssistantSpeech.names("Ника", in: "открой смету"), "addressed by name")
let queryTools = [AssistantTool("studio.listItems", "Назвать, что стоит в комнате"), AssistantTool("studio.removeItem", "Убрать предмет"),
                  AssistantTool("plan.info", "Узнать размеры комнаты")]
check(AssistantToolCatalog.isQuery("studio.listItems", in: queryTools) && AssistantToolCatalog.isQuery("plan.info", in: queryTools), "query tools")
check(!AssistantToolCatalog.isQuery("studio.removeItem", in: queryTools) && !AssistantToolCatalog.isQuery("nope", in: queryTools), "action tools")
check(AssistantToolCatalog.studio.filter { AssistantToolCatalog.isQuery($0.name, in: AssistantToolCatalog.studio) }.map(\.name) == ["studio.listItems", "studio.listDetails"], "studio query tools")
let clipped = AssistantLimits.results((0..<12).map { AssistantResult(name: "studio.removeItem", ok: $0 % 2 == 0, text: String(repeating: "т", count: 900)) })
check(clipped.count == 8 && clipped.allSatisfy { $0.text.count <= 600 } && clipped[1].ok == false, "results clipped")

// MARK: «Да» или «нет» на подтверждение

for yes in ["да", "Да.", "да, давай", "Да, конечно, записывай", "ага", "угу", "давай", "конечно", "верно", "всё верно", "удаляй", "так и есть",
            "ну да", "да пожалуйста", "да, удали стену", "да, убирай её", "yes", "Yeah, do it", "okay do it", "go ahead", "sure", "yes, remove it",
            "sí", "sí, de acuerdo", "vale", "好的", "是的。", "确认"] {
    check(AssistantConfirm.answer(yes) == .yes, "confirm yes: \(yes)")
}
for no in ["нет", "Нет!", "не", "не надо", "да нет, не надо", "нет, давай", "нет, спасибо", "отмена", "отмени", "отмени это", "стоп", "подожди",
           "я передумал", "не записывай", "не удаляй стену", "не сейчас", "no", "nope", "don't", "don't do that", "cancel", "never mind",
           "no, espera", "no lo hagas", "不要", "取消", "算了", "нет, без видеоролика", "нет, может потом", "не будем", "не снимай"] {
    check(AssistantConfirm.answer(no) == .no, "confirm no: \(no)")
}
for other in ["да, только сумма пять тысяч", "да, но на клей", "да, и ещё добавь задачу", "да, удали стену три", "да на кухне",
              "нет, убери стол", "нет, запиши 5000", "не так, сумма другая", "запиши ещё задачу купить клей", "сколько я потратил", "", "  ",
              "нетрудно было бы проверить", "да не на плитку а на клей и вообще пересчитай всё", "sí, para la cocina", "yes but make it 5000",
              "no, make it 5000", "好的谢谢你帮我再算一下"] {
    check(AssistantConfirm.answer(other) == .other, "confirm other: \(other)")
}
// Платное (рендер, кино‑прогулка): только чистое «да»; отказ, «потом» и вопрос о цене кредиты не тратят.
for yes in ["да", "да, делаем", "конечно", "давай", "да, снимай", "хорошо", "да, без проблем", "я не против", "yes", "sure, go ahead", "sí, adelante", "好的",
            "да, начинаем", "начинай", "yes, start", "sí, empieza", "开始吧"] {
    check(AssistantConfirm.answer(yes, strict: true) == .yes, "paid yes: \(yes)")
}
for no in ["давай отменим", "давай потом", "давай позже", "хорошо, без рендера", "давай без рендера", "давай без видеоролика", "не надо видео", "хорошо, я подумаю", "может, потом",
           "okay, skip it", "sure, maybe later", "sí, luego", "нет", "не надо", "нет, без видеоролика", "нет, не снимаем", "не снимай видео",
           "давай не будем снимать видео", "no, skip the video"] {
    check(AssistantConfirm.answer(no, strict: true) == .no, "paid no: \(no)")
}
for other in ["нет, сделай сначала крышу тёмной и потом начни", "да, но крышу потемнее", "можно дешевле?", "да ладно", "да, а сколько это стоит?", "да, только вертикально", "ok, but why so expensive",
              "давай отменим и поставь диван"] {
    check(AssistantConfirm.answer(other, strict: true) == .other, "paid other: \(other)")
}
check(AssistantConfirm.answer("давай отменим") == .no && AssistantConfirm.answer("хорошо, без рендера") == .no, "decline after a yes word")
check(AssistantConfirm.answer("можно дешевле?") == .other && AssistantConfirm.answer("да, без проблем") == .yes, "price question, yes phrase")
// Голое повелительное на «делаем?» — согласие (иначе Ника переспрашивала по кругу); с другим предметом — новая просьба.
for yes in ["Убирай", "убери", "удали его", "убирай уже", "давай, ставь", "запиши", "сделай это, пожалуйста", "remove it", "quítalo"] {
    check(AssistantConfirm.answer(yes) == .yes, "imperative yes: \(yes)")
}
for other in ["убери стол", "поставь диван", "запиши трату на клей", "удали стену три"] {
    check(AssistantConfirm.answer(other) == .other, "imperative with another object: \(other)")
}
check(AssistantConfirm.answer("не убирай") == .no && AssistantConfirm.answer("убирай потом") != .yes, "imperative refusals")
for yes in ["давай рендер", "сделай рендер", "запускай рендер", "снимай видео", "сделай"] {
    check(AssistantConfirm.answer(yes, strict: true) == .yes, "paid imperative yes: \(yes)")
}
for other in ["сделай рендер дешевле", "рендер", "сделай рендер кухни"] {
    check(AssistantConfirm.answer(other, strict: true) == .other, "paid imperative other: \(other)")
}
check(AssistantConfirm.answer("давай без рендера", strict: true) == .no && AssistantConfirm.answer("сделай рендер потом", strict: true) != .yes,
      "paid imperative refusals")
// «Да + просьба» — согласие, только если просьба о том же, о чём спросили: «да, убери стол» на «Убрать „ковёр“?» —
// новая просьба (иначе убрался бы ковёр).
check(AssistantConfirm.answer("да, убери стол", about: "Убрать «ковёр»?") == .other
      && AssistantConfirm.answer("да, убери ковёр", about: "Убрать «ковёр»?") == .yes
      && AssistantConfirm.answer("да, удали стену", about: "Удалить стену 3?") == .yes
      && AssistantConfirm.answer("да, записывай трату", about: "Записать трату 4 500 ₽ — «Плитка»?") == .yes
      && AssistantConfirm.answer("да, убирай её", about: "Убрать «ковёр»?") == .yes, "yes with a request about the same thing")
// Сервер на новую фразу вернул то же, о чём спрашивали («ковер» вместо «ковёр») — то же действие.
check(AssistantRisk.same([.removeItem("ковёр")], [.removeItem("Ковер ")]) && !AssistantRisk.same([.removeItem("ковёр")], [.removeItem("стол")])
      && AssistantRisk.same([.spend(4500, item: "Плитка"), .removeWall(3)], [.spend(4500, item: "плитка"), .removeWall(3)])
      && !AssistantRisk.same([.removeWall(3)], [.removeWall(2)]) && !AssistantRisk.same([], [.removeWall(3)]), "same risks")

// MARK: Что делать только после «да»

func risk(_ name: String, _ args: [String: AssistantValue] = [:]) -> AssistantRisk? { AssistantRisk.of(action(name, args), context: context) }
check(risk("global.budget", ["amount": .number(2_000_000)]) == .budget(2_000_000), "risk: budget")
if case .spend(4500, let item)? = risk("global.spend", ["amount": .number(4500), "item": .string("плитка")]) {
    check(item == AssistantVocabulary.spendItem("плитка"), "risk: spend item as the mapper reads it")
} else { check(false, "risk: spend") }
check(risk("studio.removeItem", ["name": .string("ковёр")]) == .removeItem("ковёр"), "risk: remove item")
check(risk("studio.deleteSelected") == .removeItem(nil), "risk: delete selected")
check(risk("studio.removeWall", ["number": .number(3)]) == .removeWall(3), "risk: remove wall")
check(risk("studio.setWallLength", ["number": .number(2), "meters": .number(3.5)]) == .wallLength(number: 2, meters: 3.5), "risk: wall length")
check(risk("studio.removeOpening", ["kind": .string("door")])?.isPaid == false, "risk: remove opening")
check(risk("studio.render") == .render && risk("studio.render")?.isPaid == true && risk("studio.cineTour")?.isPaid == true, "risk: paid")
check(risk("plan.removeWall", ["number": .number(1)]) == .removeWall(1) && risk("furniture.remove", ["name": .string("тумба")]) == .removeItem("тумба"), "risk: plan editor")
check(risk("shop.clearDone") == .shopClearDone && risk("shop.remove", ["name": .string("клей")]) == .shopRemove("клей"), "risk: shopping")
check(risk("obj.payStage", ["stage": .string("аванс")]) == .payStage("аванс", amount: nil) && risk("calc.reset") == .resetCalculator, "risk: stage and calculator")
for safe in ["studio.add", "studio.moveItem", "studio.addWall", "studio.finish", "studio.undo", "global.task", "global.note", "global.openTab",
             "global.calculator", "shop.add", "shop.check", "obj.taskDone", "plan.undo", "plan.save", "calc.calculate", "nope.nothing"] {
    check(risk(safe, ["name": .string("стол"), "kind": .string("sofa"), "text": .string("купить клей"), "tab": .string("home")]) == nil, "risk: safe \(safe)")
}
check(AssistantRisk.of(.spend(20, item: nil)) == .spend(20, item: nil) && AssistantRisk.of(.studio(.deleteSelected)) == .removeItem(nil), "risk: offline commands")
check(AssistantRisk.of(.task("купить клей")) == nil && AssistantRisk.of(.studio(.undo)) == nil, "risk: offline safe")

// MARK: «Отмени» — без сервера

for undo in ["отмени", "Отмени!", "отмени последнее", "верни как было", "отмени трату", "ну верни назад", "undo", "undo that", "deshacer", "撤销"] {
    check(AssistantSpeech.isUndo(undo), "undo: \(undo)")
}
for not in ["отмени встречу в пятницу", "верни ковёр в гостиную", "отменить подписку на журнал", "убери ковёр", "", "как было бы лучше"] {
    check(!AssistantSpeech.isUndo(not), "not undo: \(not)")
}
for ask in ["Посмотри на фото", "Глянь на мою фотографию", "Сфотографирую — скажи, что это", "Look at this photo, please", "Mira esta foto", "看看照片"] {
    check(AssistantSpeech.wantsPhoto(ask), "asks to look at a photo: \(ask)")
}
for not in ["Сфотографируй чек", "Сними замечание", "Покажи фото кухни", "Посмотри на план", "Фото", "Посмотри, сколько мы потратили на фотографа", "Add a photo to the report"] {
    check(!AssistantSpeech.wantsPhoto(not), "not about a photo question: \(not)")
}

// MARK: «Говори мужским голосом» — без сервера

for (phrase, wish) in [("говори мужским голосом", AssistantSpeech.VoiceWish.male), ("Включи женский голос, пожалуйста", .female), ("мужской голос", .male),
                       ("Смени голос на мужской", .male), ("смени мужской голос на женский", .female), ("поменяй голос", .other),
                       ("переключись на другой голос", .other), ("Speak in a male voice", .male), ("switch to a female voice", .female),
                       ("change your voice", .other), ("habla con voz de hombre", .male), ("voz femenina, por favor", .female),
                       ("говори другим голосом", .other), ("хочу другой голос", .other), ("Можешь мужским голосом?", .male), ("cambia la voz a femenino", .female),
                       ("用男生的声音", .male), ("换成男声", .male), ("用女声说话", .female), ("换个声音", .other)] {
    check(AssistantSpeech.voiceWish(phrase) == wish, "voice wish: \(phrase)")
}
for other in ["запиши заметку голосом", "мужской голос в ролике", "не говори мужским голосом", "голос", "верни голос", "поставь мужской туалет",
              "смени пол в спальне", "поменяй плитку", "женский", "добавь задачу поменять голос диктора", "record a voice note", "", "不要男声",
              // Жалоба «голос другой» — не просьба переключить на мужской.
              "голос другой", "а теперь голос другой", "ну другой голос"] {
    check(AssistantSpeech.voiceWish(other) == nil, "not voice wish: \(other)")
}

// Удаление комнаты — только после «да»; имя и «на ты» запоминаются сразу.
check(AssistantRisk.of(.studio(.deleteRoom(room: "Спальня"))) == .deleteRoom("Спальня"), "delete room asks first")
check(AssistantRisk.same([.deleteRoom("Спальня")], [.deleteRoom("спальня ")]), "delete room: same question")
for said in ["Меня зовут Анна", "давай на ты", "My name is Ann", "我叫安娜"] { check(AssistantMemoryOffer.asked(said), "remember at once: \(said)") }
for said in ["давай на выходных купим плитку", "положи плитку"] { check(!AssistantMemoryOffer.asked(said), "not at once: \(said)") }

// После отказа в согласии: «даю согласие» голосом открывает окно согласия; отрицание и «согласуй» — нет.
for yes in ["даю согласие", "ладно, согласен", "Хорошо, согласна", "разрешаю", "хорошо, разрешаю обработку", "согласие даю",
            "I agree", "ok, I consent", "allow", "acepto", "doy mi consentimiento", "同意", "好的，我同意", "好了，我同意", "я не против",
            "не возражаю", "без проблем", "даю разрешение", "no problem", "you have my permission", "te doy permiso",
            "estoy de acuerdo", "没问题", "我授权"] {
    check(AssistantSpeech.asksForConsent(yes), "asks for consent: \(yes)")
}
for no in ["не согласен", "не разрешаю", "нет", "открой смету", "согласуй смету с заказчиком", "I don't agree", "no acepto",
           "我不同意", "没有同意", "без согласия", "да", "потратил 5000 на плитку", "", "не против, но без нейросети", "no"] {
    check(!AssistantSpeech.asksForConsent(no), "not asking for consent: \(no)")
}
// Без другой просьбы — окно согласия и «Спасибо!»; с просьбой — её после «Разрешить» разберёт сервер.
for only in ["даю согласие", "хорошо, я согласна на обработку нейросетью", "я не против", "ok, I consent", "you have my permission",
             "doy mi consentimiento", "好的，我同意", "没问题"] {
    check(AssistantSpeech.isOnlyConsent(only), "only consent: \(only)")
}
for more in ["согласна, но только пять тысяч", "согласен, посчитай смету", "I agree, show the budget", "我同意，帮我算预算"] {
    check(!AssistantSpeech.isOnlyConsent(more), "consent and a request: \(more)")
}

// MARK: «Что делал ИИ»: что записывается в журнал

let journalCommands: [(AssistantCommand, String?)] = [
    (.budget(300_000), "global.budget"), (.spend(4500, item: "Отделка"), "global.spend"), (.task("купить клей"), "global.task"),
    (.note("пришла плитка"), "global.note"), (.objectKind(kind: "apartment", floor: 5), "global.objectKind"),
    (.studio(.add(kind: "sofa", room: nil, near: "window")), "studio.add"), (.studio(.deleteSelected), "studio.deleteSelected"),
    (.studio(.removeItem(name: "ковёр", room: nil)), "studio.removeItem"), (.studio(.undo), "studio.undo"),
    (.studio(.addWall(room: nil, axis: nil, at: nil)), "studio.addWall"), (.studio(.recolorItem(name: nil, color: "#8C8C8C")), "studio.recolorItem"),
    // Переходы, вид, вопросы и платное (у него строка в истории кредитов) — нет.
    (.openTab(.money), nil), (.openStudio(project: nil, mode: nil), nil), (.calculator(kind: "tile", values: [:]), nil),
    (.studio(.mode(.plan)), nil), (.studio(.camera(.top)), nil), (.studio(.level(2)), nil), (.studio(.render), nil),
    (.studio(.cineTour), nil), (.studio(.walk), nil), (.studio(.selectItem(name: "диван", room: nil)), nil),
    (.studio(.listItems(room: nil)), nil), (.support(operator: false), nil), (.cancel, nil),
]
for (command, expected) in journalCommands {
    check(AssistantJournal.tool(for: command) == expected, "journal tool for \(caseName(command)): \(String(describing: AssistantJournal.tool(for: command)))")
}
// Имена журнала — настоящие инструменты каталога.
let toolNames = Set(allTools.map(\.name))
let studioSamples: [StudioCommand] = [
    .mode(.plan), .add(kind: "sofa", room: nil, near: nil), .deleteSelected, .duplicateSelected, .rotateSelected(degrees: 90),
    .finish(surface: .floor, query: "дуб", room: nil), .daylight(hour: 18), .camera(.top), .level(1), .undo, .redo, .measure,
    .render, .walk, .cineTour, .removeItem(name: "ковёр", room: nil), .selectItem(name: "диван", room: nil),
    .moveItem(name: nil, direction: "left", meters: 1, toward: nil), .rotateItem(name: nil, degrees: 90),
    .resizeItem(name: nil, width: 1, depth: nil, height: nil), .recolorItem(name: nil, color: "#FFFFFF"),
    .replaceItem(name: "стол", kind: "круглый стол"), .addWall(room: nil, axis: nil, at: nil), .removeWall(room: nil, number: 1),
    .setWallLength(room: nil, number: 1, meters: 3), .setCeilingHeight(room: nil, meters: 2.7),
    .addOpening(kind: "door", room: nil, wall: nil, width: nil), .removeOpening(kind: nil, room: nil, wall: nil),
    .listItems(room: nil), .listDetails(room: nil), .open("estimate"), .viewPref("grid", true), .units("cm"),
    .mirrorItem(name: nil), .elevateItem(name: nil, meters: 0.5), .renameRoom(room: nil, name: "Детская"),
    .addRoom(name: nil, width: 3, depth: 4), .deleteRoom(room: nil), .searchCatalog("диван"), .aspect("16:9"),
]
check(Set(studioSamples.map(caseName)) == allStudio, "journal: a sample of every studio command")
let studioViews: Set<String> = ["mode", "daylight", "camera", "level", "measure", "render", "walk", "cineTour", "selectItem", "listItems", "listDetails",
                                 "open", "viewPref", "units", "searchCatalog", "aspect"]
for studio in studioSamples {
    let name = AssistantJournal.tool(for: studio)
    check((name == nil) == studioViews.contains(caseName(studio)), "journal: studio \(caseName(studio)) → \(String(describing: name))")
    if let name { check(name == "studio." + caseName(studio) && toolNames.contains(name), "journal name is a catalog tool: \(name)") }
}
for (command, _) in journalCommands {
    if let name = AssistantJournal.tool(for: command) { check(toolNames.contains(name), "journal name is a catalog tool: \(name)") }
}
let screenTools = [AssistantTool("plan.rooms", "Узнать площадь комнат"), AssistantTool("plan.addWall", "Добавить стену‑перегородку")]
for name in ["plan.save", "shop.add", "shop.clearDone", "obj.payStage", "obj.taskDone", "estimate.set", "estimate.section", "calc.save"] {
    check(AssistantJournal.recordsScreenAction(name, tools: screenTools), "journal records screen action \(name)")
}
// Черновики «Правки плана» и «Студии комнаты» — только «Сохранить»; вопросы и поля калькулятора — нет.
for name in ["plan.addWall", "plan.undo", "plan.straighten", "furniture.remove", "furniture.move", "plan.rooms", "calc.set",
             "calc.calculate", "calc.reset", "global.openTab", "studio.mode", "walk.start", "nothing"] {
    check(!AssistantJournal.recordsScreenAction(name, tools: screenTools), "journal skips screen action \(name)")
}
for same in ["Купленного в списке нет", "Правок нет — сохранять нечего", "«Аванс» и так не оплачен", "«Чистовые работы» и так не оплачен"] {
    check(AssistantJournal.isUnchanged(same, tr: { $0 }), "journal: nothing changed — \(same)")
}
for changed in ["В списке: клей", "Оплачено: Аванс", "План сохранён", "«Аванс» оплачен", "и так не оплачен", ""] {
    check(!AssistantJournal.isUnchanged(changed, tr: { $0 }), "journal: a change — \(changed)")
}
check(AssistantJournal.isUnchanged("“Deposit” is not paid anyway", tr: { $0 == "«%@» и так не оплачен" ? "“%@” is not paid anyway" : $0 }),
      "journal: nothing changed, translated")

// План просьбы: шаги по порядку, цена у рендера, карточка — когда шагов больше одного или есть работа ИИ.
let planTools = [AssistantTool("shop.add", "Добавить в список покупок")]
let plan = AssistantStepPlan.steps([action("global.budget", ["value": .number(2_000_000)]), action("studio.render"), action("shop.add", ["name": .string("клей")]), action("x.unknown")],
                               context: context, tools: planTools, renderCredits: 4, phrase: { r in r == .render ? "рендер HD" : "поставить бюджет" })
check(plan.count == 4, "plan: one step per action")
check(plan[0].title == "Поставить бюджет" && plan[0].credits == nil && !plan[0].byAI, "plan: risky step in question words, free")
check(plan[1].title == "Рендер HD" && plan[1].credits == 4 && plan[1].byAI, "plan: render priced and done by AI")
check(plan[2].title == "Добавить в список покупок" && plan[2].credits == nil, "plan: screen tool by its description")
check(plan[3].title == "x.unknown", "plan: unknown action by name")
check(AssistantStepPlan.total(plan) == 4 && AssistantStepPlan.left(balance: 38, steps: plan) == 34 && AssistantStepPlan.left(balance: nil, steps: plan) == nil, "plan: total and balance left")
check(AssistantStepPlan.showsCard(plan), "plan: card for several steps")
let singleStep = AssistantStepPlan.steps([action("global.budget", ["value": .number(1)])], context: context, tools: [], renderCredits: nil, phrase: { _ in "поставить бюджет" })
check(!AssistantStepPlan.showsCard(singleStep), "plan: one plain step — just the question")
let packRender = AssistantStepPlan.steps([action("studio.render")], context: context, tools: [], renderCredits: 0, phrase: { _ in "рендер" })
check(AssistantStepPlan.showsCard(packRender) && AssistantStepPlan.total(packRender) == 0, "plan: AI step shows the card, from the pack costs 0")

// Что видит Ника: выключенные деньги не уходят ни с экраном, ни в сводке; скрытое помощник называет.
var access = AssistantAccess()
check(access.hiddenNote == nil, "access: everything on — nothing hidden")
check(access.screenDetails(id: "shopping", details: "Плитка 3 шт") == "Плитка 3 шт", "access: money on — shopping details go")
access.money = false
check(access.screenDetails(id: "shopping", details: "Плитка 3 шт") == "", "access: money off — shopping details hidden")
check(access.screenDetails(id: "estimate", details: "Итого 100 000 ₽") == "", "access: money off — estimate details hidden")
check(access.screenDetails(id: "object", details: "Бюджет 500 000 ₽") == "", "access: money off — object money hidden")
check(access.screenDetails(id: "planEditor", details: "Кухня 12 м²") == "Кухня 12 м²", "access: money off — plan details still go")
check(access.hiddenNote?.contains("закупка") == true && access.hiddenNote?.contains("фото") == false, "access: note names only what is hidden")
access.photos = false
access.team = false
check(access.hiddenNote?.contains("фото и акты") == true && access.hiddenNote?.contains("команда и дневник") == true, "access: note names photos and team")

// «Запомнить это?»: просили «запомни» — сразу; иначе — предложить, без повторов и уже известного, не больше трёх.
check(AssistantMemoryOffer.asked("Запомни, что я люблю светлый дуб"), "memory offer: «запомни» — no question")
check(AssistantMemoryOffer.asked("please remember I work from home"), "memory offer: English «remember»")
check(!AssistantMemoryOffer.asked("Фартук на кухне посветлее и подешевле"), "memory offer: plain request — ask first")
let offered = AssistantMemoryOffer.offer(["Кухня — светлое и подешевле", "Зовут Анна", "кухня — светлое и подешевле"],
                                         pending: [], known: ["Зовут Анна"])
check(offered == ["Кухня — светлое и подешевле"], "memory offer: known and repeated facts are not offered")
let kept = AssistantMemoryOffer.offer(["Без глянца на полу", "Детская — спокойные цвета", "Любит дуб"],
                                      pending: ["Кухня — светлое и подешевле"], known: [])
check(kept.count == AssistantMemoryOffer.limit && kept.first == "Кухня — светлое и подешевле", "memory offer: pending first, at most three")
check(AssistantMemoryOffer.offer(["  "], pending: [], known: []).isEmpty, "memory offer: empty facts dropped")

// Конец фразы: обычный разговор — как раньше (1,7–2,9 с), звонок — 1,2 с (обрыв на «и», «в» — 2,0 с, одно слово — 1,8 с,
// точка или вопрос — 1,0 с); без интернета (распознаёт телефон) — на 0,2 с короче; шумно — без тишины на 1 с дольше.
check(AssistantPhraseEnd.pause(for: "Поставь диван у окна", call: true) == 1.2, "phrase end: call waits 1.2 s")
check(AssistantPhraseEnd.pause(for: "Поставь диван и", call: true) == 2.0, "phrase end: call, hanging word — 2.0 s")
check(AssistantPhraseEnd.pause(for: "Открой", call: true) == 1.8, "phrase end: call, one word is often a start — 1.8 s")
check(AssistantPhraseEnd.pause(for: "Да", call: true, expectingReply: true) == 1.2, "phrase end: call, «да» to a question is a whole answer")
check(AssistantPhraseEnd.pause(for: "Сколько осталось заплатить?", call: true) == 1.0, "phrase end: call, question mark — 1.0 s")
check(abs(AssistantPhraseEnd.pause(for: "Поставь диван у окна", call: true, onDevice: true) - 1.0) < 0.001, "phrase end: on-device recognition — 0.2 s shorter")
check(AssistantPhraseEnd.pause(for: "", call: true) == 1.2, "phrase end: call, nothing said yet")
check(AssistantPhraseEnd.pause(for: "Сколько осталось заплатить?", call: false) == 1.7, "phrase end: chat, question — unchanged 1.7 s")
check(AssistantPhraseEnd.pause(for: "покажи кухню и", call: false) == 2.9, "phrase end: chat, hanging word — unchanged 2.9 s")
check(AssistantPhraseEnd.pause(for: "привет", call: false) == 2.2, "phrase end: chat, short phrase — unchanged 2.2 s")
check(AssistantPhraseEnd.pause(for: "открой смету кухни", call: false) == 2.0, "phrase end: chat, plain phrase — unchanged 2.0 s")
check(AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: true, sinceChange: 1.25, quiet: 1.25), "phrase end: call ends 1.2 s after the last word")
check(!AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: true, sinceChange: 0.8, quiet: 0.8), "phrase end: call, 0.8 s is a pause mid-phrase")
check(!AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: true, sinceChange: 1.3, quiet: 0.1), "phrase end: call, still loud — wait")
check(AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: true, sinceChange: 2.25, quiet: 0), "phrase end: call, noisy room — 2.2 s without new words")
check(!AssistantPhraseEnd.isEnd("Поставь диван и", call: true, sinceChange: 1.3, quiet: 1.3), "phrase end: call, hanging word — keep listening")
check(AssistantPhraseEnd.isEnd("Поставь диван и", call: true, sinceChange: 2.05, quiet: 2.05), "phrase end: call, hanging word — 2.0 s")
check(!AssistantPhraseEnd.isEnd("Открой", call: true, sinceChange: 1.3, quiet: 1.3), "phrase end: call, «открой…» — wait for the rest")
check(!AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: false, sinceChange: 0.8, quiet: 0.8), "phrase end: chat, 0.8 s is not the end")
check(AssistantPhraseEnd.isEnd("Сколько осталось заплатить", call: false, sinceChange: 2.0, quiet: 0.5), "phrase end: chat ends after 2 s")
check(!AssistantSpeech.capabilities.contains("brief"), "capabilities: answers keep their full length (no «brief»), as with the first Nika")
check(AssistantSpeech.capabilities.contains("places"), "capabilities: the app itself says where things are")

// На какой экран смотрит помощник: закрыли лист — снова экран под ним («Смотрю на: Профиль» после закрытия профиля).
var screensShown = AssistantScreenStack()
let homeScreen = AssistantScreenStack.Entry(id: UUID(), title: "Главная", details: "")
let profileScreen = AssistantScreenStack.Entry(id: UUID(), title: "Профиль", details: "")
screensShown.show(homeScreen)
screensShown.show(profileScreen)
check(screensShown.current?.title == "Профиль", "screen stack: the sheet on top is current")
check(screensShown.hide(profileScreen.id) && screensShown.current?.title == "Главная", "screen stack: sheet closed — back to the screen below")
screensShown.show(profileScreen)
check(!screensShown.hide(homeScreen.id) && screensShown.current?.title == "Профиль", "screen stack: the screen below goes — current stays")
check(screensShown.hide(profileScreen.id) && screensShown.current == nil, "screen stack: nothing left — no stale screen")
check(!screensShown.hide(UUID()), "screen stack: unknown screen — nothing changes")
screensShown.show(homeScreen)
screensShown.show(profileScreen)
screensShown.show(homeScreen)
check(screensShown.entries.count == 2 && screensShown.current?.title == "Главная", "screen stack: the same screen again — to the top, no repeat")
for _ in 0..<60 { screensShown.show(.init(id: UUID(), title: "Экран", details: "")) }
check(screensShown.entries.count == AssistantScreenStack.limit, "screen stack: bounded")

print("passed \(passed)")
if failed > 0 { print("failed \(failed)"); exit(1) }
