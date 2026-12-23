import Foundation

// Запуск и проверка на снимках: итог самопроверки доходит до файла при любом исходе, маршруты снимков начинаются с чистого
// листа, лист закрывается со второй просьбы, макет помещается в маленькую плитку.

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("✗ \(what)") }
}
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("launch-tests-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func text(_ url: URL) -> [String] { ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

// MARK: Итог самопроверки

final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 0) }
let clock = Clock()
let file = folder.appendingPathComponent("nav-selftest.txt")
try! Data("ГОТОВО · не прошло 0\n".utf8).write(to: file)
let log = SelfTestLog(file: file, limit: 90, clock: { clock.now })
check(text(file).isEmpty, "итог прошлого запуска стёрт сразу")
log.begin("Дом на экране")
clock.now += 1.25
log.end(true, note: "вкладка 0")
check(text(file) == ["+ 01 · 1.2 с · Дом на экране"], "шаг сразу в файле, без подробностей: \(text(file))")
log.begin("страница легла сверху")
check(log.state.title == "ИДЁТ · шаг 2 · не прошло 0", "видно, какой шаг идёт: \(log.state.title)")
clock.now += 3
log.end(false, note: "вкладка 0, в стеке 1")
check(text(file).last == "НЕТ 02 · 4.2 с · страница легла сверху · вкладка 0, в стеке 1", "непрошедший — с подробностью: \(text(file))")
log.end(true)
check(log.state.done == 2, "конец без начала — не шаг")
log.finish()
check(text(file).last == "ГОТОВО · не прошло 1" && text(file).count == 3, "последняя строка — итог")
log.finish(); log.begin("поздний"); log.end(false)
check(!log.expire() && text(file).count == 3, "после итога ничего не дописывается")

// Зависли на шаге: итог всё равно есть, и шаг назван.
let stuckFile = folder.appendingPathComponent("stuck.txt")
let stuck = SelfTestLog(file: stuckFile, limit: 90, clock: { clock.now })
stuck.begin("первый"); stuck.end(true)
stuck.begin("лист экрана закрыт")
clock.now += 90
check(stuck.expire(), "предел вышел")
check(text(stuckFile).suffix(2) == ["НЕТ 02 · 90.0 с · лист экрана закрыт · не уложились в 90 с", "ГОТОВО · не прошло 1"], "зависший шаг и итог: \(text(stuckFile))")
let idle = SelfTestLog(file: nil, limit: 5, clock: { clock.now })
idle.expire()
check(idle.state.failed == 1 && idle.state.finished, "не начали — тоже не прошло")

// Предел считает своя очередь: главный поток в это время занят.
let quick = SelfTestLog(file: folder.appendingPathComponent("quick.txt"), limit: 0.2)
quick.begin("зависший главный поток")
quick.watch()
Thread.sleep(forTimeInterval: 0.8)
check(quick.state.finished && text(folder.appendingPathComponent("quick.txt")).last == "ГОТОВО · не прошло 1", "предел работает при занятом главном потоке")

// На экране — всё, что не прошло, и последние строки, без повторов.
var state = SelfTestLog.State()
state.lines = ["НЕТ 01 · а", "+ 02 · б", "+ 03 · в", "НЕТ 04 · г"]
check(state.shown(last: 2) == ["НЕТ 01 · а", "+ 03 · в", "НЕТ 04 · г"], "на экране: \(state.shown(last: 2))")

// MARK: Чистый лист

let data = folder.appendingPathComponent("Documents")
try! FileManager.default.createDirectory(at: data.appendingPathComponent("Store"), withIntermediateDirectories: true)
for name in ["Store/projectWorkspaces.json", "nav-selftest.txt", "launch-times.txt", "a.json"] {
    try! Data("x".utf8).write(to: data.appendingPathComponent(name))
}
RouteSandbox.clean([data, folder.appendingPathComponent("нет такой")])
let left = Set(try! FileManager.default.contentsOfDirectory(atPath: data.path))
check(left == RouteSandbox.kept, "данные стёрты, итоги остались: \(left)")

// MARK: Закрыть чужой лист

var closer = SheetCloser()
var asked: [Int] = []
for step in 0..<SheetCloser.steps where closer.asks(step: step, arriving: step < 20, leaving: (20..<25).contains(step)) { asked.append(step) }
check(asked.first == 25, "пока лист едет, не просим: \(asked)")
check(asked == [25, 35, 45, 55, 65], "остался — просим ещё раз, но не каждый миг: \(asked)")
var calm = SheetCloser()
check((0..<8).filter { calm.asks(step: $0, arriving: false, leaving: false) } == [6], "сначала лист уходит сам")

// MARK: Макет в маленькой рамке

for side in stride(from: 40.0, through: 400, by: 10) {
    let m = MaketFit.margins(width: side, height: side)
    check(side - m.top - m.bottom > side * 0.5 && side - m.side * 2 > side * 0.8, "макету остаётся место: рамка \(side)")
}
let tile = MaketFit.margins(width: 50, height: 50)
check(50 - tile.top - tile.bottom >= 44 && tile.line < 0.5, "в плитке списка макет почти во всю плитку: \(tile)")
check(MaketFit.margins(width: 330, height: 162) == .init(top: 44, side: 8, bottom: 8, line: 1), "большой макет — как прежде")

try? FileManager.default.removeItem(at: folder)
print(failures == 0 ? "Launch: всё верно" : "Launch: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
