import Foundation

// Платная работа, которая живёт дольше экрана, — от нажатия до записи на диске: счёт по фото, проверка сметы, цены
// материалов, размеры по фото. Главное правило: списали — ответ сохранён; связь оборвалась, экран закрыли, место кончилось —
// второй раз за то же не платят, а удалённое не возвращается само. Экран и сервер ИИ — в Stubs.swift.

Task.detached { try? await Task.sleep(nanoseconds: 120_000_000_000); print("FAIL: paid work tests hung"); exit(1) }
var failures = 0
func check(_ ok: Bool, _ name: String) { if !ok { failures += 1; print("FAIL:", name) } }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("paidwork-\(UUID().uuidString)", isDirectory: true)
UserDataPaths.baseOverride = tmp.appendingPathComponent("Support", isDirectory: true)
UserDataPaths.documentsOverride = tmp.appendingPathComponent("Documents", isDirectory: true)
PaidArchive.rootOverride = tmp.appendingPathComponent("Archive", isDirectory: true)
DataLedger.fileOverride = tmp.appendingPathComponent("ledger.json")
DataLedger.reset()

/// Дождаться самого события, а не паузы: на загруженной машине фон идёт дольше. Не дождались — проверка после покажет сбой.
@MainActor func settle(_ timeout: Double = 15, until done: () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
}
/// Дать сделаться тому, чего быть не должно (воскрешение удалённого): ждать здесь нечего.
@MainActor func quiet() async { try? await Task.sleep(for: .milliseconds(150)) }

/// «Кончилось место»: на месте папки вида лежит файл, и в неё ничего не записать.
struct NoSpace {
    let folder: URL
    init(_ kind: SavedResultKind) {
        folder = UserDataPaths.base.appendingPathComponent("SavedResults/" + kind.rawValue)
        try? fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(at: folder, to: folder.appendingPathExtension("aside"))
        _ = fm.createFile(atPath: folder.path, contents: Data())
    }
    /// Место освободили и вернулись в приложение.
    @MainActor func free() {
        try? fm.removeItem(at: folder)
        try? fm.moveItem(at: folder.appendingPathExtension("aside"), to: folder)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }
}

@MainActor func saved(_ id: UUID?) -> PhotoCountRecord? { id.flatMap { SavedResults.load(PhotoCountRecord.self, $0) } }
@MainActor func hasPhoto(_ part: CountPart, _ record: UUID?) -> Bool {
    record.map { fm.fileExists(atPath: SavedResults.file(CountPart.photoName(part.id), .count, $0).path) } ?? false
}
@MainActor func counting(_ server: FakeServer, _ store: AppStore) async {
    // Первый снимок: одно списание, метки и снимок на диске, материал узнал ИИ.
    let session = CountSession()
    session.add(UIImage("3 трубы"), store: store)
    await settle { session.countingCount == 0 && hasPhoto(session.parts[0], session.recordID) }
    let id = session.recordID
    check(session.total == 3 && server.paid.count == 1, "count: one photo, one charge")
    check(saved(id)?.total == 3 && saved(id)?.detectedName == "Трубы" && saved(id)?.countMaterial == .pipe, "count: the answer is on disk")
    check(hasPhoto(session.parts[0], id), "count: the photo is on disk")

    // Связь оборвалась уже после списания: «Посчитать оставшиеся» получает тот же ответ бесплатно.
    server.line = .breaksAfter
    session.add(UIImage("5 труб"), store: store)
    await settle { session.countingCount == 0 }
    check(server.paid.count == 2 && session.waiting.count == 1 && saved(id)?.waiting == 1, "count: broken connection leaves the photo waiting")
    server.line = .works
    session.countWaiting(store: store)
    await settle { session.countingCount == 0 }
    check(server.paid.count == 2 && session.total == 8 && saved(id)?.total == 8, "count: the repeat after a break is free")

    // «Заново» — новый платный счёт; прежние метки, поправленные руками, — за «Отменить».
    session.selectedID = session.parts[0].id
    session.tap(at: CGPoint(x: 0.9, y: 0.9))
    check(session.parts[0].points.count == 4, "count: a tap adds a mark")
    session.retry(session.parts[0].id, store: store)
    await settle { session.countingCount == 0 }
    check(server.paid.count == 3 && session.parts[0].points.count == 3, "count: a recount is a new paid request")
    session.undo()
    check(session.parts[0].points.count == 4, "count: the marks before the recount come back")

    // «Заново» без связи: метки на месте и на экране, и на диске, а следующая попытка — с тем же ключом.
    server.line = .breaksAfter
    session.retry(session.parts[0].id, store: store)
    await settle { session.countingCount == 0 }
    check(server.paid.count == 4 && session.parts[0].points.count == 4 && !session.parts[0].note.isEmpty, "count: a failed recount keeps the marks")
    await settle { saved(id)?.parts.first?.count == 4 }
    check(saved(id)?.parts.first?.asked == true && saved(id)?.parts.first?.note == "видно не всё", "count: the error text never replaces the AI note on disk")
    server.line = .works
    session.retry(session.parts[0].id, store: store)
    await settle { session.countingCount == 0 }
    check(server.paid.count == 4 && session.parts[0].points.count == 3 && saved(id)?.parts.first?.asked == false, "count: the failed recount is not charged twice")

    // Не хватило кредитов — «Пополнить», а не «Повторить».
    server.line = .noCredits
    session.add(UIImage("2 трубы"), store: store)
    await settle { session.countingCount == 0 }
    check(session.needsTopUp && server.paid.count == 4, "count: no credits — top up")
    // Попросили считать другое — прежний ключ не подходит.
    server.line = .works
    let third = session.parts[2].id, oldRun = session.parts[2].run
    session.autoDetect = false
    session.material = .board
    session.retry(third, store: store)
    await settle { session.countingCount == 0 }
    check(session.parts[2].run == oldRun + 1 && !session.needsTopUp && server.asked.last?.contains("досок") == true, "count: another object — another request")

    // Ответ пришёл, но не читается: повтор с тем же ключом вернул бы его же — следующий запрос новый.
    let before = server.paid.count
    session.add(UIImage("каша"), store: store)
    await settle { session.countingCount == 0 }
    let mush = session.parts[3]
    check(mush.status == .failed("Неожиданный ответ") && server.paid.count == before + 1, "count: an unreadable answer is said in words")
    session.retry(mush.id, store: store)
    await settle { session.countingCount == 0 }
    check(session.parts[3].run == mush.run + 1 && server.paid.count == before + 2, "count: an unreadable answer is not asked for again with the same key")
    session.remove(mush.id)

    // Тот же счёт открыли из списка, пока он на экране, — это та же сессия, а не вторая со старыми метками.
    check(id.flatMap(CountSession.open) === session, "count: an open count opens as the same session")
}

@MainActor func countingWithoutScreen(_ server: FakeServer, _ store: AppStore) async {
    // Экран закрыли, пока ИИ считает: ответ ложится в запись; открыли снова — он уже там.
    server.holds = true
    var closed: CountSession? = CountSession()
    closed?.add(UIImage("6 труб"), store: store)
    let id = closed?.recordID
    await settle { server.isHolding }
    closed = nil
    await settle { saved(id) != nil }
    check(saved(id)?.waiting == 1, "closed screen: the photo waits on disk")
    server.release()
    await settle { saved(id)?.total == 6 }
    check(saved(id)?.total == 6 && saved(id)?.waiting == 0, "closed screen: the answer is saved")
    let opened = id.flatMap(CountSession.open)
    check(opened?.total == 6 && opened?.waiting.isEmpty == true && opened?.parts.first?.lost == false, "closed screen: opens with the marks and the photo")

    // «Новый счёт» посреди счёта: ответ — в прежнюю запись, на новом экране пусто. «Отменить» возвращает и то, что досчиталось.
    let session = CountSession(), paid = server.paid.count
    server.holds = false
    session.add(UIImage("2 трубы"), store: store)
    await settle { session.countingCount == 0 }
    server.holds = true
    session.add(UIImage("4 трубы"), store: store)
    await settle { server.isHolding }
    let first = session.recordID, before = session.parts
    session.reset()
    check(session.parts.isEmpty && session.recordID == nil, "new count: empty")
    server.release()
    await settle { saved(first)?.total == 6 }
    check(saved(first)?.total == 6 && session.parts.isEmpty, "new count: the late answer goes to its own record")
    // «Отменить» возвращает только снимок с ответом, как это делает экран: второй добирается с диска сам.
    session.parts = before.filter { $0.status == .done }
    await settle { session.parts.count == 2 }
    check(session.recordID == first && session.total == 6 && session.countingCount == 0, "new count, undone: the same record with everything counted")
    check(server.paid.count == paid + 2, "new count: nothing is charged twice")

    // Удалили последний снимок — оплаченное в «Оплаченных»; «Отменить» возвращает запись и убирает её оттуда.
    server.holds = false
    let single = CountSession()
    single.add(UIImage("7 труб"), store: store)
    await settle { single.countingCount == 0 && hasPhoto(single.parts[0], single.recordID) }
    guard let gone = single.recordID else { return check(false, "last photo: has a record") }
    let kept = single.parts, archive = PaidArchive.list().count
    single.remove(kept[0].id)
    check(saved(gone) == nil && PaidArchive.list().count == archive + 1, "last photo removed: the paid count is in the archive")
    single.parts = kept
    await settle { saved(gone)?.total == 7 && hasPhoto(kept[0], gone) }
    check(single.recordID == gone && saved(gone)?.total == 7 && hasPhoto(kept[0], gone), "last photo, undone: the record and the photo are back")
    check(PaidArchive.list().count == archive, "last photo, undone: no copy in the archive")

    // Счёт удалили из списка, пока ИИ считает: ответ его не воскрешает, а новый снимок начинает новую запись.
    server.holds = true
    let removed = CountSession()
    removed.add(UIImage("8 труб"), store: store)
    await settle { server.isHolding }
    guard let dead = removed.recordID else { return check(false, "deleted count: has a record") }
    CountSession.delete(dead)
    server.release()
    await quiet()
    check(saved(dead) == nil && !SavedResults.exists(.count, dead), "deleted while counting: does not come back")
    server.holds = false
    removed.add(UIImage("1 труба"), store: store)
    await settle { removed.countingCount == 0 }
    check(removed.recordID != dead && saved(removed.recordID) != nil && saved(dead) == nil, "deleted count: the next photo starts a new record")

    // Место кончилось: счёт на экране и помечен; вернулись, освободив место, — записался вместе со снимком.
    let full = NoSpace(.count)
    let stuck = CountSession()
    stuck.add(UIImage("9 труб"), store: store)
    await settle { stuck.countingCount == 0 }
    check(stuck.saveFailed && stuck.total == 9 && saved(stuck.recordID) == nil, "no space: the count stays on screen")
    full.free()
    await settle { saved(stuck.recordID)?.total == 9 && hasPhoto(stuck.parts[0], stuck.recordID) }
    check(!stuck.saveFailed && saved(stuck.recordID)?.total == 9 && hasPhoto(stuck.parts[0], stuck.recordID), "no space, freed: saved with the photo")

    // Снимок стёрся: метки на месте, считать заново нечего — платного запроса нет.
    guard let id = stuck.recordID, var bare = saved(id) else { return check(false, "lost photo: has a record") }
    bare.id = UUID()
    SavedResults.save(bare)
    let asked = server.asked.count, reopened = CountSession.open(bare.id)
    check(reopened?.total == 9 && reopened?.parts.first?.lost == true, "lost photo: the marks open")
    if let part = reopened?.parts.first { reopened?.retry(part.id, store: store) }
    await quiet()
    check(server.asked.count == asked && reopened?.total == 9, "lost photo: a grey sheet is never sent to the AI")
}

@MainActor func quotes(_ server: FakeServer, _ store: AppStore) async {
    let checks = QuoteChecks.shared, pages = [UIImage("смета, лист 1"), UIImage("смета, лист 2")]
    func idle(_ id: UUID) -> Bool { checks.stages[id] == nil }

    // Обычная проверка: чтение и цены — два списания; второе касание «Проверить» ничего не начинает.
    var paid = server.paid.count
    async let one = checks.start(pages, object: nil, city: "Сочи", store: store)
    async let two = checks.start(pages, object: nil, city: "Сочи", store: store)
    let ids = await [one, two].compactMap { $0 }
    check(ids.count == 1, "quote: a double tap starts one check")
    guard let id = ids.first else { return }
    await settle { idle(id) && checks.record(id)?.isDraft == false }
    check(server.paid.count == paid + 2 && checks.record(id)?.outcome != .unchecked, "quote: reading and prices, two charges")
    check(SavedResults.isSaved(.quote, id) && checks.failures[id] == nil, "quote: saved")

    // Обрыв после списания на чтении: «Продолжить» дочитывает бесплатно и сразу сверяет цены.
    paid = server.paid.count
    server.line = .breaksAfter
    guard let broken = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: starts") }
    await settle { idle(broken) }
    check(checks.record(broken)?.isDraft == true && checks.failures[broken] != nil && server.paid.count == paid + 1, "quote: a broken reading is a draft with pages")
    server.line = .works
    checks.resume(broken, city: "Сочи", store: store)
    await settle { idle(broken) && checks.record(broken)?.isDraft == false }
    check(server.paid.count == paid + 2 && checks.failures[broken] == nil, "quote: resume pays only for prices")

    // Без города: смету прочитали и сохранили, цены ждут; город выбрали — ищем.
    guard let nowhere = await checks.start(pages, object: nil, city: nil, store: store) else { return check(false, "quote: starts without a city") }
    await settle { idle(nowhere) && checks.failures[nowhere] != nil }
    check(checks.record(nowhere)?.outcome == .unchecked && checks.failures[nowhere] == .noCity, "quote: no city — read, not compared")
    checks.resume(nowhere, city: "Омск", store: store)
    await settle { idle(nowhere) && checks.record(nowhere)?.outcome != .unchecked }
    check(checks.record(nowhere)?.outcome != .unchecked && checks.failures[nowhere] == nil, "quote: city chosen — compared")

    // Длинная смета: сверяется по 40, самые дорогие первыми; остальное — следующим запросом.
    let usual = server.quote
    let lines = (1...45).map { "{\"name\":\"Работа \($0)\",\"kind\":\"work\",\"unit\":\"м²\",\"quantity\":1,\"price\":\($0 * 100)}" }
    server.quote = "{\"lines\":[" + lines.joined(separator: ",") + "],\"possiblyMissing\":[]}"
    guard let long = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: a long one starts") }
    await settle { idle(long) && checks.record(long)?.outcome != .unchecked }
    check(server.asked.last == "prices 40" && checks.record(long)?.progress != nil, "long quote: 40 at once, the rest marked")
    checks.searchNext(long, city: "Сочи", store: store)
    await settle { idle(long) }
    check(server.asked.last == "prices 5" && checks.record(long)?.nextBatch(city: "Сочи").isEmpty == true, "long quote: the rest with the next request")
    server.quote = usual

    // Удалили, пока читается: не воскресает и об ошибке не сообщает.
    server.holds = true
    guard let dead = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: starts to be deleted") }
    await settle { server.isHolding }
    let told = HelperCenter.shared.told
    checks.delete(dead)
    server.holds = false
    server.release()
    await settle { idle(dead) }
    await quiet()
    check(checks.record(dead) == nil && !SavedResults.exists(.quote, dead) && HelperCenter.shared.told == told, "deleted while reading: stays deleted, no message")

    // Строк не нашли (прежний сервер списал): страницы остаются, просим другие фото, о возврате молчим; повтор — новым ключом.
    server.quote = #"{"lines":[],"possiblyMissing":[]}"#
    guard let empty = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: an unreadable one starts") }
    await settle { idle(empty) && checks.failures[empty] != nil }
    check(checks.record(empty)?.pages.count == 2 && checks.failures[empty]?.needsNewPhotos == true && checks.failures[empty]?.text.contains("вернули") == false, "no lines: pages stay, asks for other photos")
    server.quote = usual
    paid = server.paid.count
    checks.resume(empty, city: nil, store: store)
    await settle { idle(empty) && checks.record(empty)?.isDraft == false }
    check(server.paid.count == paid + 1 && checks.record(empty)?.lines.count == 1, "no lines: another try is a new request")

    // Новый сервер вернул кредиты — так и пишем. Новые страницы заменяют те, что не прочитались.
    server.line = .empty
    paid = server.paid.count
    guard let back = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: a refunded one starts") }
    await settle { idle(back) && checks.failures[back] != nil }
    check(checks.failures[back]?.text.hasSuffix("Кредиты вернули.") == true && server.paid.count == paid && checks.record(back)?.isDraft == true, "refunded: says so, nothing is charged")
    server.line = .works
    guard let better = await checks.start(pages, object: nil, city: "Сочи", store: store, instead: back) else { return check(false, "quote: other photos start") }
    await settle { idle(better) && checks.record(better)?.isDraft == false }
    check(checks.record(back) == nil && !SavedResults.exists(.quote, back) && checks.failures[back] == nil && checks.record(better) != nil, "other photos replace the unread ones")
    _ = await checks.start(pages, object: nil, city: "Сочи", store: store, instead: better)
    await settle { checks.stages.isEmpty }
    check(checks.record(better) != nil, "a check that was read is never replaced")

    // Страницы не поместились: ни записи, ни списания.
    paid = server.paid.count
    let full = NoSpace(.quote)
    let refused = await checks.start(pages, object: nil, city: "Сочи", store: store)
    check(refused.flatMap { checks.failures[$0] } == .noSpaceForPhotos && refused.flatMap(checks.record) == nil, "no space for pages: says so, no record")
    full.free()
    await quiet()
    check(server.paid.count == paid, "no space for pages: nothing is charged")
    // Папку «уносил» сам тест: приложению — перечитать её.
    NotificationCenter.default.post(name: SavedResults.changed, object: nil)
    await settle { checks.record(id) != nil }

    // Место кончилось к ответу: проверка остаётся на экране, и обрыв связи её не теряет; освободили — записалась.
    server.quote = "{\"lines\":[" + lines.joined(separator: ",") + "],\"possiblyMissing\":[]}"
    server.holds = true
    guard let late = await checks.start(pages, object: nil, city: "Сочи", store: store) else { return check(false, "quote: starts before the space ends") }
    await settle { server.isHolding }
    let blocked = SavedResults.file(SavedResultKind.resultFile, .quote, late)
    try? fm.createDirectory(at: blocked, withIntermediateDirectories: true)
    server.holds = false
    server.release()
    await settle { idle(late) && checks.record(late)?.outcome != .unchecked }
    check(checks.failures[late] == .noSpace && checks.record(late)?.isDraft == false, "space ended before the answer: the check is on screen and says so")
    server.line = .breaksAfter
    checks.searchNext(late, city: "Сочи", store: store)
    await settle { idle(late) }
    await quiet()
    check(checks.record(late)?.isDraft == false, "space ended, then the connection: still on screen")
    server.line = .works
    try? fm.removeItem(at: blocked)
    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    await settle { SavedResults.isSaved(.quote, late) }
    check(SavedResults.load(QuoteCheckRecord.self, late)?.isDraft == false && checks.failures[late] == nil, "space freed: saved")
    paid = server.paid.count
    checks.searchNext(late, city: "Сочи", store: store)
    await settle { idle(late) }
    check(server.paid.count == paid && checks.record(late)?.nextBatch(city: "Сочи").isEmpty == true, "space freed: the broken request is not charged twice")
    server.quote = usual
}

@MainActor func prices(_ server: FakeServer, _ store: AppStore) async {
    let prices = MaterialPrices.shared, room = FloorPlan(id: UUID(), name: "Кухня")
    store.plans = [room]
    func list(_ tile: Double, extra: Bool = false) -> [MaterialGroup] {
        [MaterialGroup(title: "Пол", lines: [MaterialLine(name: "Плитка", quantity: tile, unit: "м²"), MaterialLine(name: "Клей", quantity: 5, unit: "кг")]
            + (extra ? [MaterialLine(name: "Затирка", quantity: 2, unit: "кг")] : []))]
    }
    let paid = server.paid.count
    prices.search(room, list(10), city: nil, store: store)
    check(prices.failures[room.id] == .noCity && server.paid.count == paid, "prices: no city — no charge")
    prices.search(room, list(10), city: "Сочи", store: store)
    prices.search(room, list(10), city: "Сочи", store: store)
    await settle { prices.searching[room.id] == nil }
    check(server.paid.count == paid + 1 && prices.failures[room.id] == nil, "prices: a double tap is one charge")
    check(prices.fit(room.id, list(10))?.missing.isEmpty == true && SavedResults.isSaved(.prices, room.id), "prices: saved for the room")
    let ten = prices.fit(room.id, list(10))?.total ?? 0, twenty = prices.fit(room.id, list(20))?.total ?? 0
    check(ten == 1500 && twenty == 2500, "prices: another area is recalculated free (\(ten), \(twenty))")
    prices.search(room, list(20), city: "Сочи", store: store)
    await quiet()
    check(server.paid.count == paid + 1, "prices: nothing new — no request")
    prices.search(room, list(20, extra: true), city: "Сочи", store: store)
    await settle { prices.searching[room.id] == nil }
    check(server.paid.count == paid + 2 && server.asked.last == "prices 1", "prices: only the new material is searched")

    // Комнату удалили, пока искали: цены — в «Оплаченных», а не у несуществующей комнаты.
    let gone = FloorPlan(id: UUID(), name: "Кладовая"), archive = PaidArchive.list().count
    store.plans = [room, gone]
    server.holds = true
    prices.search(gone, list(3), city: "Сочи", store: store)
    await settle { server.isHolding }
    store.plans = [room]
    server.holds = false
    server.release()
    await settle { prices.searching[gone.id] == nil }
    await quiet()
    check(prices.records[gone.id] == nil && !SavedResults.exists(.prices, gone.id) && PaidArchive.list().count == archive + 1, "prices: the room was deleted — to the archive")

    // Место кончилось: цены на экране, повторный поиск их не покупает; освободили — записались.
    let hall = FloorPlan(id: UUID(), name: "Холл")
    store.plans = [room, hall]
    let full = NoSpace(.prices)
    prices.search(hall, list(4), city: "Сочи", store: store)
    await settle { prices.searching[hall.id] == nil }
    check(prices.failures[hall.id] == .noSpace && prices.fit(hall.id, list(4))?.missing.isEmpty == true, "prices, no space: on screen")
    full.free()
    await settle { SavedResults.isSaved(.prices, hall.id) }
    check(SavedResults.isSaved(.prices, hall.id) && prices.failures[hall.id] == nil, "prices, no space freed: saved")
}

@MainActor func sizes(_ server: FakeServer, _ store: AppStore) async {
    let sizes = PhotoSizes.shared, photos = [UIImage("кухня 1"), UIImage("кухня 2"), UIImage("кухня 3"), UIImage("кухня 4")]
    var paid = server.paid.count
    server.line = .breaksAfter
    guard let id = await sizes.start(photos, object: nil) else { return check(false, "sizes: starts") }
    await settle { !sizes.reading.contains(id) }
    check(sizes.record(id)?.isDraft == true && sizes.record(id)?.photos.count == 3 && sizes.failures[id] != nil, "sizes: a broken request keeps three photos")
    server.line = .works
    sizes.read(id)
    await settle { !sizes.reading.contains(id) }
    check(server.paid.count == paid + 1 && sizes.record(id)?.length == "4,2" && sizes.record(id)?.name == "Кухня", "sizes: the repeat is free")
    sizes.edit(id) { $0.length = "4,5" }
    check(SavedResults.load(RoomSizesRecord.self, id)?.length == "4,5", "sizes: an edit is on disk")
    let archive = PaidArchive.list().count
    sizes.finish(id)
    check(sizes.record(id) == nil && !SavedResults.exists(.sizes, id) && PaidArchive.list().count == archive, "sizes: the room is created — no leftovers")
    guard let second = await sizes.start(photos, object: nil) else { return check(false, "sizes: starts again") }
    await settle { sizes.record(second)?.isDraft == false }
    sizes.delete(second)
    check(sizes.record(second) == nil && PaidArchive.list().count == archive + 1, "sizes: deleted — to the archive")

    // Из «Дизайна по фото»: вид и картинка «после» ждут вместе со снимками; не прочиталось — другие фото заменяют эти.
    server.line = .empty
    paid = server.paid.count
    let wish = RoomWish(style: "Лофт", wishes: "кирпич")
    guard let dressed = await sizes.start([photos[0]], object: nil, wish: wish, after: UIImage("после")) else { return check(false, "sizes: starts from a design") }
    await settle { !sizes.reading.contains(dressed) }
    let kept = sizes.record(dressed)
    check(kept?.wish == wish && kept?.photos == ["0.jpg"] && kept?.after.flatMap { SavedResults.image($0, .sizes, dressed) }?.text == "после", "sizes: the chosen look is kept")
    check(sizes.failures[dressed].map { $0.needsNewPhotos && $0.text.hasSuffix("Кредиты вернули.") } == true && server.paid.count == paid, "sizes: refunded — says so")
    server.line = .works
    guard let again = await sizes.start([photos[1]], object: nil, wish: wish, after: UIImage("после"), instead: dressed) else { return check(false, "sizes: other photos start") }
    await settle { sizes.record(again)?.isDraft == false }
    check(sizes.record(dressed) == nil && !SavedResults.exists(.sizes, dressed) && server.paid.count == paid + 1 && sizes.record(again)?.wish == wish, "sizes: other photos replace the unread ones")
}

/// Ответ пришёл без экрана (приложение закрывали): он ложится туда же, а открытому счёту — прямо в руки.
@MainActor func answersWithoutScreen(_ server: FakeServer, _ store: AppStore) async {
    server.line = .breaksBefore
    let session = CountSession()
    session.add(UIImage("5 труб"), store: store)
    await settle { session.countingCount == 0 }
    server.line = .works
    let record = session.record, key = record.requestKey(record.parts[0])
    let place = SavedResults.take(FakeServer.points("5 труб"), request: key, body: [:], store: store)
    check(place == FileEntry.id(.savedResult, SavedResultKind.count.key(record.id)) && session.total == 5, "late answer: straight into the open count")
    session.selectedID = session.parts[0].id
    session.tap(at: CGPoint(x: 0.9, y: 0.9))
    _ = SavedResults.take(FakeServer.points("5 труб"), request: key, body: [:], store: store)
    check(session.total == 6, "late answer twice: the edit by hand stays")
    check(SavedResults.take(Data("{}".utf8), request: "quote:" + UUID().uuidString, body: [:], store: store) == nil, "late answer: a deleted check does not come back")

    let gone = UUID(), archive = PaidArchive.list().count
    let body: [String: Any] = ["items": [["name": "Плитка", "kind": "material", "unit": "м²", "quantity": 1.0]]]
    let answer = Data(#"{"city":"Сочи","updatedAt":"","items":[{"name":"Плитка","kind":"material","unit":"м²","quantity":1,"typical":100}]}"#.utf8)
    check(SavedResults.take(answer, request: SavedResults.request(.prices, gone) + ":x", body: body, store: store) == nil
        && !SavedResults.exists(.prices, gone) && PaidArchive.list().count == archive + 1, "late prices of a deleted room: to the archive")
}

/// «Файл»: PDF — страницами, не больше предела; под паролем — ничего, иначе платный запрос ушёл бы с белыми листами.
@MainActor func files() {
    func file(_ name: String, _ text: String) -> URL {
        let url = tmp.appendingPathComponent(name)
        try? Data(text.utf8).write(to: url)
        return url
    }
    check(PageImages.read(file("a.pdf", "pdf:9"), limit: 4).map(\.text) == ["страница 1", "страница 2", "страница 3", "страница 4"], "file: the first pages of a PDF")
    check(PageImages.read(file("b.pdf", "pdf:замок"), limit: 4).isEmpty, "file: a locked PDF gives no white pages")
    check(PageImages.read(file("c.jpg", "снимок"), limit: 4).count == 1 && PageImages.read(tmp.appendingPathComponent("нет.jpg"), limit: 4).isEmpty, "file: a picture, a missing file")
}

@MainActor func run() async {
    let server = FakeServer.shared, store = AppStore()
    await counting(server, store)
    await countingWithoutScreen(server, store)
    await quotes(server, store)
    await prices(server, store)
    await sizes(server, store)
    await answersWithoutScreen(server, store)
    files()
}

await run()
try? fm.removeItem(at: tmp)
print(failures == 0 ? "Paid work tests: all passed" : "Paid work tests: \(failures) failed")
exit(failures == 0 ? 0 : 1)
