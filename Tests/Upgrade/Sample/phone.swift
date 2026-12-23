import Foundation
@testable import Old

// «Телефон с прежней сборкой»: Application Support, Documents и настройки — как их оставил её код. Один JSON: путь → запись.
let given: [String: (Int) -> Any] = ["leaves": { _ in 2 }, "rotation": { n in Double(n % 360) }]
var seed = 50_000
func fill<T: Decodable>(_ type: T.Type) -> T { seed += 700; return try! Fill.make(type, seed: seed, cases: enumCases, given: given) }
func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "%08X-1111-4111-8111-%012X", n, n))! }
func day(_ n: Int, _ hour: Int = 10) -> Date { Date(timeIntervalSinceReferenceDate: 819_000_000 + Double(n) * 86_400 + Double(hour) * 3600) }
var files: [String: Any] = [:], defaults: [String: Any] = [:], data: [String: Any] = [:]
func json<T: Encodable>(_ value: T, _ encoder: JSONEncoder = JSONEncoder()) -> Any { tree(try! encoder.encode(value)) }
func put<T: Encodable>(_ path: String, _ value: T, _ encoder: JSONEncoder = JSONEncoder()) { files["Support/" + path] = json(value, encoder) }
func binary(_ path: String) { files["Support/" + path] = "файл: " + path }

// MARK: Комнаты
func room(_ n: Int, _ name: String, _ w: Double, _ d: Double, cut: Double = 0, scan: Bool = false) -> FloorPlan {
    var plan = FloorPlanBuilder.manual(name: name, width: w, depth: d, cutWidth: cut, cutDepth: cut)!
    plan.id = id(n); plan.createdAt = day(n % 20)
    plan.source = scan ? .lidar : .contour
    if scan {
        plan.modelFilename = "scan-\(n).usdz"
        binary("MarkaryanRoomScans/scan-\(n).usdz")
        plan.survey = fill(RoomSurvey.self)
        plan.features = [fill(PlanFeature.self), fill(PlanFeature.self)]
        plan.columns = [fill(PlanColumn.self)]
        plan.scan3D = RoomScan3D(folder: "scan-\(n).scan3d", createdAt: day(n % 20), seen: 0.9, items: 7)
        binary("MarkaryanRoomScans/scan-\(n).scan3d/room.json")
    }
    return plan
}
func design(_ plan: FloorPlan, _ n: Int, _ style: String, _ purpose: String, paid: Bool = false) -> DesignProposal {
    var item = OfflineDesigner.propose(plan: plan, style: style, purpose: purpose, wishes: "")!
    item.id = id(n); item.createdAt = day(n % 20, 15)
    if paid {
        let folder = item.id.uuidString
        item.presentation = SavedPresentation(createdAt: day(n % 20, 16), folder: folder, pdf: "Презентация.pdf",
                                              pictures: [.init(title: "Вид от входа", file: "picture-1.jpg"), .init(title: "Вид от окна", file: "picture-2.jpg")], engine: "photo")
        for name in ["Презентация.pdf", "picture-1.jpg", "picture-2.jpg"] { binary("MarkaryanPresentations/\(folder)/\(name)") }
        binary("StudioRenders/\(folder)/render-1.jpg")
    }
    return item
}
let flat = id(900)
var kitchen = room(1, "Кухня", 4.2, 3.1), bath = room(2, "Ванная", 2.1, 1.7), living = room(3, "Гостиная", 5.6, 4.4, cut: 1.2, scan: true), check = room(4, "Приёмка: Гостиная", 5.6, 4.4, scan: true)
kitchen.proposals = [design(kitchen, 101, "Современный", "Кухня"), design(kitchen, 102, "Скандинавский", "Кухня", paid: true)]
living.proposals = [design(living, 103, "Лофт", "Гостиная", paid: true)]
bath.proposals = [design(bath, 104, "Минимализм", "Ванная")]
for index in 0..<3 {
    var plan = [kitchen, bath, living][index]
    plan.apartmentID = flat; plan.apartmentName = "Квартира на Лесной"; plan.placement = PlanPlacement(x: Double(index) * 6, y: 0, rotation: 0)
    if index == 0 { kitchen = plan } else if index == 1 { bath = plan } else { living = plan }
}
var hall = room(5, "Холл", 6, 5), bedroom = room(6, "Спальня", 4, 4); bedroom.level = 1

// MARK: Квартира
var home = ProjectWorkspace(id: id(501), passport: ObjectPassport(name: "Квартира на Лесной", address: "Лесная, 5", stage: "Черновые работы", area: "62", notes: "Код домофона у соседей"),
                            milestones: ProjectMilestone.defaults(for: .apartment), budgetItems: ProjectBudgetItem.defaults(for: .apartment))
home.passport.kind = .apartment; home.passport.kindSource = .user; home.passport.kindConfidence = 1; home.passport.kindAsked = true; home.passport.floor = 7
home.floorPlans = [kitchen, bath, living, check]
home.milestones[0].completed = true
let stage = PaymentStage(id: id(601), title: "Аванс", condition: "до начала работ", percent: 30), finish = PaymentStage(id: id(602), title: "После приёмки", condition: "по акту", percent: 70)
home.paymentStages = [stage, finish]; home.paymentContractSum = 400_000
home.budgetItems[0].planned = 150_000; home.budgetItems[0].actual = 48_350.5
home.budgetItems[1].planned = 90_000; home.budgetItems[1].actual = 12_000
home.budgetItems.append(ProjectBudgetItem(id: ProjectWorkspace.paymentBudgetID(stage), title: "Оплата по договору: Аванс", actual: 120_000))
home.budgetLimit = 1_200_000
home.projectPhotos = (0..<6).map { n in ProjectPhoto(id: id(700 + n), createdAt: day(n), caption: "Снимок \(n)", filename: "project-\(id(700 + n).uuidString).jpg", roomID: n < 3 ? kitchen.id : nil, wall: n == 1 ? 2 : nil, hidden: n == 2 ? true : nil) }
for photo in home.projectPhotos { binary("MarkaryanProjectPhotos/" + photo.filename) }
let master = ObjectTeamMember(id: id(801), name: "Сергей", role: "master", phone: "+79990000001", telegram: "@sergey", note: "только для себя", shared: true, contactID: id(851))
home.team = [master, ObjectTeamMember(id: id(802), name: "Анна", role: "designer", note: "личное")]
home.tasks = [ProjectTask(id: id(301), title: "Купить клей", assignee: "Сергей", dueDate: day(9), status: .inProgress, notes: "5 мешков", createdAt: day(1), assigneePhone: "+79990000001"),
              ProjectTask(id: id(302), title: "Вызвать замерщика", status: .done, createdAt: day(2)),
              ProjectTask(id: id(303), title: "Устранить: Скол плитки (Ванная)", assignee: "Сергей", dueDate: day(12), notes: "Скол у трапа\nПоказать мастеру", createdAt: day(3))]
home.diary = [DiaryEntry(id: id(401), date: day(5), text: "Решили: тёплый пол только в ванной"), DiaryEntry(id: id(402), date: day(2), text: "Договорились о цене")]
home.checklistDone = ["ремонт-1", "ремонт-2"]
var works = ObjectWorks()
works.schedule = [WorkItem(id: id(311), title: "Плитка", place: "ванная", start: day(5), end: day(9), status: .inProgress, progress: 0.4, note: "сохнет"), WorkItem(id: id(312), title: "Доставка кухни", start: day(11), end: day(11), kind: .event)]
var remark = Remark(number: 1, title: "Перепад у окна", roomID: living.id, place: "пол", severity: .fix, assigneeID: master.id, assignee: "Сергей", due: day(10), beforePhoto: id(703))
remark.id = id(321); remark.createdAt = day(6); remark.status = .sent; remark.sentAt = day(6, 12)
var closed = Remark(number: 2, title: "Щель у двери", roomID: check.id); closed.id = id(322); closed.createdAt = day(6); closed.status = .accepted; closed.closedAt = day(7); closed.fixNote = "Заделал"
works.remarks = [remark, closed]
var report = DailyReport(date: day(6), author: "Сергей", authorID: master.id); report.id = id(331); report.createdAt = day(6, 18); report.needs = "затирка"; report.photos = [id(704)]
report.lines = [DailyReport.Line(id: id(332), title: "Плитка", note: "осталось у ванны", share: 0.4)]
works.reports = [report]
var act = RoomAcceptanceAct(roomID: kitchen.id, room: "Кухня"); act.id = id(341); act.date = day(8); act.works = "Плитка, затирка"; act.executor = "Сергей"; act.executorID = master.id
act.checked = 5; act.passed = 4; act.remarkIDs = [remark.id]; act.verdict = "Принято с замечанием"; act.ownerSignature = Data("подпись хозяина".utf8); act.ownerSignedAt = day(8, 11)
act.executorSignature = Data("подпись мастера".utf8); act.executorSignedAt = day(8, 12)
var draft = RoomAcceptanceAct(roomID: bath.id, room: "Ванная"); draft.id = id(342); draft.date = day(8); draft.works = "Сантехника"
works.acts = [act, draft]
home.works = works
var money = ObjectMoney()
var receipt = ReceiptRecord(photoID: id(705), total: 8_350.5, date: day(4), storeName: "Строймаркет", fn: "9999", fd: "12", fp: "345", budgetItemID: home.budgetItems[0].id); receipt.id = id(351); receipt.createdAt = day(4)
var loose = ReceiptRecord(photoID: nil, total: 990, date: nil); loose.id = id(352); loose.createdAt = day(4)
money.receipts = [receipt, loose]
home.money = money
var prices: ObjectPriceSettings = fill(ObjectPriceSettings.self); prices.tier = .premium
home.priceSettings = prices
var kitchenWorks: RoomWorks = RoomWorks.suggested(for: .kitchen); kitchenWorks.electricPointsOverride = 14
home.roomWorks = [kitchen.id.uuidString: kitchenWorks]
home.stamps = ["task:" + id(301).uuidString: day(7), "passport": day(1), "worksBook": day(8)]
home.deletedIDs = ["task:" + id(399).uuidString: day(6)]

// MARK: Дом
var house = ProjectWorkspace(id: id(502), passport: ObjectPassport(name: "Дом у озера", address: "Озёрная, 12"), milestones: ProjectMilestone.defaults(for: .house), budgetItems: ProjectBudgetItem.defaults(for: .house))
house.passport.kind = .house; house.passport.kindSource = .detected; house.passport.kindConfidence = 0.9; house.passport.latitude = 55.1; house.passport.longitude = 37.2
house.floorPlans = [hall, bedroom]
house.budgetItems[2].planned = 2_400_000; house.budgetItems[2].actual = 310_000
house.tasks = [ProjectTask(id: id(361), title: "Согласовать фундамент", createdAt: day(2))]
var looseWork = ProjectWorkspace(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!, passport: ObjectPassport(name: "Без объекта"), milestones: [], budgetItems: [])
looseWork.passport.kind = .apartment; looseWork.passport.kindSource = .detected
looseWork.floorPlans = [room(7, "Комната", 3, 3)]
let objects = [home, house, looseWork]

// MARK: Application Support
put("Store/projectWorkspaces.json", objects)
put("Store/passport.json", home.passport); put("Store/checklistDone.json", home.checklistDone); put("Store/diary.json", home.diary); put("Store/milestones.json", home.milestones)
put("Store/budgetItems.json", home.budgetItems); put("Store/projectPhotos.json", home.projectPhotos); put("Store/projectTasks.json", home.tasks); put("Store/floorPlans.json", home.floorPlans)
put("Store/favorites.json", ["tile", "paint"]); put("Store/lastInputs.json", ["tile": ["length": "4", "price": "1200"]])
put("Store/calculations.json", (0..<3).map { _ in fill(SavedCalculation.self) })
put("Store/userRegion.json", fill(UserRegion.self))
var market = PriceBook.default; market.city = "Воронеж"; market.coverage = "city"; market.updatedAt = day(1); market.lines = Array(market.lines.prefix(3)); put("Store/priceBook.json", market)
files["Support/Contacts/book.json"] = tree(try! CraftBookCodec.encode((0..<3).map { _ in fill(CraftContact.self) }))
var list: ShoppingList = fill(ShoppingList.self); list.projectKey = home.id.uuidString; put("Shopping/list-\(home.id.uuidString).json", list)
put("Shopping/barcodes.json", fill(ShoppingBarcodeMemory.self))
var sketch: PlanSketch = fill(PlanSketch.self); sketch.underlay?.file = "underlay-1.jpg"; put("PlanSketch/draft.json", sketch); binary("PlanSketch/underlay-1.jpg")
put("HouseScans/parcel.json", fill(CadastralParcel.self)); binary("HouseScans/models/house-1.obj")
var log = AIActionJournal(); for n in 0..<3 { var entry: AIActionEntry = fill(AIActionEntry.self); entry.at = day(n); _ = log.add(entry, now: day(3)) }
files["Support/ai-actions.json"] = tree(try! log.encoded())
put("assistant-memory.json", fill(AssistantMemoryStore.self)); put("assistant-conversations.json", (0..<4).map { _ in fill(AssistantConversation.self) })
let iso = JSONEncoder(); iso.dateEncodingStrategy = .iso8601
put("PaidArchive/index.json", (0..<3).map { _ in fill(PaidArchiveItem.self) }, iso)
files["Support/DataLedger.json"] = ["entries": json([DataLedgerEntry(kind: .docEstimate, key: "job-1", project: home.id, at: day(3)), DataLedgerEntry(kind: .walk, key: "walk-1", project: house.id, at: day(4))]), "hidden": ["houseScan:h-9"]]
put("UserMaterials/materials.json", (0..<2).map { _ in fill(UserMaterial.self) }); binary("WallMaterials/стена.jpg")
binary("Acceptance/\(id(361)).jpg"); binary("MyFiles/renders/Кухня.jpg"); binary("Panoramas/\(id(371))/panorama.jpg"); put("Panoramas/\(id(371))/meta.json", fill(PanoramaItem.self))
binary("PhotoTours/walk-1/0.jpg"); put("PhotoTours/walk-1/meta.json", [fill(PhotoTourStore.Meta.self)])
put("market-estimates/\(id(102)).json", fill(MarketEstimate.self))
// MARK: Documents
files["Documents/doc-estimates/index.json"] = json([DocEstimateCenter.Saved(id: "job-1", title: "Смета по проекту", city: "Воронеж", total: 812_400, date: day(3)), DocEstimateCenter.Saved(id: "job-2", title: "Кровля", city: "Воронеж", total: 96_000, date: day(1))])
for name in ["job-1", "job-2"] { files["Documents/doc-estimates/\(name).json"] = json(fill(DocEstimateResult.self)); files["Documents/doc-estimates/smeta/\(name).json"] = json(fill(SmetaWorkspace.self), iso) }

// MARK: Настройки (данные — base64)
func setting<T: Encodable>(_ key: String, _ value: T) { data[key] = json(value) }
defaults["activeProjectID"] = house.id.uuidString
defaults["onboardingCompleted"] = true; defaults["onboardingVersion"] = 3; defaults["onboarding.goal"] = "apartment"
defaults["objectBudgetLimit." + house.id.uuidString] = 5_000_000.0; defaults["priceServerURL"] = ""; defaults["meaningfulActions"] = 7
defaults["objectShareCode." + home.id.uuidString] = "ABCD2345"; defaults["objectShareVersion." + home.id.uuidString] = 4
setting("roomWorks." + hall.id.uuidString, RoomWorks.suggested(for: .hall))
setting("acceptance." + home.id.uuidString, [
    AcceptanceCheck(id: id(361), kind: .defect, room: "Ванная", title: "Скол плитки", detail: "Скол у трапа", norm: "без сколов", ok: false, imageFile: "\(id(361)).jpg", date: day(3)),
    AcceptanceCheck(id: id(362), kind: .flatness, room: "Кухня", title: "Ровность пола: в норме", detail: "Замер", norm: "до 2 мм", ok: true, date: day(4), measure: "flatnessFloorTile", deviationMm: 1.5, toleranceMm: 4)])
setting("acceptance.loose", [AcceptanceCheck(id: id(363), kind: .flatness, room: "Комната", title: "Стена: отклонение", detail: "Замер", norm: "до 2 мм", ok: false, date: day(4), measure: "flatnessWallPaint", deviationMm: 5, toleranceMm: 2)])
setting("objectLinks.v1", [ObjectLinks.Link(kind: "docEstimate", itemID: "job-1", object: home.id, title: "Смета по проекту", subtitle: "812 400 ₽", addedAt: day(3))])
setting("proposal.history.v1", (0..<2).map { _ in fill(ProposalRecord.self) }); setting("proposal.profile.v1", fill(ProposalProfile.self))
setting("worksPriceOverrides.v1", ["tile.floor": WorkPriceOverride(code: "tile.floor", title: "Плитка", unit: "м²", labor: 1800, material: nil, updatedAt: day(2))])
setting("customWorkRates.v1", [fill(WorkRate.self)])
setting("engineering." + home.id.uuidString, fill(EngineeringSettings.Saved.self)); setting("houseParams.v1", HouseParams())
let ready: [String: Any] = ["files": files, "defaults": defaults, "data": data]
let bytes = try JSONSerialization.data(withJSONObject: ready, options: [.sortedKeys, .withoutEscapingSlashes])
try bytes.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("файлов:", files.count, "настроек:", defaults.count + data.count, "байт:", bytes.count)
