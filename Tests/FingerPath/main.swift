import Foundation

var failed = 0, passed = 0
func check(_ ok: Bool, _ name: String) {
    if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО: \(name)") }
}
func source(_ file: String) -> String { (try? String(contentsOfFile: "Markaryan/Views/" + file, encoding: .utf8)) ?? "" }

// MARK: Дороги — те же, что на экранах

/// Места всех `MoreItem.list([…])` файла.
func listed(_ file: String) -> Set<String> {
    var out = Set<String>(), text = source(file)[...]
    while let start = text.range(of: "MoreItem.list([") {
        let tail = text[start.upperBound...]
        guard let end = tail.firstIndex(of: "]") else { break }
        out.formUnion(tail[..<end].split { ",. \n".contains($0) }.map(String.init))
        text = tail[end...]
    }
    if text.contains("open(.repairPath)") || source(file).contains("id: \"path\"") { out.insert("repairPath") }
    return out
}
for (tab, places) in FingerPath.menus {
    let file = tab == .money ? "MoneyHubView.swift" : tab == .works ? "WorksTab.swift" : "ObjectsTab.swift"
    let here = listed(file)
    check(!here.isEmpty, "\(file): список «Ещё» найден")
    for place in places { check(here.contains(place.key), "«Ещё» вкладки \(tab): там нет \(place.key)") }
    let shown = Set(FingerPath.menus.flatMap(\.places).map(\.key))
    let unknown = here.filter { !shown.contains($0) }
    check(unknown.isSubset(of: ["warranties", "contributions", "objects"]), "\(file): дорога не описана: \(unknown.sorted())")
}
let ways = source("AddRoomSheet.swift")
for way in FingerPath.ways { check(ways.contains("\"\(way.title)\""), "«Добавить комнату»: нет кнопки «\(way.title)»") }
let screens = ["ReceiptsView.swift", "RemarkScreens.swift", "TeamScreens.swift", "WhoSeesView.swift", "ReportScreens.swift", "ShoppingListView.swift", "PassportScreens.swift"].map(source).joined()
for (place, title) in FingerPath.deals { check(screens.contains("title: \"\(title)\""), "\(place.key): нет кнопки «\(title)»") }
for (place, _, title) in FingerPath.inner { check(screens.contains("\"\(title)\""), "\(place.key): нет строки «\(title)»") }
check(source("ObjectsTab.swift").contains("\"Добавить комнату\"") && source("ObjectsTab.swift").contains("\"Снять первую комнату\"") && source("MoreSheet.swift").contains("\"Ещё\""), "кнопки вкладок на месте")

check(FingerPath.all.count > 60, "дорог: \(FingerPath.all.count)")
for route in FingerPath.all {
    check(route.steps.count >= 3 && route.steps.count <= 5 || route.place == .addRoom, "\(route.place.key): шагов \(route.steps.count)")
    check(route.steps.dropFirst().allSatisfy { if case .button(let names) = $0 { return !names.isEmpty && names.allSatisfy { !$0.isEmpty } } else { return false } }, "\(route.place.key): у шага есть имя")
}
let receipt = FingerPath.route(to: .scanReceipt)!
check(receipt.steps == [.tab(.money), .button(["Ещё"]), .button(["Чеки"]), .button(["Снять чек"])] && !receipt.deeper, "чек: \(receipt.steps)")
check(FingerPath.route(to: .settings) == nil && FingerPath.route(to: .tab(.money)) == nil, "профиль и вкладку пальцем не показываем")

// MARK: Вопросы

func asks(_ id: String?, _ phrases: [String]) {
    for phrase in phrases { check(FingerPath.asked(phrase) == id, "«\(phrase)» → \(FingerPath.asked(phrase) ?? "nil"), ждали \(id ?? "nil")") }
}
asks("scan", ["Как снять комнату?", "как отсканировать комнату", "как сделать обмер комнаты", "how to scan a room"])
asks("scanReceipt", ["Как добавить чек?", "как мне снять чек", "how do I add a receipt"])
asks("newRemark", ["как записать замечание", "как добавить новое замечание"])
asks("invite", ["Как пригласить мастера?", "как дать доступ жене", "как поделиться объектом"])
asks("whoSees", ["как закрыть доступ"])
asks("team", ["как добавить мастера"])
asks("estimate", ["как посчитать смету"])
asks("quoteCheck", ["как проверить смету мастера"])
asks("send", ["как отправить чертежи мастеру"])
asks("contracts", ["как составить договор"])
asks("wallSticker", ["как сделать наклейку на щиток"])
asks("schedule", ["покажи пальцем, где график"].filter { _ in FingerPath.route(to: .schedule) != nil })
asks("files", ["покажи пальцем, где фото и файлы", "как найти фото и файлы"])
asks("drawings", ["как открыть чертежи"])
// Не о кнопках: совет, цена, расчёт, разговор.
asks(nil, ["как лучше класть плитку", "как выбрать ламинат", "как дела", "как положить плитку в ванной", "сколько стоит ремонт", "добавь чек", "как там плиточник", "как тебя зовут",
           "какой сегодня день", "how much paint for 40 square meters", "как утеплить балкон", "как"])
for (id, _) in [("scan", 0), ("invite", 0), ("purchase", 0), ("acceptance", 0), ("reports", 0), ("planPhoto", 0), ("roomBySize", 0), ("drawRoom", 0)] {
    check(AppGuide.destination(id).flatMap { FingerPath.route(to: $0) } != nil, "у вопроса «\(id)» есть дорога")
}

// Ничего ещё не начато: на «Объектах» комната и «Другие способы», «Ещё» нет.
check(FingerPath.route(to: .scanRoom, fresh: true)?.steps == [.tab(.objects), .button(["Снять свою комнату"])], "первая комната")
check(FingerPath.route(to: .planPhoto, fresh: true)?.steps == [.tab(.objects), .button(["Добавить комнату", "Другие способы"]), .button(["План по фото"])], "другие способы у новичка")
check(FingerPath.route(to: .documents, fresh: true) == nil && FingerPath.route(to: .receipts, fresh: true) != nil, "«Ещё» на «Объектах» пока нет")
check(FingerPath.route(to: .objectMap)?.steps.last == .button(["Вся квартира", "Весь дом", "Всё помещение"]), "у дома строка зовётся иначе")

// MARK: Что показать сейчас

func hint(_ seen: [Int: FingerPath.Seen], _ here: AppPlace?, tabs: Bool = true, reached: Int = 0) -> FingerPath.Hint {
    FingerPath.hint(receipt, seen: seen, here: here?.key, tabsShown: tabs, reached: reached)
}
check(hint([:], .tab(.home)) == .press(0), "с «Главной» — вкладка")
check(hint([1: .inside], .tab(.money)) == .press(1), "на вкладке — «Ещё»")
check(hint([1: .below], .tab(.money)) == .scroll(1, up: false), "«Ещё» ниже края")
check(hint([:], .tab(.money)) == .scroll(1, up: false), "строки ещё нет — листать")
check(hint([1: .inside, 2: .inside], nil) == .press(2), "окно «Ещё» открыто — строка в нём, а не под ним")
check(hint([2: .below], nil) == .scroll(2, up: false), "строка в окне ниже")
check(hint([3: .inside], .receipts, tabs: false) == .press(3), "на экране — его кнопка")
check(hint([:], .scanReceipt, tabs: false) == .done, "пришли")
check(hint([:], .passport, tabs: false) == .lost, "ушли не туда")
check(hint([:], .tab(.works)) == .press(0), "не та вкладка")
check(hint([1: .inside], .tab(.works)) == .press(0), "«Ещё» чужой вкладки не подсвечиваем")

// Кнопка на самом экране: ждём, пока её нажмут.
let remark = FingerPath.route(to: .remarks)!
check(remark.deeper && remark.steps.count == 4, "замечания: \(remark.steps)")
func remarks(_ seen: [Int: FingerPath.Seen], _ here: AppPlace?, reached: Int) -> FingerPath.Hint { FingerPath.hint(remark, seen: seen, here: here?.key, tabsShown: false, reached: reached) }
check(remarks([3: .inside], .remarks, reached: 2) == .press(3), "пришли на экран — ещё не всё")
check(remarks([:], .remarks, reached: 2) == .done, "кнопки на экране нет — дошли")
check(remarks([:], .newRemark(), reached: 3) == .done, "нажали главную кнопку — готово")
check(remarks([:], nil, reached: 3) == .done, "открылось её окно — готово")

print("FingerPath: \(passed) прошло, \(failed) нет")
if failed > 0 { exit(1) }
