import Foundation

// Долгие рендеры ИИ: срок задачи считает только активное время, возврат из фона — сразу повтор, обрывы — повтор
// с паузой и не дольше срока, ошибки сервера и отмена не повторяются; ключ задачи связывает кадр с плашкой;
// ход задачи — готовые кадры + этапы рисующихся (не «63 %» часами). Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 1e-9) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b)") }

// 1. Срок — по активному времени: свёрнутое приложение не «съедает» 5 минут.
var clock = RenderClock(limit: 10)
for _ in 0..<5 { check(clock.tick(1, appActive: true) == .running, "идёт") }
near(clock.active, 5, "5 активных секунд")
for _ in 0..<100 { check(clock.tick(1, appActive: false) == .running, "в фоне срок стоит") }
near(clock.active, 5, "фон не в счёт")
check(clock.tick(1, appActive: true) == .resumed, "вернулись после долгого фона — повтор сразу")
near(clock.active, 6, "секунда после возврата — активная")
for _ in 0..<3 { _ = clock.tick(1, appActive: true) }
check(clock.tick(1, appActive: true) == .expired, "10 активных секунд — срок вышел")
near(clock.remaining, 0, "остатка нет")

// 2. iOS приостановила приложение (часы не тикали 10 минут) — это фон, а не работа.
var asleep = RenderClock(limit: 300)
_ = asleep.tick(1, appActive: true)
check(asleep.tick(600, appActive: true) == .resumed, "долгий «сон» — возврат из фона")
near(asleep.active, 2, "сон не съел срок")
// Короткая отлучка (5 с, пункт управления) — не повод повторять запрос.
var short = RenderClock(limit: 300)
for _ in 0..<5 { _ = short.tick(1, appActive: false) }
check(short.tick(1, appActive: true) == .running, "короткая пауза — запрос продолжается")
// Возврат из фона и срок сразу: срок важнее.
var both = RenderClock(limit: 3)
_ = both.tick(1, appActive: true); _ = both.tick(1, appActive: true)
for _ in 0..<30 { _ = both.tick(1, appActive: false) }
check(both.tick(1, appActive: true) == .expired, "срок важнее возврата")

// 3. Повторы: обрыв — пауза и повтор, не больше попыток и не дольше срока; сервер, отмена, срок — без повтора.
check(RenderPolicy.decide(.transport, attempt: 0, active: 10) == .retry(after: 1.5), "первый обрыв — 1,5 с")
check(RenderPolicy.decide(.transport, attempt: 1, active: 10) == .retry(after: 3.75), "второй — 3,75 с")
check(RenderPolicy.decide(.transport, attempt: 2, active: 10) == .giveUp, "третья попытка — последняя")
check(RenderPolicy.decide(.transport, attempt: 0, active: RenderPolicy.jobLimit - 0.5) == .giveUp, "пауза не помещается в срок")
check(RenderPolicy.decide(.lostInBackground, attempt: 7, active: 100) == .retry(after: 0), "возврат из фона — сразу, попыткой не считается")
check(RenderPolicy.decide(.lostInBackground, attempt: 0, active: RenderPolicy.jobLimit) == .giveUp, "но не после срока")
check(RenderPolicy.decide(.server, attempt: 0, active: 1) == .giveUp, "ошибка сервера — к человеку")
check(RenderPolicy.decide(.cancelled, attempt: 0, active: 1) == .giveUp, "отмена — сразу")
check(RenderPolicy.decide(.timedOut, attempt: 0, active: 1) == .giveUp, "срок — сразу")
check(RenderPolicy.backoff(10) == 8, "пауза не больше 8 с")
check(RenderPolicy.requestTimeout < RenderPolicy.jobLimit && RenderPolicy.requestTimeout > 240, "ожидание запроса — между сроком сервера и сроком задачи")
// Худший случай задачи ограничен: повторы не складывают по 5 минут.
var worst: TimeInterval = 0
var attempt = 0
while case .retry(let pause) = RenderPolicy.decide(.transport, attempt: attempt, active: worst) { worst += pause + 60; attempt += 1 }
check(attempt == 2 && worst < RenderPolicy.jobLimit, "обрывы: 3 попытки, укладываются в срок (\(worst) с)")

// 4. Ключ задачи: запрос кадра ↔ плашка задачи.
check(RenderJobKey.job(requestKey: "live360:rooms-abc:2:pano") == "rooms-abc", "ключ панорамы")
check(RenderJobKey.item(requestKey: "live360:rooms-abc:2:pano") == "2", "точка панорамы")
check(RenderJobKey.job(requestKey: "walk:k9x:3") == "k9x", "ключ кадра прогулки")
check(RenderJobKey.job(requestKey: "house:house-1200-300-wood-#fff-tile-#333-#000:1") == "house-1200-300-wood-#fff-tile-#333-#000", "ключ дома")
check(RenderJobKey.job(requestKey: "plain") == nil && RenderJobKey.job(requestKey: "a::1") == nil, "без ключа — нет задачи")
check(RenderJobKey.job(taskID: "live360-rooms-abc") == "rooms-abc", "плашка комнат")
check(RenderJobKey.job(taskID: "street360-rooms-abc-street") == "rooms-abc-street", "плашка улицы")
check(RenderJobKey.matches(taskID: "live360-rooms-abc", job: "rooms-abc"), "кадр комнат — на свою плашку")
check(!RenderJobKey.matches(taskID: "street360-rooms-abc-street", job: "rooms-abc"), "кадр комнат — не на плашку улицы")
check(!RenderJobKey.matches(taskID: "live360-rooms-abc", job: "rooms-abc-street"), "кадр улицы — не на плашку комнат")
check(RenderJobKey.matches(taskID: "housephotos-house-1-2", job: "house-1-2"), "кадры дома")
check(RenderJobKey.stoppable(taskID: "walk-k9x") && RenderJobKey.stoppable(taskID: "house360-x"), "кадры с ключом можно остановить")
check(RenderJobKey.stoppable(taskID: "render-1F2E") && RenderJobKey.matches(taskID: "render-1F2E", job: RenderJobKey.job(requestKey: "render:1F2E:ab12cd34") ?? ""), "рендер комнаты")
check(!RenderJobKey.stoppable(taskID: "design-UUID") && !RenderJobKey.stoppable(taskID: "smeta"), "задачи без ключа — нет")

// 5. Ход задачи: готовые + этапы рисующихся; не стоит на месте, пока кадры рисуются, и не уходит назад при повторе.
var batch = RenderBatch(total: 8)
batch.caller(progress: 5.0 / 8)
near(batch.fraction, 0.625, "5 из 8 — 62,5 %")
batch.set("5", title: "Кухня", step: .snapshot)
batch.set("6", title: "Спальня", step: .drawing)
near(batch.fraction, 0.625 + (0.05 + 0.15) / 8, "этапы рисующихся — в ходе")
check(batch.latest?.title == "Спальня" && batch.active.count == 2, "показываем самый свежий этап")
batch.set("6", title: "Спальня", step: .floor)
batch.set("6", title: "Спальня", step: .retrying)
near(batch.items["6"]?.fraction ?? 0, 0.8, "повтор не отнимает сделанное")
batch.set("6", title: "Спальня", step: .done)
let before = batch.fraction
batch.caller(progress: 6.0 / 8)
near(batch.fraction, 0.75 + 0.05 / 8, "готовая комната — у экрана задачи, без двойного счёта")
check(batch.fraction >= before - 1e-9, "ход не уходит назад, когда комната готова")
check(batch.items["6"] == nil, "готовая убрана из этапов")
batch.set("5", title: "Кухня", step: nil)
near(batch.fraction, 0.75, "ошибка кадра — его этап убран")
batch.caller(progress: 1)
batch.set("7", title: "Холл", step: .drawing)
near(batch.fraction, 1, "всё готово — 100 %")
var crowded = RenderBatch(total: 2)
for i in 0..<5 { crowded.set("\(i)", title: "", step: .saving) }
check(crowded.fraction <= 0.99, "пока не готово — не больше 99 %")
var unknown = RenderBatch(total: nil)
unknown.caller(progress: 0.4)
unknown.set("1", title: "Фасад", step: .drawing)
near(unknown.fraction, 0.4, "без числа кадров ход — у экрана задачи, этап — только текстом")
check(unknown.latest?.step == .drawing, "этап виден")
check(RenderBatch(total: 0).total == nil, "ноль кадров — неизвестно")

print("Render tests passed: \(passed)")
