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

// Скорость рендеров (`RenderSpeed`): быстрый движок по умолчанию, медленный — по «Максимуму качества».
let fastNB3 = "openrouter:google/gemini-nano-banana-3", proSlow = "openrouter:google/gemini-3-pro-image"
let gptImage = "openrouter:openai/gpt-image-2.6-sunburst"
let oldServer = [proSlow, gptImage, "openrouter:black-forest-labs/flux-3-image", "openrouter:bytedance-seed/seedream-5-0-pro"]
check(RenderSpeed.preferred(maxQuality: false, offered: oldServer + [fastNB3]) == fastNB3, "быстрый: Nano Banana 3, если сервер его предлагает")
check(RenderSpeed.preferred(maxQuality: false, offered: oldServer) == nil, "без Nano Banana 3 — порядок сервера, не GPT Image (нет 2K)")
check(RenderSpeed.preferred(maxQuality: false, offered: []) == fastNB3, "список ещё не пришёл — просим быстрый (незнакомый сервер пропустит)")
check(RenderSpeed.preferred(maxQuality: true, offered: oldServer + [fastNB3]) == proSlow, "«Максимум качества» — Nano Banana Pro")
check(RenderSpeed.hasChoice(offered: oldServer + [fastNB3]) && !RenderSpeed.hasChoice(offered: oldServer),
      "переключатель — только когда есть оба движка")
check(RenderSpeed.fast(maxQuality: false, offered: [fastNB3]) && !RenderSpeed.fast(maxQuality: true, offered: [fastNB3])
      && !RenderSpeed.fast(maxQuality: false, offered: oldServer), "«15–30 с» — только когда рисует быстрый движок")
check(RenderSpeed.pinned(proSlow, maxQuality: false, prefer: fastNB3) == nil, "медленный закреплённый движок при быстром выборе — не держим")
check(RenderSpeed.pinned(proSlow, maxQuality: false, prefer: nil) == proSlow, "быстрого на сервере нет — облик дома важнее")
check(RenderSpeed.pinned(fastNB3, maxQuality: false, prefer: fastNB3) == fastNB3, "закреплён тот же — держим")
check(RenderSpeed.pinned(fastNB3, maxQuality: true, prefer: proSlow) == nil, "«Максимум качества» — быстрый закреплённый не держим")
check(RenderSpeed.pinned(proSlow, maxQuality: true, prefer: proSlow) == proSlow, "«Максимум качества» — Pro держим")
check(RenderSpeed.pinned("openrouter:bytedance-seed/seedream-5-0-pro", maxQuality: false, prefer: fastNB3) == nil, "Seedream (95 с) — не держим")
check(RenderSpeed.pinned(gptImage, maxQuality: false, prefer: fastNB3) == gptImage, "GPT Image (17 с) — не медленный, облик дома держим")
check(RenderSpeed.pinned(nil, maxQuality: false, prefer: fastNB3) == nil && RenderSpeed.pinned("", maxQuality: true, prefer: proSlow) == nil,
      "без движка — порядок сервера")
check(RenderSpeed.fastEngines.allSatisfy { !RenderSpeed.isSlow($0) } && RenderSpeed.qualityEngines.allSatisfy { RenderSpeed.isSlow($0) },
      "быстрые — не медленные, качественный — медленный")

// Параллельность по свободной памяти: точки 360° — 1…3, кадры прогулки — 4 или 6…8; память — перед каждым запуском.
let speedMB: UInt64 = 1 << 20
check(RenderSpeed.pointsInFlight(availableMemory: 0) == 1, "память неизвестна — точки по одной")
check(RenderSpeed.pointsInFlight(availableMemory: 700 * speedMB) == 1, "мало памяти — по одной")
check(RenderSpeed.pointsInFlight(availableMemory: 1600 * speedMB) == 2, "1,6 ГБ — две точки")
check(RenderSpeed.pointsInFlight(availableMemory: 3000 * speedMB) == 3, "3 ГБ — три точки")
check(RenderSpeed.pointsInFlight(availableMemory: 20_000 * speedMB) == 3, "больше трёх — никогда")
check(RenderSpeed.walkInFlight(availableMemory: 0) == 4, "память неизвестна — 4 кадра, как раньше")
check(RenderSpeed.walkInFlight(availableMemory: 900 * speedMB) == 4, "мало памяти — 4 кадра")
check(RenderSpeed.walkInFlight(availableMemory: 1200 * speedMB) == 6, "1,2 ГБ — 6 кадров")
check(RenderSpeed.walkInFlight(availableMemory: 4000 * speedMB) == 8, "много памяти — 8, не больше")
check(RenderSpeed.canStart(running: 0, lanes: 3, availableMemory: 0, perItem: RenderSpeed.pointMemory), "первая точка — всегда")
check(RenderSpeed.canStart(running: 1, lanes: 3, availableMemory: 1200 * speedMB, perItem: RenderSpeed.pointMemory),
      "вторая — если хватает памяти")
check(!RenderSpeed.canStart(running: 1, lanes: 3, availableMemory: 900 * speedMB, perItem: RenderSpeed.pointMemory),
      "память заняли — вторую не начинаем")
check(!RenderSpeed.canStart(running: 3, lanes: 3, availableMemory: 20_000 * speedMB, perItem: RenderSpeed.pointMemory), "не больше lanes")
// Разгон: без «образца манеры» первая точка/кадр — одна, потом все.
check(RenderSpeed.lanes(3, anchored: false, finished: 0) == 1, "без образца — первая одна")
check(RenderSpeed.lanes(3, anchored: false, finished: 1) == 3, "первая готова — все")
check(RenderSpeed.lanes(8, anchored: true, finished: 0) == 8, "образец есть — сразу все")
check(RenderSpeed.lanes(0, anchored: true, finished: 5) == 1, "хоть одна")

// Темп: не чаще предела сервера в минуту, с запасом на другие запросы установки.
check(RenderSpeed.serverPerMinute(billed: false, reported: nil) == 20 && RenderSpeed.serverPerMinute(billed: true, reported: nil) == 60,
      "предел по умолчанию — как на сервере")
check(RenderSpeed.serverPerMinute(billed: true, reported: 90) == 90 && RenderSpeed.serverPerMinute(billed: false, reported: 0) == 20,
      "предел, который прислал сервер")
check(RenderSpeed.pace(serverPerMinute: 20) == 17 && RenderSpeed.pace(serverPerMinute: 60) == 51 && RenderSpeed.pace(serverPerMinute: 1) == 1,
      "запас ~15 %, не меньше двух")
check(RenderSpeed.pacerWait(starts: [], now: 100, limit: 17) == 0, "пусто — сразу")
let paced = (0..<17).map { 100 + TimeInterval($0) }
check(RenderSpeed.pacerWait(starts: paced, now: 120, limit: 18) == 0, "есть место — сразу")
near(RenderSpeed.pacerWait(starts: paced, now: 120, limit: 17), 40.05, "окно полно — ждать, пока выйдет самый ранний", 1e-6)
near(RenderSpeed.pacerWait(starts: paced, now: 120, limit: 15), 42.05, "сверх предела — ждать третий с начала", 1e-6)
check(RenderSpeed.pacerWait(starts: paced, now: 161, limit: 17) == 0, "минута прошла — сразу")
// Сервер занят (429) — пауза и повтор, попытка не тратится, но не дольше срока кадра.
check(RenderPolicy.decide(.busy, attempt: 2, active: 10) == .retry(after: RenderPolicy.busyPause), "занят — повтор после паузы")
check(RenderPolicy.decide(.busy, attempt: 0, active: 590) == .giveUp, "занят, а срок кончается — не ждём")
check(RenderPolicy.decide(.busy, attempt: RenderPolicy.busyAttempts - 1, active: 10) == .giveUp,
      "занят много раз подряд — не повторяем бесконечно (быстрый 429 почти не двигал часы)")
var busyClock = RenderClock(limit: 180)
for _ in 0..<RenderPolicy.busyAttempts { busyClock.spend(RenderPolicy.busyPause) }
check(busyClock.active == Double(RenderPolicy.busyAttempts) * RenderPolicy.busyPause && busyClock.remaining == 60,
      "паузы повторов — в срок кадра")

// Оценки на экране: было — точки по очереди по 1,6 мин и волны прогулки по 4 кадра × 75 с.
check(RenderSpeed.hdSeconds(fast: true) < RenderSpeed.hdSeconds(fast: false), "HD быстрым движком — быстрее")
near(RenderSpeed.seconds360(points: 9, fast: true, lanes: 3, pace: 51), 165, "улица 9 точек, быстрый движок, 3 сразу — 2¾ мин")
near(RenderSpeed.seconds360(points: 9, fast: true, lanes: 3, pace: 17), 9 * 8 * 60 / 17.0, "без оплаты — по темпу сервера", 1e-6)
near(RenderSpeed.seconds360(points: 9, fast: false, lanes: 1, pace: 51), 9 * 96, "медленный движок по одной — как раньше")
check(RenderSpeed.seconds360(points: 0, fast: true, lanes: 3, pace: 51) == 0, "нет точек — ноль")
near(RenderSpeed.walkSeconds(frames: 24, fast: true, lanes: 8, pace: 51), 180, "прогулка 24 кадра: разгон + 3 волны по 30 с + сборка")
near(RenderSpeed.walkSeconds(frames: 24, fast: false, lanes: 4, pace: 51), 75 + 6 * 75 + 60, "медленный движок по 4 — около прежней оценки")
near(RenderSpeed.walkSeconds(frames: 1, fast: true, lanes: 8, pace: 51), 90, "один кадр — кадр и сборка")
check(RenderSpeed.minutes(165) == 3 && RenderSpeed.minutes(10) == 2 && RenderSpeed.minutes(0) == 2, "минуты — вверх, не меньше двух")

// Перерисовка только при мелком отличии: на месте 75 % рёбер вместо 78 % или сдвиг 5 вместо 4 — без повтора;
// блики, выдуманное и вид за окном — как в строгой.
let speedStrictScore = RenderScore(recall: 0.85, invented: 0.01, glare: 0.001, outsideMatch: nil, dx: 1, dy: 1, scale: 1, density: 0.1)
check(!RenderSpeed.needsRedraw(speedStrictScore), "строгий кадр не перерисовываем")
var speedNearScore = speedStrictScore; speedNearScore.recall = 0.76; speedNearScore.dx = 5
check(!RenderVerifier.passes(speedNearScore, .strict) && !RenderSpeed.needsRedraw(speedNearScore), "мелкое отличие — без полной перерисовки")
var speedFarScore = speedStrictScore; speedFarScore.recall = 0.70
check(RenderVerifier.passes(speedFarScore, .soft) && RenderSpeed.needsRedraw(speedFarScore), "заметное отличие — перерисовываем")
var speedGlareScore = speedStrictScore; speedGlareScore.glare = 0.006
check(RenderSpeed.needsRedraw(speedGlareScore), "блики сверх строгой — перерисовываем")
var speedInventedScore = speedStrictScore; speedInventedScore.invented = 0.025
check(RenderSpeed.needsRedraw(speedInventedScore), "выдуманное сверх строгой — перерисовываем")
var speedOutsideScore = speedStrictScore; speedOutsideScore.outsideMatch = 0.4
check(RenderSpeed.needsRedraw(speedOutsideScore), "вид за окном сверх строгой — перерисовываем")
check(RenderSpeed.near.recall < RenderVerifier.Limits.strict.recall && RenderSpeed.near.recall > RenderVerifier.Limits.soft.recall,
      "почти строгая — между строгой и мягкой")
check(RenderSpeed.near.glare == RenderVerifier.Limits.strict.glare && RenderSpeed.near.invented == RenderVerifier.Limits.strict.invented
      && RenderSpeed.near.outside == RenderVerifier.Limits.strict.outside, "блики, выдуманное, окно — строго")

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
check(RenderJobKey.stoppable(taskID: "design-UUID"), "дизайн‑презентация — через конвейер рендера, её можно остановить")
check(!RenderJobKey.stoppable(taskID: "smeta") && !RenderJobKey.stoppable(taskID: "photo-1"), "задачи без ключа — нет")
// Метка запуска «перерисовать»: свежий ключ кадра, номер кадра и задача — те же; повторы «:aN» ключ кадра не меняют.
let runNonce = RenderJobKey.nonce()
check(runNonce.count == 7 && runNonce.hasPrefix("-") && runNonce != RenderJobKey.nonce(), "метка запуска — 6 знаков, каждый раз новая")
let freshKey = "walk:k9x:3" + runNonce
check(RenderJobKey.job(requestKey: freshKey) == "k9x" && RenderJobKey.item(requestKey: freshKey + ":a2") == "3" + runNonce, "метка запуска — в части кадра")
check(RenderJobKey.index(item: "3" + runNonce) == 3 && RenderJobKey.index(item: "12") == 12, "номер кадра с меткой запуска")
check(RenderJobKey.index(item: "front") == nil && RenderJobKey.index(item: "3x") == nil && RenderJobKey.index(item: "") == nil, "не номер — без номера")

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

// 6. Новые этапы конвейера с проверкой геометрии: после «Готово», прежние номера не меняются.
check(RenderStep.done.rawValue == 6 && RenderStep.checking.rawValue == 7 && RenderStep.fixing.rawValue == 8 && RenderStep.stitching.rawValue == 9, "новые этапы — после .done")
check(RenderStep.checking.title == "Проверяем геометрию" && RenderStep.fixing.title == "Перерисовываем точнее" && RenderStep.stitching.title == "Склеиваем 360°", "названия новых этапов")
near(RenderStep.checking.fraction, 0.7, "проверка — 70 % кадра")
near(RenderStep.fixing.fraction, 0.3, "перерисовка — 30 %")
near(RenderStep.stitching.fraction, 0.88, "склейка — 88 %")
var fixing = RenderBatch(total: 1)
fixing.set("0", title: "", step: .checking)
fixing.set("0", title: "", step: .fixing)
near(fixing.items["0"]?.fraction ?? 0, 0.7, "перерисовка не отнимает ход проверки")

// 7. Рецепт рендера: ключи для сервера, сырые значения, текст правил без «equirectangular».
check(RenderFeature.roomEdit.rawValue == "room-edit" && RenderFeature.housePhotos.rawValue == "house-photos"
      && RenderFeature.windowPlate.rawValue == "window-plate" && RenderFeature.aiShot.rawValue == "ai-shot"
      && RenderFeature.live360.rawValue == "live360" && RenderFeature.street360.rawValue == "street360", "сырые значения функций")
var recipe = RenderRecipe(feature: .live360, view: .interior, fov: 100)
check(recipe.aspect == "1:1" && recipe.resolution == "2K" && recipe.light == .day && recipe.outside == .sketch && recipe.allowDecor && recipe.attempt == 1, "значения по умолчанию")
recipe.roles = [.lines, .anchor]
let plainKeys = Set(recipe.json.keys)
check(plainKeys == ["v", "feature", "view", "fov", "light", "outside", "allowDecor", "roles", "attempt"], "ключи рецепта: \(plainKeys.sorted())")
check(recipe.json["v"] as? Int == 1 && recipe.json["feature"] as? String == "live360" && recipe.json["view"] as? String == "interior", "версия, функция, вид")
check((recipe.json["roles"] as? [String]) == ["lines", "anchor"] && recipe.json["fov"] as? Double == 100, "роли и объектив")
recipe.style = "  "
recipe.fix = "Edges moved."
recipe.edit = "Replace the sofa"
let fullKeys = Set(recipe.json.keys)
check(fullKeys == plainKeys.union(["fix", "edit"]), "пустой стиль не уходит, правка и исправление — уходят")
let prompt = RenderRecipe(feature: .walk, view: .interior).fallbackPrompt(facts: "Living room 5x4 m, equirectangular panorama, oak floor.")
check(prompt.contains("GEOMETRY LOCK") && prompt.contains("perfectly straight"), "в запасном тексте — замок геометрии")
check(!prompt.lowercased().contains("equirectangular") && prompt.contains("oak floor"), "без «equirectangular», факты на месте")
check(prompt.contains("No glare"), "без бликов")
var plate = RenderRecipe(feature: .windowPlate, view: .exterior)
plate.roles = [.lines]
let platePrompt = plate.fallbackPrompt(facts: "")
check(platePrompt.contains("window") && platePrompt.contains("Image 2 is an exact line drawing") && !platePrompt.contains("Through windows"), "вид из окна")

// 8. Проверка геометрии рендера на синтетической комнате 256×192 (стены, потолок, пол, окно, дверь, диван, светильник).
let rw = 256, rh = 192
var roomLum = GrayMap(width: rw, height: rh)
var roomClasses = [UInt8](repeating: 0, count: rw * rh)
var region = [Int](repeating: 0, count: rw * rh)
for y in 0..<rh {
    for x in 0..<rw {
        let fx = Double(x), fy = Double(y)
        var r = 0, c: UInt8 = 0, l = 0.0
        if x >= 80 && x < 176 && y >= 50 && y < 130 {
            (r, c, l) = (1, 0, 0.62)
        } else {
            let tt = (50 - fy) / 50, tl = (80 - fx) / 80, tr = (fx - 175) / 80, tb = (fy - 129) / 62
            let m = max(tt, tl, tr, tb)
            if m == tt { (r, c, l) = (2, 2, 0.86) }
            else if m == tb { (r, c, l) = (3, 1, 0.38) }
            else if m == tl {
                (r, c, l) = (4, 0, 0.55)
                let yt = 50 - 50 * tl, yb = 129 + 62 * tl, f = (fy - yt) / (yb - yt)
                if tl >= 0.45 && tl <= 0.75 && f >= 0.25 { (r, c, l) = (5, 4, 0.42) }
            } else {
                (r, c, l) = (6, 0, 0.5)
                let yt = 50 - 50 * tr, yb = 129 + 62 * tr, f = (fy - yt) / (yb - yt)
                if tr >= 0.3 && tr <= 0.7 && f >= 0.3 && f <= 0.65 {
                    (r, c, l) = f < 0.5 ? (7, SketchClass.sky.rawValue | SketchClass.outsideBit, 0.9) : (8, SketchClass.outside.rawValue | SketchClass.outsideBit, 0.7)
                }
            }
        }
        if x >= 96 && x < 170 && y >= 118 && y < 150 { (r, c, l) = y < 128 ? (9, 5, 0.45) : (10, 5, 0.3) }
        if (x - 128) * (x - 128) + (y - 25) * (y - 25) <= 36 { (r, c, l) = (11, 6, 0.98) }
        roomLum[x, y] = Float(l + 0.04 * (fy / Double(rh) - 0.5) * (c != 6 ? 1 : 0))
        roomClasses[y * rw + x] = c
        region[y * rw + x] = r
    }
}
// Эталон — границы областей (по обе стороны), как рёбра проходов эскиза.
var roomRef = GrayMap(width: rw, height: rh)
for y in 0..<rh {
    for x in 0..<rw {
        let i = y * rw + x
        if x + 1 < rw, region[i] != region[i + 1] { roomRef.values[i] = 1; roomRef.values[i + 1] = 1 }
        if y + 1 < rh, region[i] != region[i + rw] { roomRef.values[i] = 1; roomRef.values[i + rw] = 1 }
    }
}
func roomScore(_ candidate: GrayMap) -> RenderScore {
    RenderVerifier.score(reference: roomRef, sketch: roomLum, candidate: candidate, classes: roomClasses, checkOutside: true)
}
func shiftedRoom(_ dx: Int, _ dy: Int) -> GrayMap {
    var out = roomLum
    for y in 0..<rh { for x in 0..<rw { out[x, y] = roomLum[min(rw - 1, max(0, x - dx)), min(rh - 1, max(0, y - dy))] } }
    return out
}

check(SketchClass.of(SketchClass.sky.rawValue | SketchClass.outsideBit) == .sky && SketchClass.isOutsideWorld(0x17) && !SketchClass.isOutsideWorld(0x05), "коды классов")
let grid4x3 = RenderVerifier.verifySize(width: 1536, height: 1152), grid16x9 = RenderVerifier.verifySize(width: 2048, height: 1152)
let gridSmall = RenderVerifier.verifySize(width: 100, height: 80)
check(grid4x3.width == 256 && grid4x3.height == 192 && grid16x9.width == 256 && grid16x9.height == 144
      && gridSmall.width == 100 && gridSmall.height == 80, "размер сетки проверки")
var checker = [UInt8](repeating: 255, count: 512 * 384 * 4)
for y in 0..<384 { for x in 0..<512 where (x + y) % 2 == 0 { for c in 0..<3 { checker[(y * 512 + x) * 4 + c] = 0 } } }
let averaged = RenderVerifier.luminance(rgba: checker, width: 512, height: 384)
check(averaged.width == 256 && averaged.height == 192 && abs(averaged[10, 10] - 0.5) < 0.01, "яркость — среднее по блоку")
var step = GrayMap(width: 32, height: 32)
for y in 0..<32 { for x in 16..<32 { step[x, y] = 0.6 } }
let stepEdges = RenderVerifier.edges(step)
check(stepEdges[15, 10] + stepEdges[16, 10] >= 1 && stepEdges[5, 10] == 0 && stepEdges[25, 10] == 0, "ребро ступени найдено, ровные места пусты")
let stepDistance = RenderVerifier.distance(stepEdges)
check(abs(stepDistance[10 * 32 + 10] - Float(min(abs(10 - 15), abs(10 - 16)))) <= 1, "расстояние до ребра")

let identical = roomScore(roomLum)
check(identical.recall >= 0.99 && identical.invented == 0 && identical.glare == 0, "сам с собой: recall \(identical.recall)")
check(RenderVerifier.passes(identical) && RenderVerifier.fixText(identical) == nil, "сам с собой — принят без подсказок")
check(identical.outsideMatch.map { $0 > 0.99 } ?? false, "вид за окном совпадает с собой")
let moved = RenderVerifier.register(reference: roomRef, candidate: shiftedRoom(4, 3))
check(moved.dx == 4 && moved.dy == 3 && moved.scale == 1 && moved.recall >= 0.95, "сдвиг 4/3 найден, масштаб 1: \(moved)")
let far = RenderVerifier.register(reference: roomRef, candidate: shiftedRoom(8, 0))
check(far.dx == 6 && far.dy == 0 && far.recall >= 0.9, "сдвиг на 8 px найден до края поиска: \(far)")
let farScore = roomScore(shiftedRoom(8, 0))
check(!RenderVerifier.passes(farScore) && (RenderVerifier.fixText(farScore) ?? "").contains("framing"), "сдвиг на 8 px — кадр отклонён")

var barrel = roomLum
let bcx = Double(rw - 1) / 2, bcy = Double(rh - 1) / 2, unit = Double(rh) / 2
for y in 0..<rh {
    for x in 0..<rw {
        let nx = (Double(x) - bcx) / unit, ny = (Double(y) - bcy) / unit
        let f = 1 + 0.1 * (nx * nx + ny * ny)
        let sx = min(rw - 1, max(0, Int((bcx + nx * f * unit).rounded()))), sy = min(rh - 1, max(0, Int((bcy + ny * f * unit).rounded())))
        barrel[x, y] = roomLum[sx, sy]
    }
}
let barrelScore = roomScore(barrel)
check(barrelScore.recall < RenderVerifier.Limits.strict.recall && !RenderVerifier.passes(barrelScore), "бочка k=0,1 — ниже строгого предела: \(barrelScore.recall)")
check((RenderVerifier.fixText(barrelScore) ?? "").contains("straight"), "подсказка про прямые")

func blur(_ map: GrayMap) -> GrayMap {
    var horizontal = map, out = map
    for y in 0..<rh { for x in 0..<rw { horizontal[x, y] = (map[max(0, x - 1), y] + 2 * map[x, y] + map[min(rw - 1, x + 1), y]) / 4 } }
    for y in 0..<rh { for x in 0..<rw { out[x, y] = (horizontal[x, max(0, y - 1)] + 2 * horizontal[x, y] + horizontal[x, min(rh - 1, y + 1)]) / 4 } }
    return out
}
var noisy = blur(blur(roomLum))
var seed: UInt64 = 12345
for i in noisy.values.indices {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    let noise = (Double(seed >> 33) / 2147483648 - 0.5) * 2 * 0.03
    noisy.values[i] = Float(max(0, min(1, Double(noisy.values[i]) * 0.8 + noise)))
}
let noisyScore = roomScore(noisy)
check(RenderVerifier.passes(noisyScore), "размытие + шум + 0,8 — та же геометрия, принят: \(noisyScore)")

var glare = roomLum
for y in 0..<rh { for x in 0..<rw where (x - 128) * (x - 128) + (y - 90) * (y - 90) <= 18 * 18 { glare[x, y] = 1 } }
let glareScore = roomScore(glare)
check(glareScore.glare > RenderVerifier.Limits.strict.glare && !RenderVerifier.passes(glareScore), "блик — отклонён: \(glareScore.glare)")
check((RenderVerifier.fixText(glareScore) ?? "").contains("glare"), "подсказка про блики")
var lampOnly = roomLum
for y in 0..<rh { for x in 0..<rw where roomClasses[y * rw + x] == SketchClass.lamp.rawValue { lampOnly[x, y] = 1 } }
check(roomScore(lampOnly).glare == 0, "яркий светильник — не блик")

var invented = roomLum
for y in 70..<92 { for x in 98..<132 { invented[x, y] = 0.25 } }
let inventedScore = roomScore(invented)
check(inventedScore.invented > RenderVerifier.Limits.strict.invented && !RenderVerifier.passes(inventedScore), "выдуманный прямоугольник на стене — отклонён: \(inventedScore.invented)")
check((RenderVerifier.fixText(inventedScore) ?? "").contains("plain walls"), "подсказка про выдуманное")

var sparse = GrayMap(width: rw, height: rh)
for x in 100..<120 { sparse[x, 100] = 1; sparse[x, 101] = 1 }
var randomMap = GrayMap(width: rw, height: rh)
for i in randomMap.values.indices { seed = seed &* 6364136223846793005 &+ 1442695040888963407; randomMap.values[i] = Float(seed >> 40) / Float(1 << 24) }
let sparseScore = RenderVerifier.score(reference: sparse, sketch: roomLum, candidate: randomMap, classes: nil, checkOutside: false)
check(sparseScore.density < 0.012 && sparseScore.recall == 1, "почти пустой кадр (потолок) — recall 1")
check(RenderVerifier.quality(identical) > RenderVerifier.quality(glareScore) && RenderVerifier.quality(identical) > RenderVerifier.quality(inventedScore), "лучшая попытка — без блика и выдуманного")

// Природа и небо за окном — не геометрия: ИИ перерисовал вид (граница неба и газона исчезла) — recall тот же, кадр принят.
var nature = roomLum
for i in nature.values.indices where SketchClass.isOutsideWorld(roomClasses[i]) { nature.values[i] = 0.3 }
let natureScore = RenderVerifier.score(reference: roomRef, sketch: roomLum, candidate: nature, classes: roomClasses, checkOutside: false)
check(natureScore.recall >= 0.97 && RenderVerifier.passes(natureScore), "другой вид за окном — рёбра природы не в счёт, принят: \(natureScore)")
// Вид снаружи: фасад и крыша под walkExterior проверяются как геометрия, газон и небо остаются миром снаружи.
let exteriorCodes = RenderVerifier.exteriorClasses([
    SketchClass.structure.rawValue | SketchClass.outsideBit, SketchClass.door.rawValue | SketchClass.outsideBit,
    SketchClass.outside.rawValue | SketchClass.outsideBit, SketchClass.sky.rawValue | SketchClass.outsideBit, SketchClass.furniture.rawValue,
])
check(exteriorCodes == [SketchClass.structure.rawValue, SketchClass.door.rawValue, SketchClass.outside.rawValue | SketchClass.outsideBit,
                        SketchClass.sky.rawValue | SketchClass.outsideBit, SketchClass.furniture.rawValue], "классы вида снаружи: \(exteriorCodes)")
let facadeClasses = roomClasses.map { SketchClass.of($0) == .outside || SketchClass.of($0) == .sky ? $0 : $0 | SketchClass.outsideBit }
let facadeGlare = RenderVerifier.score(reference: roomRef, sketch: roomLum, candidate: glare, classes: RenderVerifier.exteriorClasses(facadeClasses), checkOutside: false)
check(!RenderVerifier.passes(facadeGlare), "блик на фасаде дома (вид снаружи) — отклонён: \(facadeGlare.glare)")

// Выдуманный предмет — замкнутый контур (рамка, 3–4 стороны) на ровной стене; угол, тень или шов — не предмет.
func contour(_ marks: [(Int, Int)]) -> [Bool] {
    var mask = [Bool](repeating: false, count: rw * rh)
    for (x, y) in marks { mask[y * rw + x] = true }
    return mask
}
let frame = contour((40..<52).flatMap { [($0, 50), ($0, 59)] } + (50..<60).flatMap { [(40, $0), (51, $0)] })
check(RenderVerifier.inventedObjects(frame, width: rw, height: rh) == 40, "рамка 12×10 — предмет")
let threeSides = contour((40..<52).flatMap { [($0, 50), ($0, 59)] } + (50..<60).map { (51, $0) })
check(RenderVerifier.inventedObjects(threeSides, width: rw, height: rh) == 32, "три стороны рамки (четвёртая у стыка стен) — предмет")
let corner = contour((40..<60).map { ($0, 50) } + (50..<70).map { (40, $0) })
check(RenderVerifier.inventedObjects(corner, width: rw, height: rh) == 0, "угол (тень, стык) — не предмет")
let seam = contour((10..<60).map { ($0, 80) })
check(RenderVerifier.inventedObjects(seam, width: rw, height: rh) == 0, "линия — не предмет")

// Вид снаружи: грань из одного газона (под ногами) не сверяется по виду — полосы живого газона не ошибка;
// изнутри та же замена ровного вида на рисунок — ошибка.
let lawnSketch = GrayMap(width: rw, height: rh, fill: 0.35)
let lawnClasses = [UInt8](repeating: SketchClass.outside.rawValue | SketchClass.outsideBit, count: rw * rh)
var mowed = lawnSketch
for y in 0..<rh { for x in 0..<rw { mowed[x, y] = (x / 12) % 2 == 0 ? 0.3 : 0.42 } }
let emptyRef = GrayMap(width: rw, height: rh)
let lawnOutside = RenderVerifier.score(reference: emptyRef, sketch: lawnSketch, candidate: mowed, classes: lawnClasses, checkOutside: true, exterior: true)
check(lawnOutside.outsideMatch == nil && RenderVerifier.passes(lawnOutside), "газон снаружи — вид не сверяется, принят: \(lawnOutside)")
let lawnInside = RenderVerifier.score(reference: emptyRef, sketch: lawnSketch, candidate: mowed, classes: lawnClasses, checkOutside: true)
check(lawnInside.outsideMatch == 0 && !RenderVerifier.passes(lawnInside), "ровный вид за окном изнутри стал другим — отклонён")
// Фасад занимает половину кадра — вид вокруг дома сверяется.
var facadeSketch = lawnSketch
var facadeCodes = lawnClasses
var facadeRegion = [Int](repeating: 0, count: rw * rh)
for y in 0..<rh {
    for x in 0..<rw {
        if y < 80 { facadeSketch[x, y] = 0.8; facadeCodes[y * rw + x] = SketchClass.sky.rawValue | SketchClass.outsideBit }
        if y >= 60 && x >= 60 && x < 200 { facadeSketch[x, y] = 0.55; facadeCodes[y * rw + x] = SketchClass.structure.rawValue; facadeRegion[y * rw + x] = 1 }
    }
}
var facadeRef = GrayMap(width: rw, height: rh)
for y in 0..<rh {
    for x in 0..<rw {
        let i = y * rw + x
        if x + 1 < rw, facadeRegion[i] != facadeRegion[i + 1] { facadeRef.values[i] = 1; facadeRef.values[i + 1] = 1 }
        if y + 1 < rh, facadeRegion[i] != facadeRegion[i + rw] { facadeRef.values[i] = 1; facadeRef.values[i + rw] = 1 }
    }
}
let facadeSelf = RenderVerifier.score(reference: facadeRef, sketch: facadeSketch, candidate: facadeSketch, classes: facadeCodes, checkOutside: true, exterior: true)
check((facadeSelf.outsideMatch ?? 0) > 0.99 && RenderVerifier.passes(facadeSelf), "фасад с садом и небом — вид сверяется: \(facadeSelf)")

// Вид снаружи без классов (фото дома, скан): облака на небе — не блики, блик на фасаде — блик.
var housePhoto = GrayMap(width: rw, height: rh, fill: 0.5)
for y in 0..<rh { for x in 0..<rw { if y < 60 { housePhoto[x, y] = 0.85 } else if y >= 100 && y < 170 && x >= 60 && x < 200 { housePhoto[x, y] = 0.3 } } }
let houseEdges = RenderVerifier.edges(housePhoto)
var clouds = housePhoto
for y in 0..<rh { for x in 0..<rw where (x - 60) * (x - 60) + (y - 25) * (y - 25) <= 144 || (x - 170) * (x - 170) + (y - 30) * (y - 30) <= 144 { clouds[x, y] = 1 } }
let cloudsOutside = RenderVerifier.score(reference: houseEdges, sketch: housePhoto, candidate: clouds, classes: nil, checkOutside: false, exterior: true)
check(cloudsOutside.glare == 0, "облака на небе снаружи — не блик: \(cloudsOutside.glare)")
let cloudsInside = RenderVerifier.score(reference: houseEdges, sketch: housePhoto, candidate: clouds, classes: nil, checkOutside: false)
check(cloudsInside.glare > RenderVerifier.Limits.strict.glare, "без вида снаружи то же — блик")
var facadeBlob = housePhoto
for y in 0..<rh { for x in 0..<rw where (x - 128) * (x - 128) + (y - 130) * (y - 130) <= 144 { facadeBlob[x, y] = 1 } }
let blobOutside = RenderVerifier.score(reference: houseEdges, sketch: housePhoto, candidate: facadeBlob, classes: nil, checkOutside: false, exterior: true)
check(blobOutside.glare > RenderVerifier.Limits.strict.glare, "блик на фасаде дома на фото — блик: \(blobOutside.glare)")

// Скан в образе: без задачи фотографа недвижимости и дневного света, с образом и всем замком геометрии.
var winterScan = RenderRecipe(feature: .scan, view: .exterior)
winterScan.style = "Winter: fresh snow on the ground and roof, soft overcast light."
let winterPrompt = winterScan.fallbackPrompt(facts: "")
check(winterPrompt.contains("Look: Winter"), "скан в образе: образ в просьбе")
check(winterPrompt.contains("GEOMETRY LOCK"), "скан в образе: замок геометрии")
check(!winterPrompt.contains("real-estate") && !winterPrompt.contains("architectural photographer"), "скан в образе: без фотографа недвижимости")
check(!winterPrompt.contains("no haze"), "скан в образе: дымка по образу")
let plainScan = RenderRecipe(feature: .scan, view: .interior).fallbackPrompt(facts: "")
check(plainScan.contains("architectural photographer"), "скан без образа — прежняя просьба")

// Общий срок кадра на все попытки проверки геометрии: не 3 × 10 минут.
check(RenderPolicy.attemptLimit(spent: 0, hasResult: false) == RenderPolicy.jobLimit, "первая попытка — полный срок")
check(RenderPolicy.attemptLimit(spent: 500, hasResult: true) == 400, "перерисовка — остаток срока кадра")
check(RenderPolicy.attemptLimit(spent: 800, hasResult: true) == nil, "мало времени и кадр есть — отдаём лучший")
check(RenderPolicy.attemptLimit(spent: 2000, hasResult: false) == RenderPolicy.minFixWindow, "кадра нет — короткая последняя попытка")
check(RenderPolicy.frameLimit < 3 * RenderPolicy.jobLimit, "кадр короче трёх полных попыток")

// Журнал скорости: последние 200 записей, итоги по виду, виды задач по номеру плашки, накопление кадров задачи, файл.
let perfFile = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString).json")
PerfLog.file = perfFile
PerfLog.clear()
for i in 0..<205 { PerfLog.record(kind: .room, seconds: Double(i % 10 + 1)) }
check(PerfLog.entries().count == PerfLog.limit, "журнал — последние 200")
PerfLog.clear()
PerfLog.record(kind: .room, seconds: 40)
PerfLog.record(kind: .room, seconds: 80, outcome: .best)
PerfLog.record(kind: .room, seconds: 500, outcome: .failed)
PerfLog.record(kind: .voice, seconds: 0.8, firstFrame: 0.8)
let roomStats = PerfLog.stats(PerfLog.entries()).first { $0.kind == .room }
check(roomStats?.count == 3 && roomStats?.timed == 2 && roomStats?.failed == 1 && roomStats?.stopped == 0, "ошибка — в счётчике")
check(roomStats?.last == 80 && roomStats?.average == 60 && roomStats?.worst == 80, "последний, средний, худший — без ошибок")
check(PerfLog.stats(PerfLog.entries()).first { $0.kind == .voice }?.firstFrame == 0.8, "голос в итогах, задержка до звука")
check(roomStats?.firstFrame == nil, "первый кадр не мерили — его нет в итогах")
// Журнал переживает перезапуск: файл записан и читается заново.
PerfLog.flush()
PerfLog.file = perfFile
check(PerfLog.entries().count == 4 && PerfLog.entries().last?.kind == .voice, "журнал читается из файла")
check(PerfLog.parts(680).minutes == 11 && PerfLog.parts(680).seconds == 20, "11 мин 20 с")
check(PerfLog.parts(42).minutes == 0 && PerfLog.parts(42).seconds == 42, "42 с")
check(PerfKind.task("render-materials-1") == .materials && PerfKind.task("render-studio-x") == .studio, "вид задачи: отделка, студия")
check(PerfKind.task("render-abc") == .room && PerfKind.task("render-abc", edit: true) == .roomEdit, "вид задачи: комната и правка")
check(PerfKind.task("street360-k") == .street360 && PerfKind.task("smeta-1") == nil, "улица 360; смета — не рендер")
check(PerfKind.task("design-pres-1") == .design && PerfKind.task("housephotos-h") == .housePhotos, "презентация, фото дома")
check(PerfKind(feature: .windowPlate) == .window && PerfKind(feature: .housePhotos) == .houseShot, "вид из окна, кадр дома")
check(PerfKind.housePhotos.countsFrames && PerfKind.walk.countsFrames && !PerfKind.street360.countsFrames && PerfKind.street360.countsPoints,
      "фото дома и прогулка — кадры, улица 360 — точки")
let t0 = Date()
PerfLog.accumulate(job: "j", firstAnswer: t0.addingTimeInterval(30), attempts: 2, engine: "a", credits: 4)
PerfLog.accumulate(job: "j", firstAnswer: t0.addingTimeInterval(20), attempts: 1, engine: "b", credits: 2, outcome: .best)
PerfLog.accumulate(job: "j", firstAnswer: nil, attempts: 0, engine: nil, credits: nil)
let acc = PerfLog.take(job: "j")
check(acc?.attempts == 3 && acc?.credits == 6 && acc?.engine == "b", "кадры задачи складываются")
check(acc?.firstAnswer == t0.addingTimeInterval(20), "первый ответ — самый ранний")
check(acc?.outcome == .best, "итог кадров — худший (лучший вариант, а не «готово»)")
check(PerfLog.take(job: "j") == nil, "накопленное забирается один раз")
PerfLog.accumulate(job: "k", firstAnswer: nil, attempts: 1, engine: nil, credits: nil, outcome: .stopped)
PerfLog.accumulate(job: "k", firstAnswer: nil, attempts: 1, engine: nil, credits: nil, outcome: .best)
check(PerfLog.take(job: "k")?.outcome == .stopped, "остановка важнее лучшего варианта")
PerfLog.clear()
try? FileManager.default.removeItem(at: perfFile)

print("Render tests passed: \(passed)")
