import Foundation

// Удаление: что принадлежит объекту, где лежит, что оплачено (уходит в «Оплаченные»), журнал «кто что сделал»,
// скрытые сканы, сводка для листа подтверждения, совпадение кадров истории с архивом целой прогулки.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("datadeletion-\(UUID().uuidString)", isDirectory: true)
let base = tmp.appendingPathComponent("Support", isDirectory: true)
let docs = tmp.appendingPathComponent("Documents", isDirectory: true)
UserDataPaths.baseOverride = base
UserDataPaths.documentsOverride = docs
PaidArchive.rootOverride = tmp.appendingPathComponent("Archive", isDirectory: true)
DataLedger.fileOverride = tmp.appendingPathComponent("ledger.json")
DataLedger.reset()

func touch(_ relative: String, in root: URL = base, _ text: String = "x") {
    let url = root.appendingPathComponent(relative)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: url)
}
func exists(_ relative: String, in root: URL = base) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(relative).path) }

// Какие виды оплачены и как зовутся в архиве (как операции истории кредитов).
check(UserDataKind.walk.archiveKind(key: "abc") == "walk" && UserDataKind.walk.archiveKind(key: "house-1-2") == "house", "walk/house kind")
check(UserDataKind.walk.archiveRef(key: "abc") == "walk:abc" && UserDataKind.walk.archiveRef(key: "house-9") == "house:house-9", "walk refs")
check(UserDataKind.live360.archiveKind(key: "k") == "live360" && UserDataKind.live360.archiveRef(key: "k") == "live360:k", "360")
check(UserDataKind.myFile.archiveKind(key: "renders/a.jpg") == "imageEdit", "render file paid")
check(UserDataKind.myFile.archiveKind(key: "videos/a.mp4") == "walk" && UserDataKind.myFile.archiveKind(key: "walks/a.jpg") == "walk", "walk files paid")
check(UserDataKind.myFile.archiveKind(key: "photos/a.jpg") == nil, "4K snapshot is free")
check(UserDataKind.photoScan.archiveKind(key: "x") == "photo3d" && UserDataKind.docEstimate.archiveKind(key: "j") == "smeta", "photo3d/smeta")
check(UserDataKind.docEstimate.archiveKind(key: "own-house-00ff") == nil, "смета по размерам бесплатная — в «Оплаченные» не уходит")
check(UserDataKind.roomLook.archiveKind(key: "x") == "finish" && UserDataKind.photoDesign.archiveKind(key: "x") == "imageEdit", "finish/design")
for free in [UserDataKind.roomScan, .projectPhoto, .panorama, .importedModel] { check(free.archiveKind(key: "x") == nil, "free \(free)") }
check(UserDataKind.allCases.allSatisfy { !$0.group(key: "renders/x").title.isEmpty }, "every kind has a group")

// Ключи «Моих файлов».
let fileURL = base.appendingPathComponent("MyFiles/renders/2026 Кухня AB12.jpg")
check(MyFileKey.from(fileURL) == "renders/2026 Кухня AB12.jpg", "my file key")
check(MyFileKey.section("videos/a b.mp4") == "videos" && MyFileKey.name("videos/a b.mp4") == "a b.mp4", "key parts")
check(UserDataPaths.paths(.myFile, key: "renders/2026 Кухня AB12.jpg") == [fileURL], "my file path")

// Ключ фото‑тура: стабилен и зависит от порядка комнат, концепции и времени правки.
let r1 = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, r2 = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
let p1 = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
let t = Date(timeIntervalSince1970: 1_790_000_000)
let k1 = DataDeletion.walkKey([(id: r1, proposal: p1, edited: t), (id: r2, proposal: nil, edited: t)])
check(k1 == DataDeletion.walkKey([(id: r1, proposal: p1, edited: t), (id: r2, proposal: nil, edited: t)]), "walk key stable")
check(k1 != DataDeletion.walkKey([(id: r2, proposal: nil, edited: t), (id: r1, proposal: p1, edited: t)]), "order matters")
check(k1 != DataDeletion.walkKey([(id: r1, proposal: nil, edited: t), (id: r2, proposal: nil, edited: t)]), "design matters")
check(k1 != DataDeletion.walkKey([(id: r1, proposal: p1, edited: t + 5), (id: r2, proposal: nil, edited: t)]), "edit time matters")
check(!k1.isEmpty && k1.allSatisfy { $0.isLetter || $0.isNumber } && !k1.contains(":"), "walk key safe: \(k1)")
// Тот же FNV‑1a, что был у PhotoTourStore.key (значение зафиксировано: старые прогулки находятся по тем же ключам).
check(DataDeletion.walkKey([]) == String(UInt64(1469598103934665603), radix: 36), "empty key = FNV offset")

// Журнал: сделано в открытом объекте; забыть ключ / объект; скрытые.
let objectA = UUID(), objectB = UUID()
UserDefaults.standard.set(objectA.uuidString, forKey: "activeProjectID")
DataLedger.record(.walk, key: "w-a")
DataLedger.record(.live360, key: "l-a")
DataLedger.record(.myFile, key: "renders/r-a.jpg")
DataLedger.record(.myFile, key: "photos/p-a.jpg")
DataLedger.record(.panorama, key: "pano-a")
DataLedger.record(.walk, key: "w-b", project: objectB)
check(DataLedger.entries(project: objectA).count == 5 && DataLedger.entries(project: objectB).count == 1, "ledger by project")
check(DataLedger.project(of: .walk, key: "w-a") == objectA, "owner of walk")
DataLedger.record(.walk, key: "w-a")
check(DataLedger.entries(project: objectA).count == 5, "re-record does not duplicate")
DataLedger.reset()
check(DataLedger.entries(project: objectA).count == 5, "ledger persisted on disk")
UserDefaults.standard.removeObject(forKey: "activeProjectID")
DataLedger.record(.walk, key: "nobody")
check(DataLedger.project(of: .walk, key: "nobody") == nil, "no open object — no record")
// Сделанное «Без объекта» переехало в объект: только названное, чужое не тронуто, «Отменить» возвращает те же записи.
let looseWork = UUID(), newHome = UUID()
DataLedger.record(.myFile, key: "renders/loose.jpg", project: looseWork)
DataLedger.record(.walk, key: "w-loose", project: looseWork)
DataLedger.record(.myFile, key: "renders/home.jpg", project: newHome)
let arrived = DataLedger.entries(project: looseWork).filter { $0.kind == .myFile }
DataLedger.move(arrived, to: newHome)
check(DataLedger.project(of: .myFile, key: "renders/loose.jpg") == newHome && DataLedger.project(of: .walk, key: "w-loose") == looseWork, "only the named entry moves")
DataLedger.reset()
check(DataLedger.entries(project: newHome).count == 2, "move is saved on disk")
DataLedger.move(arrived, to: looseWork)
check(DataLedger.entries(project: looseWork).count == 2 && DataLedger.project(of: .myFile, key: "renders/home.jpg") == newHome, "undo returns only what moved")
DataLedger.move([], to: newHome)
check(DataLedger.entries(project: objectA).count == 5 && DataLedger.entries(project: objectB).count == 1, "other projects are intact")

// Файлы объекта A и B на диске.
let plan = UUID(), proposal = UUID(), linkedScan = UUID()
for i in [0, 1, 2, 10] { touch("PhotoTours/w-a/\(i).jpg") }
touch("PhotoTours/w-a/meta.json"); touch("PhotoTours/w-a/info.json")
touch("PhotoTours/w-a-partial/3.jpg")
touch("CineWalks/w-a/walk.mp4"); touch("CineWalks/w-a/track.json")
touch("PhotoTours/w-b/0.jpg"); touch("PhotoTours/w-b/meta.json")
touch("Live360/l-a/0-pano.jpg"); touch("Live360/l-a/0-floor.jpg"); touch("Live360/l-a/0-depth.bin"); touch("Live360/l-a/0-meta.json")
touch("MyFiles/renders/r-a.jpg"); touch("MyFiles/photos/p-a.jpg")
touch("Panoramas/pano-a/pano.jpg"); touch("Panoramas/pano-a/meta.json")
touch("RoomLooks/\(plan.uuidString).jpg"); touch("RoomLooks/\(plan.uuidString).base.jpg")
touch("StudioRenders/\(proposal.uuidString)/render-1.jpg"); touch("StudioRenders/\(proposal.uuidString)/render-2.jpg")
touch("MarkaryanPresentations/\(proposal.uuidString)/deck.pdf"); touch("MarkaryanPresentations/\(proposal.uuidString)/picture-1.jpg")
touch("MarkaryanRoomScans/room.usdz")
touch("MarkaryanProjectPhotos/site.jpg")
touch("ObjectPictures/pic-1.jpg")
touch("PhotoScans/\(linkedScan.uuidString)/model.usdz"); touch("PhotoScans/\(linkedScan.uuidString)/model-original.usdz")
touch("PhotoScans/\(linkedScan.uuidString)/Images/1.heic"); touch("PhotoScans/\(linkedScan.uuidString)/meta.json")
touch("doc-estimates/job-7.json", in: docs, "{\"total\":1}")
touch("market-estimates/\(proposal.uuidString).json", "{\"city\":\"Сочи\"}")
touch("SavedResults/prices/\(plan.uuidString)/result.json", "{\"kind\":\"prices\"}")
let quote = UUID(), draft = UUID()
touch("SavedResults/quote/\(quote.uuidString)/result.json", "{\"kind\":\"quote\"}"); touch("SavedResults/quote/\(quote.uuidString)/0.jpg")
touch("SavedResults/count/\(draft.uuidString)/draft.json", "{\"kind\":\"count\"}"); touch("SavedResults/count/\(draft.uuidString)/a.jpg")
DataLedger.record(.savedResult, key: "quote/\(quote.uuidString)", project: objectA)
DataLedger.record(.savedResult, key: "count/\(draft.uuidString)", project: objectA)

// Оплаченные файлы выбираются без служебных: миниатюр, глубины, метаданных, «до».
let walkPaid = UserDataPaths.paidFiles(.walk, key: "w-a").map(\.lastPathComponent)
check(walkPaid == ["0.jpg", "1.jpg", "2.jpg", "10.jpg", "3.jpg", "walk.mp4"], "walk paid files \(walkPaid)")
check(UserDataPaths.paidFiles(.live360, key: "l-a").map(\.lastPathComponent) == ["0-pano.jpg"], "360 paid files")
check(UserDataPaths.paidFiles(.roomLook, key: plan.uuidString).map(\.lastPathComponent) == ["\(plan.uuidString).jpg"], "room look without base")
touch("RoomLooks/\(plan.uuidString)-finish.jpg"); touch("RoomLooks/\(plan.uuidString)-finish.base.jpg"); touch("RoomLooks/\(plan.uuidString)-samples/a.jpg")
check(UserDataPaths.roomLooks(plan).map { UserDataPaths.paidFiles(.roomLook, key: $0).map(\.lastPathComponent) } == [["\(plan.uuidString).jpg"], ["\(plan.uuidString)-finish.jpg"], []], "the finish render is paid, samples are not")
check(UserDataPaths.roomPicture(plan)?.lastPathComponent == "\(plan.uuidString).jpg" && UserDataPaths.roomPicture(plan, finish: true)?.lastPathComponent == "\(plan.uuidString)-finish.jpg" && UserDataPaths.roomPicture(UUID()) == nil, "the look first, the finish render when asked")
check(UserDataPaths.paidFiles(.photoScan, key: linkedScan.uuidString).map(\.lastPathComponent) == ["model.usdz"], "photo3d model only")
check(UserDataPaths.paidFiles(.myFile, key: "photos/p-a.jpg").isEmpty, "free file — nothing to archive")
check(UserDataPaths.paidFiles(.savedResult, key: "quote/\(quote.uuidString)").map(\.lastPathComponent) == ["0.jpg", "result.json"], "quote check with its pages")
check(UserDataPaths.paidFiles(.savedResult, key: "count/\(draft.uuidString)").isEmpty, "a draft without the answer is not paid")
check(UserDataPaths.keepsFile(.photoDesign, name: "v1.jpg") && !UserDataPaths.keepsFile(.photoDesign, name: "thumb.jpg")
      && !UserDataPaths.keepsFile(.photoDesign, name: "source.jpg"), "design variants only")

// След объекта A → что удалить.
var footprint = ProjectFootprint(id: objectA, name: "Квартира на Ленина")
footprint.planIDs = [plan]
footprint.proposalIDs = [proposal]
footprint.roomScanFiles = ["room.usdz"]
footprint.photoFiles = ["site.jpg"]
footprint.walkKeys = ["w-a", "never-made"]
footprint.links = [.init(kind: "picture", id: "pic-1", title: "Кухня"), .init(kind: "photoScan", id: linkedScan.uuidString, title: "Шкаф"),
                   .init(kind: "docEstimate", id: "job-7", title: "Смета кухни"), .init(kind: "houseScan", id: "srv-1", title: "Дом"),
                   .init(kind: "calculation", id: UUID().uuidString, title: "Плитка")]
footprint.ledger = DataLedger.entries(project: objectA)
footprint.tasks = 3; footprint.diary = 2; footprint.budget = 1; footprint.calculations = 1
let targets = DataDeletion.targets(footprint)
let ids = Set(targets.map { "\($0.kind.rawValue):\($0.key)" })
check(!ids.contains("walk:never-made"), "missing walk skipped")
check(!ids.contains("walk:w-b"), "other object's walk untouched")
check(targets.filter { $0.kind == .walk && $0.key == "w-a" }.count == 1, "walk from keys and ledger — once")
for expected in ["roomLook:\(plan.uuidString)", "studioRender:\(proposal.uuidString)", "presentation:\(proposal.uuidString)", "roomScan:room.usdz",
                 "projectPhoto:site.jpg", "walk:w-a", "live360:l-a", "myFile:renders/r-a.jpg", "myFile:photos/p-a.jpg", "panorama:pano-a",
                 "objectPicture:pic-1", "photoScan:\(linkedScan.uuidString)", "docEstimate:job-7", "houseScan:srv-1",
                 "marketEstimate:\(proposal.uuidString)", "savedResult:prices/\(plan.uuidString)", "savedResult:quote/\(quote.uuidString)",
                 "savedResult:count/\(draft.uuidString)"] {
    check(ids.contains(expected), "target \(expected)")
}
check(targets.count == 20, "target count \(targets.count)")
check(targets.first { $0.key == "quote/\(quote.uuidString)" }?.title == "Проверка сметы · Квартира на Ленина", "archive title says what it is")

// Сводка для листа подтверждения.
let summary = DataDeletion.summary(footprint, targets: targets)
func row(_ g: DeletionGroup) -> Int { summary.rows.first { $0.group == g }?.count ?? 0 }
check(summary.name == "Квартира на Ленина", "summary name")
// Расчёт, смета по документам, смета по рынку, цены комнаты, проверка сметы и счёт.
check(row(.rooms) == 1 && row(.work) == 6 && row(.estimates) == 6, "rooms/work/estimates \(summary.rows)")
check(row(.renders) == 6, "renders \(row(.renders))")      // вид комнаты, отделка, студия, презентация, картинка в объекте, рендер в файлах
check(row(.walks) == 1 && row(.panoramas) == 2 && row(.scans) == 2 && row(.photos) == 3, "walks/360/scans/photos \(summary.rows)")   // фото 4K и образцы — к фото
check(summary.rows.map(\.group) == DeletionGroup.allCases.filter { row($0) > 0 }, "rows in fixed order")
// Оплачено: прогулка, 360°, рендер в файлах, вид комнаты, отделка, студия, презентация, картинка, фото‑3D, смета (скан дома не скачан),
// смета по рынку, цены комнаты, проверка сметы (счёт без ответа — нет).
check(summary.paid == 13, "paid \(summary.paid)")

// Удаление: оплаченное — в архив, всё остальное — стёрто; скан дома скрыт; журнал забыл ключи.
let report = DataDeletion.execute(targets, projectName: footprint.name)
check(report.archived == 13 && report.archiveIDs.count == 13, "archived \(report.archived)")
check(report.removed == 20, "removed \(report.removed)")
for gone in ["PhotoTours/w-a", "PhotoTours/w-a-partial", "CineWalks/w-a", "Live360/l-a", "MyFiles/renders/r-a.jpg", "MyFiles/photos/p-a.jpg",
             "Panoramas/pano-a", "RoomLooks/\(plan.uuidString).jpg", "RoomLooks/\(plan.uuidString).base.jpg", "RoomLooks/\(plan.uuidString)-finish.jpg", "RoomLooks/\(plan.uuidString)-samples",
             "StudioRenders/\(proposal.uuidString)", "MarkaryanPresentations/\(proposal.uuidString)", "MarkaryanRoomScans/room.usdz", "MarkaryanProjectPhotos/site.jpg",
             "ObjectPictures/pic-1.jpg", "PhotoScans/\(linkedScan.uuidString)", "market-estimates/\(proposal.uuidString).json",
             "SavedResults/prices/\(plan.uuidString)", "SavedResults/quote/\(quote.uuidString)", "SavedResults/count/\(draft.uuidString)"] {
    check(!exists(gone), "removed \(gone)")
}
check(!exists("doc-estimates/job-7.json", in: docs), "estimate removed")
check(exists("PhotoTours/w-b/0.jpg"), "other object's walk kept")
check(DataLedger.isHidden(.houseScan, key: "srv-1") && DataLedger.hiddenKeys(.houseScan) == ["srv-1"], "house scan hidden")
check(DataLedger.project(of: .walk, key: "w-a") == nil && DataLedger.project(of: .live360, key: "l-a") == nil, "ledger forgot keys")
check(DataLedger.project(of: .walk, key: "w-b") == objectB, "other ledger kept")

let archive = PaidArchive.list()
check(archive.count == 13, "archive items \(archive.count)")
check(archive.allSatisfy { $0.projectName == "Квартира на Ленина" }, "project name on archive")
let walkItem = archive.first { $0.kind == "walk" }
check(walkItem?.ref == "walk:w-a" && walkItem?.files.count == 6, "walk archived with frames and video: \(walkItem?.files ?? [])")
check(walkItem.map { PaidArchive.files($0).count } == 6, "walk files on disk")
check(archive.first { $0.kind == "smeta" }?.ref == "job-7", "smeta ref")
check(archive.first { $0.kind == "live360" }?.files == ["0-pano.jpg"], "360 archived pano only")
check(Set(archive.map(\.kind)) == ["walk", "live360", "imageEdit", "image", "finish", "photo3d", "smeta", "market", "prices", "quote"], "kinds \(Set(archive.map(\.kind)))")
// Строка истории «кадр прогулки 3» находит архив целой прогулки; 360° по точке — архив 360°.
check(PaidArchive.find(kind: "walk", ref: "walk:w-a:3", near: Date(), window: 60)?.id == walkItem?.id, "frame ref → walk archive")
check(PaidArchive.find(kind: "live360", ref: "live360:l-a:0:pano", near: Date(), window: 60)?.kind == "live360", "360 ref prefix")
check(PaidArchive.find(kind: "walk", ref: "walk:w-ab:3", near: .distantPast, window: 60) == nil, "prefix needs the separator")

// Один элемент из списка: прогулка объекта B — в архив, папки нет.
let single = DataDeletion.remove(.walk, key: "w-b", title: "Прогулка · Дача")
check(single.archived == 1 && single.removed == 1 && !exists("PhotoTours/w-b"), "single walk")
check(PaidArchive.list().contains { $0.ref == "walk:w-b" && $0.title == "Прогулка · Дача" }, "single walk archived")
// Повторное удаление — ничего не ломает.
let again = DataDeletion.remove(.walk, key: "w-b", title: "x")
check(again.archived == 0 && again.removed == 0, "delete twice")
// Бесплатное — просто стирается.
touch("Panoramas/p2/pano.jpg")
let pano = DataDeletion.remove(.panorama, key: "p2", title: "Панорама")
check(pano.archived == 0 && pano.removed == 1 && !exists("Panoramas/p2"), "free panorama")

// Комнату перенесли в другой объект: её прогулка и 360° теперь его, удаление прежнего объекта их не трогает.
let from = UUID(), to = UUID()
touch("PhotoTours/w-room/0.jpg")
touch("PhotoTours/w-flat/0.jpg")
touch("Live360/l-room/0-pano.jpg")
for (kind, key) in [(UserDataKind.walk, "w-room"), (.walk, "w-flat"), (.live360, "l-room")] { DataLedger.record(kind, key: key, project: from) }
let made = DataLedger.entries(project: from).first { $0.key == "w-room" }?.at
DataLedger.move(DataLedger.entries(project: from).filter { $0.key.hasSuffix("-room") }, to: to)
DataLedger.reset()
check(DataLedger.project(of: .walk, key: "w-room") == to && DataLedger.project(of: .live360, key: "l-room") == to, "files moved with the room")
check(DataLedger.project(of: .walk, key: "w-flat") == from, "the flat's walk stays")
check(DataLedger.entries(project: to).first { $0.key == "w-room" }?.at == made, "made when it was made")
var old = ProjectFootprint(id: from, name: "Старый")
old.ledger = DataLedger.entries(project: from)
DataDeletion.execute(DataDeletion.targets(old), projectName: old.name)
check(exists("PhotoTours/w-room/0.jpg") && exists("Live360/l-room/0-pano.jpg") && !exists("PhotoTours/w-flat"), "old object deleted — the room's files are intact")

// Вариант дизайна вернули из «Оплаченных» — его картинки и презентация снова на месте, в архиве их больше нет.
let design = UUID().uuidString, pictures = "MarkaryanPresentations/\(design)", home = base.appendingPathComponent(pictures, isDirectory: true)
touch(pictures + "/picture-1.jpg")
touch(pictures + "/дизайн.pdf")
let shelved = DataDeletion.remove(.presentation, key: design, title: "Презентация · Кухня")
check(shelved.archived == 1 && !exists(pictures), "presentation archived")
let place = UserDataKind.presentation.archiveRef(key: design) ?? ""
check(PaidArchive.giveBack(kind: "image", ref: place, to: home), "presentation given back")
check(exists(pictures + "/picture-1.jpg") && exists(pictures + "/дизайн.pdf") && !PaidArchive.list().contains { $0.ref == place }, "files are where they were")
check(!PaidArchive.giveBack(kind: "image", ref: place, to: home), "only once")

// Ключи настроек объекта и комнаты.
check(DataDeletion.defaultsKeys(project: objectA).count == 10 && DataDeletion.defaultsKeys(project: objectA).allSatisfy { $0.hasSuffix(objectA.uuidString) }, "defaults keys")
check(DataDeletion.defaultsKeys(project: objectA).contains("engineering.\(objectA.uuidString)"), "electrics and pipes of the object go with it")
check(DataDeletion.defaultsKeys(project: objectA).contains("panelShot.\(objectA.uuidString)") && DataDeletion.defaultsKeys(project: objectA).contains("drawings.sent.\(objectA.uuidString)"), "the labelled panel and the handed-out sheets go with it")
check(DataDeletion.defaultsKeys(plan: plan) == ["roomWorks.\(plan.uuidString)"], "room keys")

// Личное вне объектов: память помощника и кэш его голоса — стираются «Забыть всё» и удалением всех данных.
let caches = tmp.appendingPathComponent("Caches", isDirectory: true)
UserDataPaths.cachesOverride = caches
check(UserDataPaths.assistantMemory == base.appendingPathComponent("assistant-memory.json"), "assistant memory lives in Application Support")
check(UserDataPaths.assistantSpeechCache == caches.appendingPathComponent("AssistantSpeech", isDirectory: true), "speech cache in Caches")
check(UserDataPaths.assistantConversations == base.appendingPathComponent("assistant-conversations.json"), "assistant conversations live in Application Support")
check(UserDataPaths.personal == [UserDataPaths.assistantMemory, UserDataPaths.assistantConversations, UserDataPaths.assistantPhotos, UserDataPaths.assistantSpeechCache], "personal data list")
AIActionLog.fileOverride = base.appendingPathComponent("ai-actions.json")
check(DataDeletion.removePersonalData() == 0, "nothing personal yet")
touch("assistant-memory.json", #"{"facts":[{"text":"Меня зовут Анна"}]}"#)
touch("assistant-conversations.json", #"[{"turns":[{"role":"user","text":"Сколько плитки на кухню?"}]}]"#)
touch("AssistantSpeech/a1.audio", in: caches)
touch("AssistantSpeech/b2.audio", in: caches)
touch("Panoramas/keep/pano.jpg")
AIActionLog.shared.record(source: .voice, tool: "note", title: "Запись в журнал: привезли плитку", said: "Запиши, что привезли плитку")
AIActionLog.shared.flush()
check(exists("ai-actions.json"), "AI log on disk")
check(DataDeletion.removePersonalData() == 4, "memory file, conversations, speech cache and AI log removed")
check(!exists("assistant-memory.json") && !exists("assistant-conversations.json") && !exists("AssistantSpeech", in: caches), "personal data gone")
check(!exists("ai-actions.json") && AIActionLog.shared.entries.isEmpty, "AI log gone from disk and memory")
check(exists("Panoramas/keep/pano.jpg"), "project files untouched by personal wipe")
check(DataDeletion.removePersonalData() == 0, "personal wipe twice")

// Место на iPhone: что чем занято и что убираем.
do {
    let own = tmp.appendingPathComponent("space-own"), cache = tmp.appendingPathComponent("space-cache")
    func put(_ root: URL, _ path: String, _ size: Int) {
        let url = root.appendingPathComponent(path)
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(count: size).write(to: url)
    }
    put(own, "photos/a.JPG", 100); put(own, "scans/x/model.usdz", 200); put(own, "projects.json", 30)
    put(cache, "Showcase/clip.mp4", 400); put(cache, "com.apple.nsurlsessiond/x", 50); put(cache, "Snapshots/s.ktx", 7)
    let sizes = PhoneSpace.measure(own: [own, tmp.appendingPathComponent("space-none")], temporary: [cache], now: Date().addingTimeInterval(7200))
    check(sizes[.media] == 100 && sizes[.scans] == 200 && sizes[.records] == 30, "свои данные по видам: \(sizes)")
    check(sizes[.temporary] == 400, "временное — отдельно и только то, что уберётся: \(sizes)")
    check(PhoneSpace.measure(own: [], temporary: [cache])[.temporary] == nil, "свежее ещё в работе — не предлагаем")
    check(PhoneSpace.clean([cache]) == 0 && fm.fileExists(atPath: cache.appendingPathComponent("Showcase/clip.mp4").path), "только что скачанное не трогаем")
    check(PhoneSpace.clean([cache], now: Date().addingTimeInterval(7200)) == 400, "освободили ролик")
    check(!fm.fileExists(atPath: cache.appendingPathComponent("Showcase").path), "ролика больше нет")
    check(fm.fileExists(atPath: cache.appendingPathComponent("com.apple.nsurlsessiond/x").path) && fm.fileExists(atPath: cache.appendingPathComponent("Snapshots/s.ktx").path), "папки iOS на месте")
    check(fm.fileExists(atPath: own.appendingPathComponent("photos/a.JPG").path), "своё не тронуто")
}

// «Удалённое»: объект месяц можно вернуть.
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86_400.0
    check(ObjectTrash.left(now, now: now) == 30, "в день удаления — 30 дней")
    check(ObjectTrash.left(now.addingTimeInterval(-day * 0.9), now: now) == 30, "день ещё не прошёл")
    check(ObjectTrash.left(now.addingTimeInterval(-day * 29.5), now: now) == 1, "последний день")
    check(ObjectTrash.left(now.addingTimeInterval(-day * 30), now: now) == 0, "срок вышел")
    check(ObjectTrash.left(now.addingTimeInterval(-day * 400), now: now) == 0, "давно вышел")
    check(ObjectTrash.left(now.addingTimeInterval(day * 3), now: now) == 30, "часы перевели назад — не больше тридцати")
    let old = UUID(), fresh = UUID()
    check(ObjectTrash.expired([old: now.addingTimeInterval(-day * 31), fresh: now.addingTimeInterval(-day * 5)], now: now) == [old], "стираем только тех, чей срок вышел")
    check(ObjectTrash.expired([:], now: now).isEmpty, "пусто")
}

try? fm.removeItem(at: tmp)
if failures == 0 { print("Data deletion tests passed") } else { print("\(failures) data deletion test(s) failed"); exit(1) }
