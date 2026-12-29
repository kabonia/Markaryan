import Foundation

// Слова ожидания ИИ: у каждой работы сказано, сколько ждать, можно ли уйти и что с приложением; строки короткие.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

for work in AIWait.allCases {
    let text = work.text()
    check(text.lines.count == 3 && text.lines.allSatisfy { !$0.isEmpty && $0.count <= 120 && $0.hasSuffix(".") }, "\(work): three short sentences")
    check(!work.title.isEmpty && !work.title.hasSuffix("."), "\(work): a name for the notification")
    check(text.app.contains("пришлём уведомление") == work.worksInBackground, "\(work): the notification is promised only when it comes")
    check(text.lines.allSatisfy { !$0.contains("%") }, "\(work): nothing left to fill in")
}
// Что доделает сервер без приложения, а чему приложение нужно.
check(AIWait.smeta.worksInBackground && AIWait.roomDesign.worksInBackground && AIWait.materialPrices.worksInBackground, "answers come by themselves")
check(!AIWait.render.worksInBackground && !AIWait.walkVideo.worksInBackground && !AIWait.photo360.worksInBackground, "frames need the app")
check(AIWait.receipt.text().leave.contains("Побудьте"), "nothing is kept — stay")
check(AIWait.facade.text().leave.contains("«Моих рендерах»") && AIWait.photoDesign.text().leave == AIWait.facade.text().leave, "designs by photo and facades are kept in one list")
check(AIWait.walkVideo.text().app.contains("Дальше кадры рисуются и без него") && AIWait.photo360.text().app == AIWait.walkVideo.text().app, "a walk needs the app only at first")
check(AIWait.render.text().app.contains("Не сворачивайте") && AIWait.housePhotos.text().app.contains("Не сворачивайте"), "other frames need the app to the end")
check(AIWait.materialPrices.text(place: .room).leave.contains("в комнате") && AIWait.materialPrices.text().leave.contains("«Моих файлах»"), "a screen may keep the result elsewhere")
check(AIWait.clock(24.9) == "0:24" && AIWait.clock(725) == "12:05" && AIWait.clock(-3) == "0:00" && AIWait.clock(.nan) == "0:00", "the clock")
check(AIWait.roomDesign.text().leave.contains("в комнате") && AIWait.quoteCheck.text().leave.contains("«Моих файлах»"), "where the result is")

// Время: сколько считает экран, важнее общего.
check(AIWait.walkVideo.text(expected: 720).time == "Около 12 мин.", "walk by its length: \(AIWait.walkVideo.text(expected: 720).time)")
check(AIWait.render.text(expected: 45).time == "Около минуты.", "about a minute")
check(AIWait.render.text(expected: 20).time == "Обычно до минуты.", "under a minute")
check(AIWait.time(89) == "Около минуты." && AIWait.time(90) == "Около 2 мин." && AIWait.time(150) == "Около 3 мин.", "rounding")
check(AIWait.time(0) == nil && AIWait.time(-5) == nil && AIWait.time(.nan) == nil && AIWait.time(.infinity) == nil, "no nonsense")
check(AIWait.render.text(expected: 0).time == AIWait.render.text().time, "unknown → usual")
check(AIWait.smeta.text { "[" + $0 + "]" }.lines.allSatisfy { $0.hasPrefix("[") }, "every line is translated")

// Линейка по времени: растёт, к сроку почти полная, сама до конца не доходит.
check(AIWait.progress(elapsed: 0, expected: 100) == 0 && AIWait.progress(elapsed: 50, expected: 100) > 0.4, "the ruler moves")
var before = 0.0
for second in stride(from: 1.0, to: 2000.0, by: 7) {
    let now = AIWait.progress(elapsed: second, expected: 100)
    check(now > before && now < 0.98, "never back, never done by itself: \(second)")
    before = now
}
check(AIWait.progress(elapsed: .nan, expected: 100) == 0 && AIWait.progress(elapsed: 5, expected: 0) == 0 && AIWait.progress(elapsed: -3, expected: 10) == 0, "no nonsense in the ruler")
check(!AIWait.isLate(elapsed: 199, expected: 100) && AIWait.isLate(elapsed: 201, expected: 100) && !AIWait.isLate(elapsed: 9, expected: 0), "late only after twice the usual time")
for work in AIWait.allCases {
    check(work.typical > 0, "\(work): the usual time")
    check(FileManager.default.fileExists(atPath: "Markaryan/DemoRenders/shelf-\(work.clip).mp4"), "\(work): the clip \(work.clip) exists")
}

// Узнаём работу.
check(AIWait(path: "v1/ai/json", tool: "design_proposal") == .roomDesign && AIWait(path: "v1/ai/json", tool: "quote") == .quoteCheck && AIWait(path: "v1/ai/json", tool: "trouble") == .photoQuestion, "by tool")
check(AIWait(path: "v1/ai/price-estimate", tool: nil) == .materialPrices && AIWait(path: "v1/ai/price-estimate", tool: "shop_prices") == .shopPrices && AIWait(path: "v1/ai/price-estimate", tool: "similar_goods") == .similar, "by path")
check(AIWait(task: "shops-1") == .shopPrices && AIWait.shopPrices.text().leave.contains("закупку"), "shop prices land in the shopping list")
check(AIWait(path: "v1/ai/json", tool: "yard_model") == .yardBuild && AIWait.yardBuild.text().leave.contains("у этого дома"), "a build by words waits at its house")
check(AIWait(path: "v1/ai/json", tool: "новое") == nil && AIWait(path: "v1/ai/json", tool: nil) == nil, "unknown tool")
check(AIWait(task: "render-materials-1") == .roomLook && AIWait(task: "render-1") == .render && AIWait(task: "render-studio-1") == .render, "render tasks")
check(AIWait(task: "roomdesign-1") == .roomDesign && AIWait(task: "smeta-1") == .smeta && AIWait(task: "street360-x") == .photo360 && AIWait(task: "housephotos-x") == .housePhotos && AIWait(task: "housepicture-x") == .housePhotos && AIWait(task: "housescan-x") == .houseOutside, "other tasks")
check(AIWait(task: "demo") == nil, "unknown task")

print("AIWait: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)
