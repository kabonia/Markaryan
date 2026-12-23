import Foundation

// «3D‑модель ссылкой»: порядок отправки, повтор после обрыва без второй ссылки, прежний сервер, отмена, честные слова.
// Запуск: sh Tests/run.sh.
extension String { var tr: String { self } }
var passed = 0
func check(_ condition: Bool, _ name: String) { if !condition { fatalError("FAIL: \(name)") }; passed += 1 }

let host = URL(string: "https://plan.test/")!
let now = Date(timeIntervalSince1970: 1_780_000_000)
func answer(_ text: String) -> Data { Data(text.utf8) }
let fresh = answer(#"{"id":"AbCd_fGh-234","url":"https://plan.test/m/AbCd_fGh-234","days":30,"until":"2027-01-22T10:00:00.000Z","accepts":["glb","poster"],"key":"k1"}"#)
let old = answer(#"{"id":"AbCdEfGh1234","url":"/m/AbCdEfGh1234","days":30}"#)

// MARK: Ответ сервера и запрос

let made = ModelLinkMade(fresh, host: host, now: now)!
check(made.takesGLB && made.key == "k1" && made.until == ModelLink.date("2027-01-22T10:00:00Z"), "новый сервер: берёт GLB, метка и срок")
let before = ModelLinkMade(old, host: host, now: now)!
check(before.url.absoluteString == "https://plan.test/m/AbCdEfGh1234" && !before.takesGLB && before.key == nil, "прежний сервер: адрес без хоста, GLB не берёт")
check(before.until == now.addingTimeInterval(30 * 86_400), "срок по числу дней")
check(ModelLinkMade(answer(#"{"id":"../x","url":"/m/x"}"#), host: host) == nil, "чужой знак в номере — не ссылка")
check(ModelLinkMade(answer("<html>"), host: host) == nil, "страница вместо ответа")

func value(_ items: [URLQueryItem], _ name: String) -> String? { items.first { $0.name == name }?.value }
let query = ModelLink.query(title: String(repeating: "я", count: 200), kind: .room, metres: [4.2, 3.4, 0], draft: "d1")
check(value(query, "size") == "4.200x3.400x0.000" && value(query, "kind") == "room" && value(query, "draft") == "d1", "размеры с точкой в любом языке")
check(value(query, "title")?.count == 120, "имя не длиннее, чем берёт сервер")
check(value(ModelLink.query(title: "x", kind: nil, metres: [4.2, .nan, 2], draft: "d"), "size") == nil, "негодные размеры не отправляем")

// MARK: Отправка

let usdz = ModelLinkFiles.File(url: URL(fileURLWithPath: "/tmp/m.usdz"), bytes: 100)
let glb = ModelLinkFiles.File(url: URL(fileURLWithPath: "/tmp/m.glb"), bytes: 300)
let all = ModelLinkFiles(usdz: usdz, glb: glb, poster: Data([0xff, 0xd8]))

/// Сервер из списка: на каждый запрос — следующий ответ.
@MainActor final class Server {
    enum Reply { case ok(Data, Int), lost, wait }
    var replies: [Reply]
    var calls: [ModelLinkCall] = []
    var pauses: [Int] = []
    init(_ replies: [Reply]) { self.replies = replies }

    func flow() -> ModelLinkFlow {
        ModelLinkFlow(host: host, send: { call, sent in
            self.calls.append(call)
            sent(0.5)
            guard !self.replies.isEmpty else { fatalError("лишний запрос: \(call.path)") }
            switch self.replies.removeFirst() {
            case .ok(let data, let status): sent(1); return (data, status)
            case .lost: throw ModelLinkFailure.offline(made: false)
            case .wait: try await Task.sleep(for: .seconds(60)); throw ModelLinkFailure.offline(made: false)
            }
        }, words: { _, status in "ошибка \(status)" }, pause: { self.pauses.append($0) })
    }
    var parts: [String] { calls.map { $0.path.split(separator: "/").last.map(String.init) ?? "" } }
}
let ok = Server.Reply.ok(answer("{}"), 200)

@MainActor func run(_ flow: ModelLinkFlow, _ files: ModelLinkFiles = all, progress: @escaping @MainActor (Double) -> Void = { _ in }) async -> Result<ModelLinkReach, Error> {
    do { return .success(try await flow.run(files, title: "Гостиная", kind: .room, metres: nil, progress: progress)) } catch { return .failure(error) }
}
func reach(_ result: Result<ModelLinkReach, Error>) -> ModelLinkReach? { try? result.get() }
func trouble(_ result: Result<ModelLinkReach, Error>) -> ModelLinkFailure? { if case .failure(let error) = result { return error as? ModelLinkFailure } else { return nil } }

do {
    let server = Server([.ok(fresh, 200), ok, ok]), flow = server.flow()
    var seen: [Double] = []
    let result = await run(flow) { seen.append($0) }
    check(reach(result) == .everyone && server.parts == ["model", "poster", "glb"], "USDZ, снимок, GLB — по порядку")
    check(seen.last == 1 && zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 }, "полоска доходит до конца и назад не идёт")
    check(seen.first == 0.125, "доля — по байтам обоих файлов")
}
do {
    // USDZ не дошёл дважды: повтор с тем же номером отправки — сервер не заведёт вторую ссылку.
    let server = Server([.lost, .ok(Data(), 503), .ok(fresh, 200), ok, ok]), flow = server.flow()
    check(reach(await run(flow)) == .everyone, "связь мигнула — дошло само")
    let drafts = Set(server.calls.prefix(3).map { value($0.query, "draft") })
    check(drafts.count == 1 && server.pauses == [2, 4], "номер отправки один, между попытками пауза")
}
do {
    let server = Server([.lost, .lost, .lost, .ok(fresh, 200), ok, .lost, .lost, .lost, ok]), flow = server.flow()
    check(trouble(await run(flow)) == .offline(made: false) && flow.made == nil, "связи нет — ссылки нет")
    check(trouble(await run(flow)) == .offline(made: true) && flow.made?.id == "AbCd_fGh-234", "оборвалось на GLB — ссылка уже есть")
    check(reach(await run(flow)) == .everyone, "«Повторить» дослал")
    check(server.parts == ["model", "model", "model", "model", "poster", "glb", "glb", "glb", "glb"], "повтор отправляет только недостающее")
}
do {
    let server = Server([.ok(old, 200), ok])
    check(reach(await run(server.flow())) == .apple(.server) && server.parts == ["model", "poster"], "прежний сервер: GLB не шлём, снимок шлём")
    let refused = Server([.ok(fresh, 200), .lost, .ok(Data(), 400)])
    check(reach(await run(refused.flow())) == .apple(.server), "GLB не приняли, снимок потерялся — ссылка остаётся")
    check(reach(await run(Server([.ok(fresh, 200), ok, .ok(Data(), 413)]).flow())) == .apple(.heavy), "сервер не взял GLB из‑за размера")
    var light = all; light.glb = nil
    check(reach(await run(Server([.ok(fresh, 200), ok]).flow(), light)) == .apple(.missing), "GLB не собрался")
    var big = all; big.glb = .init(url: glb.url, bytes: ModelLink.limit + 1)
    check(reach(await run(Server([.ok(fresh, 200), ok]).flow(), big)) == .apple(.heavy), "GLB тяжелее предела")
    big.usdz = .init(url: usdz.url, bytes: ModelLink.limit + 1)
    check(trouble(await run(Server([]).flow(), big)) == .heavy, "USDZ тяжелее предела — сервер не тревожим")
}
do {
    let server = Server([.ok(Data(), 429)])
    check(trouble(await run(server.flow())) == .refused("ошибка 429"), "лимит — словами сервера, без повторов")
    check(trouble(await run(Server([.ok(answer("<html>"), 200)]).flow())) == .refused("ошибка 500"), "непонятный ответ — не «готово»")
}
do {
    let server = Server([.ok(fresh, 200), ok, .ok(Data(), 404), .ok(fresh, 200), ok, ok]), flow = server.flow()
    check(trouble(await run(flow)) == .closed && flow.made == nil, "ссылку закрыли, пока досылали")
    check(reach(await run(flow)) == .everyone, "повтор делает новую")
    check(value(server.calls[0].query, "draft") != value(server.calls[3].query, "draft"), "новая ссылка — новый номер отправки")
}
do {
    let server = Server([.ok(fresh, 200), ok, .wait]), flow = server.flow()
    let task = Task { await run(flow) }
    while server.calls.count < 3 { await Task.yield() }
    task.cancel()
    let result = await task.value
    if case .failure(let error) = result { check(error is CancellationError, "«Остановить» — отмена, а не ошибка связи") } else { fatalError("FAIL: отмена") }
    check(flow.made?.key == "k1", "недосланную ссылку есть чем закрыть")
}
check(ModelLinkReach.everyone.text.contains("любом") && ModelLinkReach.apple(.server).text.contains("iPhone"), "слова честные")
print("ModelLink: OK (\(passed))")
