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
    }
}

let allStudio: Set<String> = ["mode", "add", "deleteSelected", "duplicateSelected", "rotateSelected", "finish", "daylight", "camera", "level", "undo",
                              "redo", "measure", "render", "walk", "cineTour", "removeItem", "selectItem", "moveItem", "rotateItem", "resizeItem",
                              "recolorItem", "replaceItem", "addWall", "removeWall", "setWallLength", "setCeilingHeight", "addOpening", "removeOpening",
                              "listItems", "listDetails", "open", "viewPref", "units", "mirrorItem", "elevateItem", "renameRoom", "addRoom",
                              "deleteRoom", "searchCatalog", "aspect"]
let allGlobal: Set<String> = ["openTab", "openFeature", "openStudio", "scan", "calculator", "openDemo", "budget", "spend", "task", "note", "objectKind",
                              "contact", "stores", "support", "tour", "cancel"]

// MARK: Каталог: формат и полнота

let globalTools = AssistantToolCatalog.global(context: context)
let studioTools = AssistantToolCatalog.studio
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
                                     "item": "плитка", "id": "scan", "role": "foreman", "trade": "electrician", "near": "window", "toward": "окно",
                                     "direction": "left", "mode": "plan", "view": "top", "surface": "floor", "axis": "x"]
    let numbers: [String: Double] = ["at": 0.5, "hour": 18.5, "degrees": 45, "amount": 20000, "width": 0.9, "depth": 0.6, "height": 0.8,
                                     "meters": 2.7, "area": 20, "length": 4, "thickness": 50, "diameter": 12, "angle": 30, "volume": 2]
    let ints: [String: Double] = ["number": 2, "floor": 3, "wall": 2, "count": 4, "layers": 2]
    if text.hasPrefix("bool") { return .bool(true) }
    if text.hasPrefix("int") { return .number(ints[arg] ?? 2) }
    if text.hasPrefix("number") { return .number(numbers[arg] ?? 1) }
    if tool.name == "studio.replaceItem", arg == "kind" { return .string("кресло") }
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
        check("global." + name == tool.name, "\(tool.name) → \(name)")
    }
}
check(coveredStudio == allStudio, "every studio command has a tool: missing \(allStudio.subtracting(coveredStudio))")
check(coveredGlobal == allGlobal, "every global command has a tool: missing \(allGlobal.subtracting(coveredGlobal))")
check(globalTools.first { $0.name == "global.openFeature" }?.args["id"]?.contains("scan — Скан комнаты") == true, "feature ids are listed with names")
let customFeatures = AssistantToolCatalog.global(context: AssistantContext(features: ["walk": "Прогулка"]))
check(customFeatures.first { $0.name == "global.openFeature" }?.args["id"] == "string — id функции: walk — Прогулка", "features from the context")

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
check(mapped("global.openTab", ["tab": .string("смета")]) == .openTab(.estimate), "tab in Russian")
check(mapped("global.openFeature", ["id": .string("Скан комнаты")]) == .openFeature("scan"), "feature by name")
check(mapped("global.openFeature", ["id": .string("SCAN")]) == .openFeature("scan"), "feature id, any case")
check(mapped("global.openFeature", ["id": .string("телепорт")]) == nil, "unknown feature")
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
check(SpeechChunker.sentences("Привет! Это первый ответ. Второе предложение здесь.") == ["Привет!", "Это первый ответ. Второе предложение здесь."], "short first chunk, then sentences together")
check(SpeechChunker.sentences("Площадь 20 кв. м. Цена 5 тыс. руб. за метр.") == ["Площадь 20 кв. м.", "Цена 5 тыс. руб. за метр."], "abbreviations do not end sentences")
check(SpeechChunker.sentences("Длина 2.5 метра. Ширина 3.") == ["Длина 2.5 метра.", "Ширина 3."], "decimal point is not a sentence end")
check(SpeechChunker.sentences("😊 **").isEmpty && SpeechChunker.sentences("").isEmpty, "nothing to say")
let words = Array(repeating: "слово", count: 120)
let chunks = SpeechChunker.sentences(words.joined(separator: " "))
check(chunks.first.map { $0.count <= SpeechChunker.firstLimit } == true && chunks.allSatisfy { $0.count <= SpeechChunker.limit }, "long text: chunk sizes \(chunks.map(\.count))")
check(chunks.joined(separator: " ").split(separator: " ").map(String.init) == words, "long text: nothing lost")
let commas = SpeechChunker.sentences("Сначала выровняйте стены штукатуркой по маякам, потом загрунтуйте их дважды, затем положите плитку на клей и дайте ей высохнуть сутки.")
check(commas.count >= 2 && commas[0].count <= SpeechChunker.firstLimit && commas[0].hasSuffix(","), "a long first sentence is cut at a comma: \(commas)")

// MARK: Словари для разбора

check(AssistantVocabulary.furnitureKind("диваны") == "sofa" && AssistantVocabulary.furnitureKind("sofa") == "sofa" && AssistantVocabulary.furnitureKind("ковёр") == "decor", "furniture kinds")
check(AssistantVocabulary.furnitureKind("кухня") == "kitchen" && AssistantVocabulary.furnitureKind("облако") == nil, "kitchen; unknown")
check(AssistantVocabulary.calculatorKind("плитка") == "tiles" && AssistantVocabulary.calculatorKind("screed") == "screed", "calculator kinds")
check(AssistantVocabulary.contactTrade("электрик") == "electrician" && AssistantVocabulary.contactRole("прораб") == "foreman" && AssistantVocabulary.contactRole("УК") == "management", "contacts")
check(AssistantVocabulary.spendItem("плитка") == "Отделка" && AssistantVocabulary.spendItem("Кровля") == "Кровля" && AssistantVocabulary.spendItem("подарок") == "подарок", "spend items")

print("passed \(passed)")
if failed > 0 { print("failed \(failed)"); exit(1) }
