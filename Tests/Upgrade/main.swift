import Foundation

// Обновление поверх прежней сборки: всё, что записал её код, новая читает без потерь, переносит один раз и не стирает непрочитанного.
// records-282.json — каждый вид записи со всеми полями, phone-282.json — «телефон» с двумя объектами: папки приложения и настройки.
// Оба файла записаны кодом сборки 282 (как — Tests/Upgrade/sample.sh). Личных данных в них нет.

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func json(_ file: String) -> [String: Any] {
    let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(file)
    return (try? Data(contentsOf: url)).map(tree) as? [String: Any] ?? [:]
}
let fm = FileManager.default

// MARK: 1. Каждая запись прежней сборки: прочитали, записали — каждое поле на месте

let records = json("records-282.json")
var seen = Set<String>()
func reads<T: Codable>(_ name: String, _ type: T.Type, each: Bool = false) {
    seen.insert(name)
    guard let old = records[name] else { return check(false, "нет в образце: \(name)") }
    for record in each ? old as? [Any] ?? [] : [old] {
        do {
            let data = try JSONSerialization.data(withJSONObject: record, options: [.fragmentsAllowed])
            let gone = lost(record, tree(try JSONEncoder().encode(JSONDecoder().decode(type, from: data))))
            check(gone.isEmpty, "\(name): потеряно \(gone.count) — \(gone.prefix(8))")
        } catch { check(false, "\(name): не читается — \("\(error)".prefix(200))") }
    }
}
reads("Store/calculations", [SavedCalculation].self)
reads("Store/projectWorkspaces", [ProjectWorkspace].self)
reads("Store/passport", ObjectPassport.self)
reads("Store/lastInputs", [String: [String: String]].self)
reads("Store/priceBook", PriceBook.self)
reads("Store/userRegion", UserRegion.self)
reads("roomWorks", RoomWorks.self)
reads("acceptance", [AcceptanceCheck].self, each: true)
reads("engineering", EngineeringSettings.Saved.self)
reads("houseFromRooms", HouseAssemblyProgress.self)
reads("houseResult", HouseResult.self)
reads("twinObjects", [Int: TwinObjectState].self)
reads("twinObjects.added", [TwinSceneController.SavedObject].self)
reads("objectLinks", [ObjectLinks.Link].self)
reads("customWorkRates", [WorkRate].self)
reads("worksPriceOverrides", [String: WorkPriceOverride].self)
reads("proposal.history", [ProposalRecord].self)
reads("proposal.profile", ProposalProfile.self)
reads("drawings.export", DrawingExportSettings.self)
reads("houseParams", HouseParams.self)
reads("metalParams", MetalParams.self)
reads("aiConsent", AIConsentRecord.self)
reads("pendingCall", PendingCall.self)
reads("asBuiltTolerances", AsBuiltTolerances.self)
reads("objectSetting", ObjectSetting.self)
reads("doc-estimate-running", [DocEstimateCenter.Running].self)
reads("doc-estimate-pending", [DocEstimateCenter.PendingStart].self)
reads("doc-estimates/index", [SavedEstimate].self)
reads("doc-estimates/result", DocEstimateResult.self)
reads("doc-estimates/smeta", SmetaWorkspace.self)
reads("contacts", [CraftContact].self)
reads("shopping", ShoppingList.self, each: true)
reads("barcodes", ShoppingBarcodeMemory.self)
reads("sketch", PlanSketch.self)
reads("houseScan/state", HouseScanStore.State.self)
reads("parcel", CadastralParcel.self)
reads("ai-actions", [AIActionEntry].self)
reads("assistant-memory", AssistantMemoryStore.self)
reads("assistant-conversations", [AssistantConversation].self)
reads("paid", [PaidArchiveItem].self)
reads("ledger", [DataLedgerEntry].self, each: true)
reads("userMaterials", [UserMaterial].self)
reads("importedModel", ImportedModels.Meta.self)
reads("furniturePhoto", FurniturePhotos.Info.self)
reads("panorama", PanoramaItem.self)
reads("photoTour/meta", [PhotoTourStore.Meta].self)
reads("photoTour/info", PhotoTourStore.Info.self)
reads("cineWalk/keys", CineWalkPipeline.KeyFile.self)
reads("cineWalk/track", CineTrack.self)
reads("live360/meta", Live360Store.Meta.self)
reads("live360/v2-meta", Live360Store.V2Meta.self)
reads("live360/graph", CaptureGraph.self)
reads("photoDesign", PhotoDesignRecord.self)
reads("photoScan", PhotoScanItem.self)
reads("marketEstimate", MarketEstimate.self)
reads("houseDraft", HouseDraftStore.Meta.self)
reads("studioPurge", [StudioPendingPurge.Entry].self)
reads("roomModelShown", RoomScan3DStore.Shown.self)
reads("roomModel", RoomModelManifest.self)
check(Set(records.keys) == seen && seen.count == 59, "все виды записей проверены: \(Set(records.keys).symmetricDifference(seen))")
// Проверка самой проверки: пропавшее поле она видит.
check(lost(["a": ["b": 1, "c": [1, 2]]], ["a": ["b": 1, "c": [1]]]) == ["a.c: было 2, стало 1"], "потеря в списке замечена")
check(lost(["a": "x", "b": 2], ["b": 2]) == ["a: нет"], "пропавшее поле замечено")

// MARK: 2. То, что пишет эта сборка, она и читает: у новых полей есть и запись, и чтение

func keeps<T: Codable>(_ type: T.Type, _ given: [String: (Int) -> Any] = [:]) {
    do {
        for seed in [0, 7000] {
            let value = try Fill.make(type, seed: seed, cases: enumCases, given: given), first = try JSONEncoder().encode(value)
            let gone = lost(tree(first), tree(try JSONEncoder().encode(JSONDecoder().decode(type, from: first))))
            check(gone.isEmpty, "\(type): записали и не прочитали \(gone.prefix(8))")
        }
    } catch { check(false, "\(type): \("\(error)".prefix(200))") }
}
let angles: [String: (Int) -> Any] = ["leaves": { _ in 2 }, "rotation": { n in Double(n % 360) }]
keeps(ProjectWorkspace.self, angles); keeps(ShoppingList.self); keeps(SmetaWorkspace.self); keeps(DocEstimateResult.self); keeps(CraftContact.self)
keeps(HouseAssemblyProgress.self); keeps(CadastralParcel.self); keeps(PlanSketch.self, angles); keeps(ProposalRecord.self); keeps(UserMaterial.self)

// MARK: 3. «Телефон» прежней сборки

let root = fm.temporaryDirectory.appendingPathComponent("upgrade-\(UUID().uuidString)", isDirectory: true)
let support = root.appendingPathComponent("Support", isDirectory: true), documents = root.appendingPathComponent("Documents", isDirectory: true)
let settings = UserDefaults.standard, phone = json("phone-282.json")
let photos = support.appendingPathComponent("MarkaryanProjectPhotos", isDirectory: true)
func unpack() {
    try? fm.removeItem(at: root)
    for (path, content) in phone["files"] as? [String: Any] ?? [:] {
        let url = root.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = (content as? String).map { Data($0.utf8) } ?? (try? JSONSerialization.data(withJSONObject: content, options: [.fragmentsAllowed]))
        try? data?.write(to: url)
    }
    for key in settings.dictionaryRepresentation().keys { settings.removeObject(forKey: key) }
    for (key, value) in phone["defaults"] as? [String: Any] ?? [:] { settings.set(value, forKey: key) }
    for (key, value) in phone["data"] as? [String: Any] ?? [:] { settings.set(try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]), forKey: key) }
    StoreFiles.base = support
    UserDataPaths.baseOverride = support
    UserDataPaths.documentsOverride = documents
    SketchDraft.root = support.appendingPathComponent("PlanSketch", isDirectory: true)
    PaidArchive.rootOverride = support.appendingPathComponent("PaidArchive", isDirectory: true)
    DataLedger.fileOverride = support.appendingPathComponent("DataLedger.json")
}
func text(_ path: String) -> String? { (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }
func has(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }
func plain(_ value: ProjectWorkspace) -> Any { (try? JSONEncoder().encode(value)).map(tree) ?? NSNull() }

/// Запуск — теми же шагами, что `AppStore.load` и `begin`.
func launch(build: String) -> (objects: [ProjectWorkspace], active: UUID?) {
    StoreFiles.snapshot(build: build, domain: nil, documents: documents)
    var objects = SavedObjects.all()
    let active = SavedObjects.active(objects, saved: settings.string(forKey: "activeProjectID"))?.id
    var moved: [LocalAcceptance] = [], isChanged = false
    for index in objects.indices {
        let id = objects[index].id
        if objects[index].adoptSettings(limit: settings.double(forKey: "objectBudgetLimit." + id.uuidString), works: { plan in
            settings.data(forKey: "roomWorks." + plan.uuidString).flatMap { try? JSONDecoder().decode(RoomWorks.self, from: $0) }
        }) { isChanged = true }
        let local = LocalAcceptance(object: id == looseWorkID ? nil : id)
        if let local { local.move(into: &objects[index], photoFolder: photos); moved.append(local) }
        if objects[index].adoptAfterScans() || local != nil { isChanged = true }
    }
    if isChanged { check(StoreFiles.write(value: objects, key: SavedObjects.key), "перенесённое записано") }
    moved.forEach { $0.forget(photoFolder: photos) }
    return (objects, active)
}
let looseWorkID = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!

unpack()
let before = SavedObjects.all(), beforeFile = text("Support/Store/projectWorkspaces.json")
let first = launch(build: "297")
check(before.count == 3 && first.objects.map(\.id) == before.map(\.id), "объекты те же и в том же порядке")
check(first.active == before[1].id && first.objects[1].passport.name == "Дом у озера", "открыт тот же объект, что и в прошлый раз")
check(!FirstRun.shows(done: settings.bool(forKey: FirstRun.doneKey), used: true) && !FirstRun.shows(done: settings.bool(forKey: FirstRun.doneKey), used: false), "знакомство тому, кто его прошёл, не показываем")
check(!FirstRun.shows(done: false, used: !before.allSatisfy(\.isBlank)), "отметки нет, а объекты есть — тоже не показываем")
check(text("Support/Backups/before-297/Store/projectWorkspaces.json") == beforeFile, "копия данных прежней сборки сделана до переносов")
check(has("Support/Backups/before-297/Contacts/book.json") && has("Support/Backups/before-297/Documents/doc-estimates/index.json"), "и книг рядом")

let home = first.objects[0], old = before[0]
check(home.floorPlans.count == 3 && old.floorPlans.count == 4 && home.works?.scans.count == 1, "скан «Приёмка: Гостиная» — внутри своей комнаты, комнаты на месте")
check(home.floorPlans.flatMap(\.proposals).count == old.floorPlans.flatMap(\.proposals).count, "варианты дизайна на месте")
for (now, was) in zip(home.floorPlans, old.floorPlans.filter { !$0.name.hasPrefix("Приёмка") }) { check(!PlanChange.differs(now, was), "комната «\(was.name)» не изменилась") }
for plan in home.floorPlans + (home.works?.scans.compactMap(\.plan) ?? []) {
    if let file = plan.modelFilename { check(has("Support/MarkaryanRoomScans/" + file), "3D‑модель скана находится: \(plan.name)") }
    if let folder = plan.scan3D?.folder { check(has("Support/MarkaryanRoomScans/" + folder), "папка модели находится: \(plan.name)") }
    for show in plan.proposals.compactMap(\.presentation) {
        check(show.pictures.allSatisfy { has("Support/MarkaryanPresentations/\(show.folder)/\($0.file)") } && has("Support/MarkaryanPresentations/\(show.folder)/\(show.pdf)"), "картинки и PDF находятся: \(plan.name)")
    }
}
check(home.projectPhotos.count == old.projectPhotos.count + 1, "фото те же, к ним — снимок из «Приёмки»")
check(home.projectPhotos.allSatisfy { has("Support/MarkaryanProjectPhotos/" + $0.filename) }, "файл есть у каждого фото")
check(home.works?.checks.count == 2 && home.works?.checks.filter(\.isOpen).count == 1, "проверки «Приёмки» — в объекте")
check(home.tasks.count == 2 && home.works?.remarks.count == 3, "задача «Устранить: …» стала замечанием, остальные на месте")
let found = home.works?.remarks.first { $0.title.contains("Скол плитки") }
check(found?.assignee == "Сергей" && found?.due != nil && found?.detail.contains("Показать мастеру") == true, "мастер, срок и свои слова — в замечании")
check(home.works?.schedule.count == 2 && home.works?.reports.count == 1 && home.works?.acts.count == 2, "график, отчёт и акты на месте")
let act = home.works?.acts.first { $0.isSigned }
check(act?.signedByBoth == true && act?.ownerSignature == old.works?.acts[0].ownerSignature && act?.refused == false && act?.acceptsRoom == true, "подписанный акт — с обеими подписями и принят")
check(home.budgetItems == old.budgetItems && home.budgetActual == old.budgetActual, "статьи и потраченное те же")
check(home.paymentStages?.count == 2 && home.paymentStages.map { home.paymentPaid($0[0]) } == 120_000 && home.paymentStages.map { home.paymentPaid($0[1]) } == .some(nil), "аванс оплачен, второй этап — нет")
for item in home.budgetItems where item.actual > 0 {
    let sum = home.ledger.lines(item.id).reduce(0) { $0 + $1.record.amount }
    check(abs(sum - item.actual) < 0.01, "строки статьи «\(item.title)» складываются в прежнюю сумму: \(sum) и \(item.actual)")
}
check(home.money?.receipts.count == 2 && home.diary.count == 2 && home.checklistDone.count == 2 && home.team?.count == 2, "чеки, журнал, отметки и команда")
check(home.budgetLimit == 1_200_000 && first.objects[1].budgetLimit == 5_000_000, "«Мой бюджет»: свой не затёрт, из настроек перенесён")
check(first.objects[1].roomWorks?.count == 1 && home.roomWorks?.count == 1, "работы комнат")
check(first.objects[2].works?.checks.count == 1 && first.objects[2].works?.remarks.count == 1, "проверки «Без объекта» — в нём")
check(settings.data(forKey: "acceptance." + home.id.uuidString) == nil && !has("Support/Acceptance/\(found?.checkID?.uuidString ?? "").jpg"), "перенесённое со старого места убрано")

// Остальные книги — теми же функциями, которыми их читает приложение.
check(CraftBookCodec.decode((try? Data(contentsOf: support.appendingPathComponent("Contacts/book.json"))) ?? Data())?.count == 3, "мастера")
let shop = ShoppingListStore(directory: support.appendingPathComponent("Shopping", isDirectory: true))
check(shop.load(home.id.uuidString)?.items.count == 2 && !shop.loadMemory().entries.isEmpty, "закупка и штрихкоды")
let estimates = StoreFiles.list(SavedEstimate.self, at: documents.appendingPathComponent("doc-estimates/index.json"))
check(estimates.map(\.id) == ["job-1", "job-2"] && estimates[0].total == 812_400, "сметы")
for item in estimates {
    check(StoreFiles.value(DocEstimateResult.self, at: documents.appendingPathComponent("doc-estimates/\(item.id).json")) != nil, "смета открывается: \(item.id)")
    let edits = SmetaWorkspaceStore.load(id: item.id, folder: SmetaWorkspaceStore.folder(documents: documents))
    check(!edits.overrides.isEmpty && !edits.deliveries.isEmpty && !edits.changesEstimate, "настройки сметы: \(item.id)")
}
check(PaidArchive.list().count == 3 && StoreFiles.list(UserMaterial.self, at: support.appendingPathComponent("UserMaterials/materials.json")).count == 2, "оплаченное и свои материалы")
check(DataLedger.entries().count == 2 && DataLedger.isHidden(.houseScan, key: "h-9"), "журнал «чей результат»")
check(StoreFiles.list(AssistantConversation.self, at: support.appendingPathComponent("assistant-conversations.json")).count == 4, "разговоры с помощником")
check(AIActionJournal.decode((try? Data(contentsOf: support.appendingPathComponent("ai-actions.json"))) ?? Data(), now: Date(timeIntervalSinceReferenceDate: 819_600_000)).entries.count == 3, "журнал действий ИИ")
check(StoreFiles.list(ObjectLinks.Link.self, defaultsKey: "objectLinks.v1").count == 1 && StoreFiles.list(ProposalRecord.self, defaultsKey: "proposal.history.v1").count == 2, "привязки и выданные предложения")
check(WorkPriceOverrides.all["tile.floor"]?.labor == 1800 && WorksPriceBook.customRates.count == 1, "свои цены и свои работы")
let sketch = SketchDraft.load(before[1].id)
check(sketch != nil && sketch?.underlay.flatMap { SketchDraft.underlayURL($0, object: before[1].id) }.map { fm.fileExists(atPath: $0.path) } == true, "рисунок плана и его подложка — в открытом объекте")

// Второй запуск: ничего не удвоилось, копия второй раз не делается.
let second = launch(build: "297"), saved = first.objects.map(plain)
check(second.active == first.active && second.objects.count == 3, "второй запуск: те же объекты")
for (index, object) in second.objects.enumerated() where index < saved.count {
    let gone = lost(saved[index], plain(object)), extra = lost(plain(object), saved[index])
    check(gone.isEmpty && extra.isEmpty, "второй запуск, «\(object.passport.name)»: \((gone + extra).prefix(6))")
}
check((try? fm.contentsOfDirectory(atPath: support.appendingPathComponent("Backups").path))?.count == 1, "лишних копий нет")
check(StoreFiles.keptNow.isEmpty, "сообщать о непрочитанном не о чем: \(StoreFiles.keptNow)")
_ = launch(build: "298"); _ = launch(build: "299")
check((try? fm.contentsOfDirectory(atPath: support.appendingPathComponent("Backups").path))?.sorted() == ["before-298", "before-299"], "остаются две последние копии")

// MARK: 4. Не прочиталось — не затёрли

unpack()
let store = support.appendingPathComponent("Store/projectWorkspaces.json"), whole = try Data(contentsOf: store)
/// Файл есть, а читать его нельзя: iPhone ещё не разблокировали. Здесь — папка на месте файла.
func shut() { try? fm.removeItem(at: store); try? fm.createDirectory(at: store, withIntermediateDirectories: true); try? whole.write(to: store.appendingPathComponent("внутри")) }
shut()
check(SavedObjects.all().isEmpty && StoreFiles.isClosed(SavedObjects.key), "закрытый файл — не то же, что пустой")
check(!StoreFiles.write(value: [ProjectWorkspace()], key: SavedObjects.key), "поверх закрытого не пишем")
check(settings.data(forKey: SavedObjects.key) == nil && fm.fileExists(atPath: store.appendingPathComponent("внутри").path), "и в настройки пустое не кладём")
try? fm.removeItem(at: store); try? whole.write(to: store)
check(!StoreFiles.write(value: [ProjectWorkspace()], key: SavedObjects.key), "файл открылся, но в памяти ещё пусто — всё равно не пишем")
check(SavedObjects.all().count == 3 && !StoreFiles.hasClosed && StoreFiles.write(value: SavedObjects.all(), key: SavedObjects.key), "прочитали — снова можно писать")
shut(); _ = SavedObjects.all(); StoreFiles.setClosedAside()
check(!fm.fileExists(atPath: store.path) && StoreFiles.write(value: [ProjectWorkspace()], key: SavedObjects.key), "испорченный насовсем отложен, работать можно")
check((try? fm.contentsOfDirectory(atPath: support.appendingPathComponent("Backups").path))?.contains { $0.hasPrefix("projectWorkspaces-unread-") } == true, "отложенное лежит рядом")

// Журналы «чей результат» и действий ИИ держат своё в памяти: пока файл закрыт, пустое не запоминаем и поверх не пишем.
unpack()
func closing(_ path: String, _ body: () -> Void) {
    let url = root.appendingPathComponent(path), data = try? Data(contentsOf: url)
    try? fm.removeItem(at: url); try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    body()
    try? fm.removeItem(at: url); try? data?.write(to: url)
}
let clock = Date(timeIntervalSinceReferenceDate: 819_600_000), log = AIActionLog(file: support.appendingPathComponent("ai-actions.json"), now: { clock })
DataLedger.reset()
closing("Support/DataLedger.json") { DataLedger.record(.walk, key: "ночью", project: before[0].id) }
closing("Support/ai-actions.json") { log.record(source: .auto, tool: "ночью", title: "Ночью"); log.flush() }
DataLedger.record(.walk, key: "walk-2", project: before[0].id)
log.record(source: .auto, tool: "утром", title: "Утром"); log.flush()
check(DataLedger.entries().count == 3 && DataLedger.isHidden(.houseScan, key: "h-9"), "журнал «чей результат» прежний, новая запись добавлена")
check(log.entries.count == 4 && AIActionJournal.decode((try? Data(contentsOf: log.fileURL)) ?? Data(), now: clock).entries.count == 4, "журнал действий прежний, новая запись добавлена")

/// Записать испорченный файл, прочитать, сохранить прочитанное и посмотреть, лежит ли исходный в копиях.
func spoiled(_ data: Data, _ name: String, count: Int) {
    unpack()
    try? data.write(to: store)
    let objects = SavedObjects.all()
    check(objects.count == count, "\(name): прочиталось \(objects.count) из \(count)")
    _ = StoreFiles.write(value: objects, key: SavedObjects.key)
    let copies = (try? fm.contentsOfDirectory(at: support.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)) ?? []
    check(copies.contains { (try? Data(contentsOf: $0)) == data }, "\(name): исходный файл отложен до первой записи")
    check(StoreFiles.keptNow.contains(SavedObjects.key), "\(name): человеку есть что сказать")
}
spoiled(Data(whole.prefix(whole.count / 2)), "оборванный файл", count: 0)
var spoil = tree(whole) as! [[String: Any]]
func broken(_ change: (inout [[String: Any]]) -> Void) -> Data { var next = spoil; change(&next); return try! JSONSerialization.data(withJSONObject: next) }
spoiled(broken { $0[1]["id"] = "не номер" }, "один объект без номера", count: 2)
spoiled(broken { var rooms = $0[0]["floorPlans"] as! [[String: Any]]; rooms[0]["segments"] = "?"; rooms[0]["name"] = 5; $0[0]["floorPlans"] = rooms }, "испорченная комната", count: 3)
spoiled(broken { var works = $0[0]["works"] as! [String: Any]; works["remarks"] = ["строка вместо замечания"]; $0[0]["works"] = works }, "испорченное замечание", count: 3)
spoiled(broken { $0[0]["money"] = ["чеки"] }, "испорченные «Деньги»", count: 3)
spoiled(broken { var tasks = $0[0]["tasks"] as! [[String: Any]]; tasks[0]["id"] = NSNull(); $0[0]["tasks"] = tasks }, "задача без номера", count: 3)

// Дата словом, число строкой, номер в другом виде и незнакомые значения — запись остаётся, с тем, что прочиталось.
unpack()
try broken { objects in
    var tasks = objects[0]["tasks"] as! [[String: Any]]
    tasks[0]["dueDate"] = "2026-12-24T10:00:00Z"; tasks[0]["status"] = "postponed"; tasks[1]["createdAt"] = "вчера"
    objects[0]["tasks"] = tasks
    var passport = objects[0]["passport"] as! [String: Any]
    passport["kind"] = "yacht"; passport["floor"] = "седьмой"; objects[0]["passport"] = passport
    objects[0]["id"] = (objects[0]["id"] as! String).lowercased(); objects[0]["budgetLimit"] = "много"; objects[0]["новое поле"] = [1, 2]
}.write(to: store)
let odd = SavedObjects.all()
check(odd.count == 3 && odd[0].tasks.count == 3 && odd[0].tasks[0].title == "Купить клей" && odd[0].tasks[0].status == .planned, "незнакомый статус и чужой вид даты — задача на месте")
check(odd[0].passport.name == "Квартира на Лесной" && odd[0].passport.floor == nil && odd[0].id == before[0].id && odd[0].floorPlans.count == 4, "незнакомый тип объекта и этаж словом — объект на месте")

// Прошлая запись в файл не удалась: копия в настройках новее. Но пустая копия данные не прячет.
unpack()
var newer = SavedObjects.all(); newer[0].passport.name = "Новее"
settings.set(StoreFiles.encode(newer), forKey: SavedObjects.key)
check(SavedObjects.all().first?.passport.name == "Новее", "копия в настройках новее файла")
check(StoreFiles.write(value: newer, key: SavedObjects.key) && settings.object(forKey: SavedObjects.key) == nil, "записали в файл — копия больше не нужна")
settings.set(StoreFiles.encode([ProjectWorkspace()]), forKey: SavedObjects.key)
check(SavedObjects.all().count == 3, "пустая копия в настройках не заслоняет данные в файле")
settings.removeObject(forKey: SavedObjects.key)

// Число, которого не бывает, не останавливает сохранение остального.
newer[0].budgetItems[0].planned = .nan; newer[0].floorPlans[0].ceilingHeight = .infinity
check((try? JSONEncoder().encode(newer)) == nil && StoreFiles.write(value: newer, key: SavedObjects.key), "запись с невозможным числом сохранилась")
let healed = SavedObjects.all()
check(healed.count == 3 && healed[0].budgetItems[0].planned == 0 && healed[0].floorPlans.count == 4 && healed[0].tasks.count == 3, "вместо него ноль, остальное на месте")

// Списки других разделов: одна испорченная строка не уносит остальные, исходный файл отложен.
let index = documents.appendingPathComponent("doc-estimates/index.json")
var rows = tree(try Data(contentsOf: index)) as! [Any]; rows.append(["id": 5])
try JSONSerialization.data(withJSONObject: rows).write(to: index)
check(StoreFiles.list(SavedEstimate.self, at: index).count == 2, "сметы: две из трёх строк целы")
check((try? fm.contentsOfDirectory(atPath: support.appendingPathComponent("Backups").path))?.contains { $0.hasPrefix("index-") } == true, "список смет отложен")
settings.set(Data("[{}, 1]".utf8), forKey: "objectLinks.v1")
check(StoreFiles.list(ObjectLinks.Link.self, defaultsKey: "objectLinks.v1").isEmpty && (try? fm.contentsOfDirectory(atPath: support.appendingPathComponent("Backups").path))?.contains { $0.hasPrefix("objectLinks.v1-") } == true, "настройки — тоже")

// MARK: 5. Общий объект: у одного прежняя сборка, у другого эта

/// Что прежняя сборка знает об объекте — поля её образца. Остальное она читает мимо и отправляет объект уже без него.
/// Ключи «1» и «2» — словарь: у людей там свои ключи (отметки правок, работы комнат), их она хранит все.
indirect enum Known {
    case value, map(Known), list(Known), fields([String: Known])
    init(_ samples: [Any]) {
        let maps = samples.compactMap { $0 as? [String: Any] }, lists = samples.compactMap { $0 as? [Any] }
        if !lists.isEmpty { self = .list(Known(lists.flatMap { $0 })) } else if maps.isEmpty { self = .value } else if maps.allSatisfy({ Set($0.keys).isSubset(of: ["1", "2"]) }) {
            self = .map(Known(maps.flatMap(\.values)))
        } else {
            self = .fields(Dictionary(grouping: maps.flatMap { $0 }, by: \.key).mapValues { Known($0.map(\.value)) })
        }
    }
    func keep(_ value: Any) -> Any {
        switch self {
        case .value: return value
        case .map(let known): return (value as? [String: Any])?.mapValues(known.keep) ?? value
        case .list(let known): return (value as? [Any])?.map(known.keep) ?? value
        case .fields(let known):
            guard let map = value as? [String: Any] else { return value }
            return Dictionary(uniqueKeysWithValues: map.compactMap { key, item in known[key].map { (key, $0.keep(item)) } })
        }
    }
}
let oldKnows = Known(records["Store/projectWorkspaces"] as? [Any] ?? [])
let early = Date(timeIntervalSinceReferenceDate: 820_000_000), later = early.addingTimeInterval(3600), now = early.addingTimeInterval(7200)

/// Телефон с прежней сборкой: получил объект, человек поправил, приложение поставило свою отметку и отправило.
func oldPhone(_ object: ProjectWorkspace, _ key: String = "", _ edit: (inout ProjectWorkspace) -> Void = { _ in }) -> ProjectWorkspace {
    func pass(_ value: ProjectWorkspace) -> ProjectWorkspace {
        try! JSONDecoder().decode(ProjectWorkspace.self, from: JSONSerialization.data(withJSONObject: oldKnows.keep(plain(value))))
    }
    var sent = object
    sent.stampSpends()
    var mine = pass(sent)
    edit(&mine)
    if !key.isEmpty { mine.touch(key, at: later) }
    return pass(mine)
}
/// Чего не стало после слияния — без служебных отметок.
func missing(_ before: ProjectWorkspace, _ after: ProjectWorkspace) -> [String] {
    func body(_ value: ProjectWorkspace) -> [String: Any] { (plain(value) as! [String: Any]).filter { !["stamps", "deletedIDs"].contains($0.key) } }
    return lost(body(before), body(after))
}
/// Объект, где заполнено всё, что умеет эта сборка, а записи ссылаются друг на друга, как в жизни.
func sharedObject() throws -> ProjectWorkspace {
    var object = try Fill.make(ProjectWorkspace.self, seed: 100, cases: enumCases, given: angles)
    (object.stamps, object.deletedIDs) = (nil, nil)
    object.diary.sort { $0.date > $1.date }
    object.team = object.team?.map { var member = $0; member.shared = true; member.note = nil; return member }
    object.roomWorks = Dictionary(uniqueKeysWithValues: object.floorPlans.map { ($0.id.uuidString, RoomWorks.suggested(for: .kitchen)) })
    for index in object.floorPlans.indices {
        for at in object.floorPlans[index].segments.indices {
            let kind = object.floorPlans[index].segments[at].kind
            if kind != .window { object.floorPlans[index].segments[at].window = nil }
            if kind != .door { object.floorPlans[index].segments[at].door = nil }
        }
    }
    var money = object.money ?? ObjectMoney(), works = object.works ?? ObjectWorks()
    for index in 0..<2 {
        money.receipts[index].budgetItemID = object.budgetItems[index].id
        money.spends[index].itemID = object.budgetItems[index].id
        money.spends[index].receiptID = money.receipts[index].id
        money.spends[index].stageID = nil
        money.spends[index].carried = 0
        works.checks[index].remarkID = works.remarks[index].id
    }
    works.tidy()
    (object.money, object.works) = (money, works)
    return object
}
let bare = try sharedObject()
var stamped = bare
stamped.recordChanges(from: ProjectWorkspace(id: bare.id), plansChanged: true, at: early)
let room = bare.floorPlans[0].id.uuidString
let edits: [(name: String, key: String, paths: [String], edit: (inout ProjectWorkspace) -> Void)] = [
    ("ничего", "", [], { _ in }),
    ("название", "passport", ["passport.name"], { $0.passport.name = "Правка" }),
    ("задачу", "task:" + bare.tasks[0].id.uuidString, ["tasks[0].title"], { $0.tasks[0].title = "Правка" }),
    ("статью", "budget:" + bare.budgetItems[0].id, ["budgetItems[0].planned", "budgetItems[0].shares"], { $0.budgetItems[0].planned = 4242 }),
    ("журнал", "diary:" + bare.diary[0].id.uuidString, ["diary[0].text"], { $0.diary[0].text = "Правка" }),
    ("комнату", "plan:" + room, ["floorPlans[0].name"], { $0.floorPlans[0].name = "Правка" }),
    ("команду", "team:" + bare.team![0].id.uuidString, ["team[0].phone"], { $0.team?[0].phone = "Правка" }),
    ("работы комнаты", "works:" + room, ["roomWorks." + room], { $0.roomWorks?[room]?.electricPointsOverride = 42 }),
    ("бюджет", "budgetLimit", ["budgetLimit"], { $0.budgetLimit = 4242 }),
    ("цены", "priceSettings", ["priceSettings.floor"], { $0.priceSettings?.floor = 42 }),
    ("платежи", "payments", ["paymentStages[0].title"], { $0.paymentStages?[0].title = "Правка" }),
    ("замечание", "worksBook", ["works.remarks[0].title"], { $0.works?.remarks[0].title = "Правка" }),
    ("график", "worksBook", ["works.schedule[0].title"], { $0.works?.schedule[0].title = "Правка" }),
    ("акт", "worksBook", ["works", "autoWorks", "autoExecutor", "autoVerdict"].map { "works.acts[0]." + $0 }, { $0.works?.acts[0].works = "Правка" }),
    ("отчёт", "worksBook", ["works.reports[0].needs"], { $0.works?.reports[0].needs = "Правка" }),
]
for (kind, object) in [("без отметок", bare), ("с отметками", stamped)] {
    for item in edits {
        let back = oldPhone(object, item.key, item.edit), merged = ProjectWorkspace.merged(local: object, remote: back, now: now)
        let gone = missing(object, merged).filter { line in !item.paths.contains { line.hasPrefix($0) } }
        check(gone.isEmpty, "на прежней поправили «\(item.name)» (\(kind)) — на новой пропало \(gone.count): \(gone.prefix(6))")
        let unseen = lost(oldKnows.keep(plain(back)), oldKnows.keep(plain(merged))).filter { !$0.hasPrefix("stamps") && !$0.hasPrefix("deletedIDs") }
        check(unseen.isEmpty, "на прежней поправили «\(item.name)» (\(kind)) — на новую не дошло: \(unseen.prefix(6))")
        let twice = ProjectWorkspace.merged(local: merged, remote: oldPhone(merged), now: now)
        check(missing(merged, twice).isEmpty, "следующий обмен ничего не меняет: «\(item.name)» (\(kind)) \(missing(merged, twice).prefix(6))")
    }
    // Чек добавили на прежней: на новой он есть, а сумма статьи выросла ровно на него.
    let article = object.budgetItems[0].id
    var bought = oldPhone(object, "moneyBook") {
        $0.money?.receipts.append(ReceiptRecord(photoID: nil, total: 500, date: nil, storeName: "Правка", budgetItemID: article))
        $0.budgetItems[0].actual += 500
    }
    bought.touch("budget:" + article, at: later)
    let paid = ProjectWorkspace.merged(local: object, remote: bought, now: now), grown = (paid.budgetItem(article)?.actual ?? 0) - (object.budgetItem(article)?.actual ?? 0)
    check(paid.money?.receipts.count == 3 && paid.money?.spends.count == 2 && abs(grown - 500) < 0.01, "чек с прежней (\(kind)): чеков \(paid.money?.receipts.count ?? 0), сумма выросла на \(grown)")
    let kept = object.money?.receipts.allSatisfy { paid.money?.receipts.contains($0) == true } == true
    check(kept, "у прежних чеков платёж и «что купили» на месте (\(kind))")
}
// Свою цену окна на новой убрали — уходит и у второй новой, даже если посередине прежняя.
extension ProjectWorkspace {
    var windowPrices: Int { floorPlans.flatMap(\.segments).filter { $0.kind == .window && $0.ownPrice != nil }.count }
    func budgetItem(_ id: String) -> ProjectBudgetItem? { budgetItems.first { $0.id == id } }
}
var cleared = stamped
for index in cleared.floorPlans.indices {
    for at in cleared.floorPlans[index].segments.indices { cleared.floorPlans[index].segments[at].window?.ownPrice = nil }
}
cleared.priceSettings?.networks = nil
cleared.recordChanges(from: stamped, plansChanged: true, at: later)
check(stamped.windowPrices > 0 && stamped.priceSettings?.networks != nil, "в образце есть своя цена окна и схема сетей")
for sent in [cleared, oldPhone(cleared)] {
    let got = ProjectWorkspace.merged(local: stamped, remote: sent, now: now)
    check(got.windowPrices == 0 && got.priceSettings?.networks == nil, "убранная цена не возвращается")
}
// Метку со стены сняли, готовность и переезд убрали — не возвращаются, даже если посередине прежняя; а правка названия на ней стену не стирает.
var unmarked = stamped
unmarked.passport.moveIn = nil
unmarked.tasks[0].wall = nil
unmarked.works?.remarks[0].wall = nil
unmarked.works?.schedule[0].prep = []
unmarked.recordChanges(from: stamped, plansChanged: false, at: later)
check(stamped.passport.moveIn != nil && stamped.tasks[0].wall != nil && stamped.works?.remarks[0].wall != nil && stamped.works?.schedule[0].prep.isEmpty == false, "в образце есть метки на стенах, готовность и переезд")
for sent in [unmarked, oldPhone(unmarked)] {
    let got = ProjectWorkspace.merged(local: stamped, remote: sent, now: now)
    check(got.passport.moveIn == nil && got.tasks[0].wall == nil && got.works?.remarks[0].wall == nil && got.works?.schedule[0].prep.isEmpty == true, "убранные метки не возвращаются")
    check(got.tasks[1].wall == stamped.tasks[1].wall && got.works?.schedule[1].prep == stamped.works?.schedule[1].prep, "остальные на месте")
}
let fresh298 = oldPhone(stamped, "remark:" + stamped.works!.remarks[0].id.uuidString) { $0.works?.remarks[0].title = "Правка" }
let renamed = ProjectWorkspace.merged(local: stamped, remote: fresh298, now: now)
check(renamed.works?.remarks[0].title == "Правка" && renamed.works?.remarks[0].wall == stamped.works?.remarks[0].wall, "сборка 298 поправила замечание — стена осталась")

// Фото места, дни сушки и удержание убрали — тоже не возвращаются; работу и договор поправили на прежней — новый срок, неустойка и день окончания на месте.
var freed = stamped
freed.tasks[0].photo = nil
freed.works?.schedule[0].dryDays = nil
freed.works?.acts[0].hold = nil
freed.works?.contracts[0].held = nil
freed.recordChanges(from: stamped, plansChanged: false, at: later)
check(stamped.tasks[0].photo != nil && stamped.works?.schedule[0].dryDays != nil && stamped.works?.acts[0].hold != nil && stamped.works?.contracts[0].held != nil, "в образце есть фото места, сушка и удержания")
for sent in [freed, oldPhone(freed)] {
    let got = ProjectWorkspace.merged(local: stamped, remote: sent, now: now)
    check(got.tasks[0].photo == nil && got.works?.schedule[0].dryDays == nil && got.works?.acts[0].hold == nil, "убранные фото места, сушка и удержание не возвращаются")
    check(got.tasks[1].photo == stamped.tasks[1].photo && got.works?.acts[1].hold == stamped.works?.acts[1].hold, "у остальных на месте")
}
check(ProjectWorkspace.merged(local: stamped, remote: freed, now: now).works?.contracts[0].held == nil, "неустойку убрали — не возвращается")
// Сборка 304: у каждой записи своя отметка, а новых полей она не знает.
var sent304 = stamped
sent304.works?.schedule[0].title = "Правка"
sent304.works?.contracts[0].city = "Правка"
sent304.recordChanges(from: stamped, plansChanged: false, at: later)
sent304.tasks[0].photo = nil
sent304.works?.schedule[0].doneAt = nil
sent304.works?.schedule[0].dryDays = nil
sent304.works?.contracts[0].extended = nil
sent304.works?.contracts[0].held = nil
let got304 = ProjectWorkspace.merged(local: stamped, remote: sent304, now: now), same304 = ProjectWorkspace.merged(local: stamped, remote: stamped, now: now)
check(got304.works?.schedule[0].title == "Правка" && got304.works?.contracts[0].city == "Правка", "правки со сборки 304 дошли")
check(missing(same304, got304).allSatisfy { $0.contains("Правка") }, "и ничего нового не стёрли: \(missing(same304, got304).prefix(6))")

// Третий вошёл по коду, когда последней отправляла прежняя: нового у него нет, у первого оно остаётся.
let given3 = oldPhone(stamped)
var third = given3
third.tasks[0].title = "Правка"
third.recordChanges(from: given3, plansChanged: true, at: later)
let first3 = ProjectWorkspace.merged(local: stamped, remote: third, now: now)
check(missing(stamped, first3) == ["tasks[0].title: «\(stamped.tasks[0].title)» → «Правка»"], "третий участник ничего не стёр: \(missing(stamped, first3).prefix(6))")

// MARK: 6. Много данных: сотня комнат, тысяча фото

unpack()
var big = SavedObjects.all()[0]
let sampleRooms = big.floorPlans, samplePhoto = big.projectPhotos[0]
big.floorPlans = (0..<100).map { n in var plan = sampleRooms[n % sampleRooms.count]; plan.id = UUID(); return plan }
big.projectPhotos = (0..<1000).map { n in ProjectPhoto(id: UUID(), createdAt: Date(), caption: "Фото \(n)", filename: "project-\(n).jpg") }
check(StoreFiles.write(value: [big], key: SavedObjects.key), "большой объект записан")
let start = Date(), opened = launch(build: "300"), time = Date().timeIntervalSince(start)
let huge = opened.objects.first, places = (huge?.floorPlans.count ?? 0) + (huge?.works?.scans.count ?? 0)
check(places == 100 && huge?.projectPhotos.count == 1001, "комнаты и фото на месте: \(places), \(huge?.projectPhotos.count ?? 0)")
check(time < 8, "запуск с большими данными не зависает: \(String(format: "%.1f", time)) с")

try? fm.removeItem(at: root)
for key in settings.dictionaryRepresentation().keys { settings.removeObject(forKey: key) }
print(failures == 0 ? "Обновление с прежней сборки: OK (видов записей \(seen.count), большой запуск \(String(format: "%.1f", time)) с)" : "Обновление: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
