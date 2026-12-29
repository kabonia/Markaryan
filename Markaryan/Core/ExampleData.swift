import Foundation

// MARK: - «Дом в соснах»: чем заполнен пример
// Дом, где ремонт идёт: комнаты с дизайнами, график, дела, деньги, договор, замечания, фото. Люди и суммы вымышленные. Живёт только в
// памяти (`AppStore(example:)`), каждый вход — заново. Числа на карточках примера (`LiveCatalog`) сверяет с этим Tests/Example.

enum ExampleData {
    static let id = UUID(uuidString: "D0A1C000-5E55-4A00-8000-0000000000EE")!
    /// Свои номера записей: ссылка внутри примера ведёт туда же при каждом входе.
    static func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "D0A1C000-5E55-4A00-9000-%012d", number))! }

    /// Комната примера по имени.
    static func room(_ name: String) -> UUID { DemoVilla.rooms().first { $0.name == name }?.id ?? id }
    static var living: UUID { room("Гостиная") }
    static var bedroom: UUID { room("Гостевая спальня") }
    static var pantry: UUID { room("Кладовая") }
    static let report = id(1), contract = id(2), firstRemark = id(3)
    /// Готовые ответы ИИ для примера: проверка сметы, счёт досок, размеры по фото.
    static let quote = id(601), count = id(602), sizes = id(603)

    /// Кто работает на доме.
    static var team: [ObjectTeamMember] {
        [ObjectTeamMember(id: id(10), name: "Олег".tr, role: "foreman", phone: "+7 900 000-00-01"), ObjectTeamMember(id: id(11), name: "Рустам".tr, role: "master", phone: "+7 900 000-00-02"),
                       ObjectTeamMember(id: id(12), name: "Марат".tr, role: "master", phone: "+7 900 000-00-03"), ObjectTeamMember(id: id(13), name: "Алина".tr, role: "designer")]
    }

    static func workspace(now: Date = Date(), calendar: Calendar = .current) -> ProjectWorkspace {
        let today = calendar.startOfDay(for: now)
        func day(_ shift: Int, hour: Int = 0) -> Date { calendar.date(byAdding: .day, value: shift, to: today)?.addingTimeInterval(Double(hour) * 3_600) ?? today }
        var passport = ObjectPassport()
        passport.name = DemoVilla.name.tr
        passport.address = "посёлок Сосновый, 14".tr
        passport.stage = "Отделка".tr
        passport.kind = .house
        passport.kindSource = .user
        passport.kindConfidence = 1
        passport.kindAsked = true
        passport.moveIn = day(56)
        let rooms = DemoVilla.rooms().map { $0.id == living ? variants($0) : $0 }
        passport.area = String(Int(rooms.reduce(0) { $0 + $1.area }.rounded()))
        var out = ProjectWorkspace(id: id, passport: passport, diary: diary(day), milestones: ProjectMilestone.defaults(for: .house),
                                   budgetItems: budget, projectPhotos: photos(day), floorPlans: rooms, tasks: tasks(day))
        for index in out.milestones.indices.prefix(4) { out.milestones[index].completed = true }
        out.team = team
        out.budgetLimit = 6_500_000
        out.paymentContractSum = 2_400_000
        out.paymentStages = payments(day)
        out.money = money(day)
        out.works = works(day, now: now, calendar: calendar)
        return out
    }

    /// Гостиная в трёх вариантах: тот, что в доме, — последним, он и выбран.
    private static func variants(_ plan: FloorPlan) -> FloorPlan {
        guard let own = plan.proposals.last else { return plan }
        func other(_ number: Int, _ style: String, walls: (name: String, color: String), floor: (name: String, color: String)) -> DesignProposal {
            var out = own
            out.id = id(700 + number)
            out.createdAt = own.createdAt.addingTimeInterval(Double(number) - 60)
            out.style = style
            (out.walls.material, out.walls.color, out.walls.pattern) = (walls.name.tr, walls.color, "")
            (out.floor.material, out.floor.color, out.floor.pattern) = (floor.name.tr, floor.color, "")
            return out
        }
        var out = plan
        out.proposals = [other(1, "Лофт", walls: ("Краска матовая графит", "#4A4C4F"), floor: ("Дуб тёмный", "#6B4A32")),
                         other(2, "Скандинавский", walls: ("Краска матовая белая", "#F2F1EC"), floor: ("Дуб светлый", "#D8BF99")), own]
        return out
    }

    // MARK: Работы

    /// Двенадцать недель: сделанное, плитка с опозданием, что впереди.
    private static func works(_ day: (Int, Int) -> Date, now: Date, calendar: Calendar) -> ObjectWorks {
        var book = ObjectWorks()
        func item(_ number: Int, _ title: String, _ place: String, _ from: Int, _ to: Int, _ who: Int?, _ status: WorkItem.Status = .waiting, _ progress: Double = 0,
                  kind: WorkItem.Kind = .work) -> WorkItem {
            let person = who.map { team[$0] }
            var out = WorkItem(id: id(100 + number), title: title.tr, place: place.tr, start: day(from, 0), end: day(to, 0), status: status, progress: status == .done ? 1 : progress, kind: kind,
                               assigneeID: person?.id, assignee: person?.name ?? "")
            if status == .done { out.doneAt = day(to, 17) }
            return out
        }
        book.schedule = [
            item(1, "Стяжка пола", "", -35, -28, 0, .done), item(2, "Штукатурка стен", "", -27, -17, 0, .done), item(3, "Электрика", "", -24, -15, 2, .done),
            item(4, "Трубы и тёплый пол", "", -14, -8, 0, .done), item(5, "Плитка", "санузел", -9, -2, 1, .inProgress, 0.7),
            item(6, "Паркет", "гостиная", -2, 5, 0, .inProgress, 0.45), item(7, "Покраска стен", "", 8, 18, 0), item(8, "Привезут кухню", "", 24, 24, nil, kind: .event),
            item(9, "Двери", "", 26, 29, 0), item(10, "Мебель", "", 34, 40, nil), item(11, "Приёмка дома", "", 47, 48, 0),
        ]
        var crack = Remark(number: 1, title: "Трещина у окна".tr, roomID: bedroom, room: "Гостевая спальня".tr, detail: "Расшить, загрунтовать, зашпаклевать с сеткой.".tr, assigneeID: team[0].id,
                           assignee: team[0].name, due: day(2, 0), createdAt: day(-1, 11))
        crack.id = firstRemark
        (crack.wall, crack.spot, crack.status, crack.sentAt, crack.beforePhoto) = (0, WallSpot(along: 1.1, up: 1.7), .sent, day(-1, 12), id(211))
        var slope = Remark(number: 2, title: "Откос неровный".tr, roomID: bedroom, room: "Гостевая спальня".tr, severity: .minor, assigneeID: team[0].id, assignee: team[0].name, due: day(4, 0),
                          createdAt: day(-1, 11))
        (slope.wall, slope.spot, slope.beforePhoto) = (0, WallSpot(along: 2.6, up: 1.2), id(212))
        book.remarks = [crack, slope]
        var report = DailyReport(date: day(0, 0), author: team[0].name, authorID: team[0].id)
        report.id = Self.report
        report.lines = [.init(title: "Паркет".tr, note: "половина гостиной".tr, share: 0.45), .init(title: "Шпаклёвка стен".tr, share: 0.8)]
        report.needs = "Нужна ещё пачка подложки".tr
        report.tomorrow = "Закончу паркет у окна".tr
        report.photos = [id(203), id(204), id(205)]
        report.createdAt = min(now, day(0, 16))
        book.reports = [report]
        var contract = WorkContract.sample(now: day(-37, 0), calendar: calendar)
        contract.id = Self.contract
        contract.markSigned(on: day(-36, 0), copy: nil, now: day(-36, 0))
        book.contracts = [contract]
        let hall = AcceptancePlace(roomID: living, name: "Гостиная".tr)
        for point in AcceptancePoint.list(for: hall).prefix(7) {
            var check = AcceptanceCheck.pointCheck(point, room: hall.name, ok: true)
            check.date = day(0, 10)
            book.record(check, in: hall)
        }
        func ago(_ months: Int) -> Date { calendar.date(byAdding: .month, value: -months, to: day(0, 0)) ?? day(0, 0) }
        book.warranties = [Warranty(title: "Насос скважины".tr, seller: "Техно".tr, start: ago(22), months: 24), Warranty(title: "Окна".tr, seller: "Оконный завод".tr, start: ago(4), months: 60),
                           Warranty(title: "Стяжка пола".tr, seller: team[0].name, start: ago(1), months: 24)]
        return book
    }

    /// Семь дел на этой неделе.
    private static func tasks(_ day: (Int, Int) -> Date) -> [ProjectTask] {
        let list: [(String, Int, Int?, String?)] = [("Спросить про плитку в санузле", 0, 1, "Санузел"), ("Купить пачку подложки", 0, nil, "Гостиная"), ("Выбрать цвет стен", 1, 3, "Гостиная"),
                                                    ("Заказать двери", 2, nil, nil), ("Принять паркет", 5, 0, "Гостиная"), ("Заплатить за плитку", 5, nil, nil), ("Снять показания счётчика", 6, nil, nil)]
        return list.enumerated().map { index, item in
            var task = ProjectTask(id: id(300 + index), title: item.0.tr, assignee: item.2.map { team[$0].name } ?? "", dueDate: day(item.1, 0))
            task.roomID = item.3.map { room($0) }
            return task
        }
    }

    // MARK: Деньги

    private static var budget: [ProjectBudgetItem] {
        [("rough", "Черновые работы", 1_450_000.0), ("engineering", "Инженерия", 980_000), ("tiles", "Плитка", 620_000), ("finish", "Отделка", 1_900_000),
         ("kitchen", "Кухня", 850_000)].map { ProjectBudgetItem(id: $0.0, title: $0.1.tr, planned: $0.2) }
    }

    private static func money(_ day: (Int, Int) -> Date) -> ObjectMoney {
        func spend(_ number: Int, _ article: String, _ amount: Double, _ ago: Int, _ what: String, _ payee: String, receipt: UUID? = nil, stage: UUID? = nil) -> SpendRecord {
            SpendRecord(id: id(400 + number), itemID: article, amount: amount, date: day(-ago, 12), what: what.tr, payee: payee.tr, receiptID: receipt, stageID: stage,
                        source: receipt != nil ? .receipt : stage != nil ? .payment : .manual)
        }
        let paper = ReceiptRecord(id: id(450), photoID: nil, total: 4_380, date: day(-1, 0), storeName: "Строймаркет".tr, what: "Плитка и клей".tr, budgetItemID: "tiles",
                                  items: [ReceiptItem(name: "Плитка настенная".tr, sum: 3_160, count: 2, unit: "уп"), ReceiptItem(name: "Плиточный клей 25 кг".tr, sum: 1_220, count: 2, unit: "шт")])
        return ObjectMoney(receipts: [paper], spends: [
            spend(1, "rough", 720_000, 36, "Аванс", team[0].name, stage: id(500)), spend(2, "rough", 600_000, 15, "Черновые работы", team[0].name, stage: id(501)), spend(3, "engineering", 347_000, 14, "Кабель, щиток, розетки", "ЭлектроСклад"),
            spend(4, "engineering", 291_500, 8, "Трубы и тёплый пол", "Сантехника Плюс"), spend(5, "tiles", 238_400, 10, "Плитка для трёх санузлов", "Керамика"),
            spend(6, "tiles", 4_380, 1, "Плитка и клей", "Строймаркет", receipt: paper.id),
        ])
    }

    /// Договор на 2,4 млн: аванс и черновые оплачены, ближайший платёж — за плитку.
    private static func payments(_ day: (Int, Int) -> Date) -> [PaymentStage] {
        let list: [(String, String, Double, Int)] = [("Аванс", "начало работ", 30, -36), ("Черновые работы", "стяжка и штукатурка приняты", 25, -15), ("Плитка", "санузлы приняты", 5, 5),
                                                     ("Отделка", "стены и полы приняты", 30, 20), ("После приёмки", "без замечаний", 10, 49)]
        return list.enumerated().map { index, item in
            var stage = PaymentStage(id: id(500 + index), title: item.0.tr, condition: item.1.tr, percent: item.2)
            (stage.due, stage.payee, stage.payeeID, stage.remind) = (day(item.3, 0), team[0].name, team[0].id, index == 2)
            return stage
        }
    }

    // MARK: Фото и дневник

    /// Снимки сборки, из которых `ExampleHouse` кладёт фото в папку примера.
    static let pictures = ["live-wall", "live-wall-done", "site-today", "home-crew", "home-tape", "live-before", "home-plan", "house-day", "room-clean", "home-receipt", "crack", "slope"]
    static func file(_ picture: String) -> String { "example-" + picture + ".jpg" }

    private static func photos(_ day: (Int, Int) -> Date) -> [ProjectPhoto] {
        func photo(_ number: Int, _ name: String, _ caption: String, _ ago: Int, _ place: UUID?, wall: Int? = nil, hidden: Bool? = nil) -> ProjectPhoto {
            var out = ProjectPhoto(id: id(200 + number), createdAt: day(-ago, 14), caption: caption.tr, filename: file(name))
            (out.roomID, out.wall, out.hidden) = (place, wall, hidden)
            return out
        }
        return [
            photo(1, "live-wall", "Стена до отделки: кабель и трубы", 24, living, wall: 0, hidden: true), photo(2, "live-wall-done", "Та же стена сейчас", 2, living, wall: 0),
            photo(3, "site-today", "Паркет: половина гостиной", 0, living), photo(4, "home-crew", "Шпаклюю стену", 0, bedroom), photo(5, "home-tape", "Проверил простенок", 0, living),
            photo(6, "live-before", "Гостиная до ремонта", 40, living), photo(7, "home-plan", "План на бумаге", 41, nil), photo(8, "house-day", "Дом с улицы", 12, nil),
            photo(9, "room-clean", "Стены готовы под краску", 9, bedroom), photo(10, "home-receipt", "Чек за клей", 1, nil),
            photo(11, "crack", "Трещина у окна", 1, bedroom, wall: 0), photo(12, "slope", "Откос неровный", 1, bedroom, wall: 0),
        ]
    }

    private static func diary(_ day: (Int, Int) -> Date) -> [DiaryEntry] {
        [(-1, "Рустам просит ещё три дня на плитку"), (-6, "Решили: стены тёплые белые, пол дуб ёлочкой"), (-15, "Электрику приняли, щиток подписан")].map { DiaryEntry(date: day($0.0, 18), text: $0.1.tr) }
    }
}

// MARK: - Куда ведёт место в примере

/// Чистая таблица: проверяется тестами (Tests/Example).
enum ExampleWay {
    /// Показ во весь экран: студия, прогулка, живой дом. Свой дом ему не нужен.
    static func shows(_ place: AppPlace) -> Bool {
        switch place {
        case .studio, .studioRoom, .walk, .walkRoom, .liveHouse, .buildWords, .xray, .yardScan: return true
        default: return false
        }
    }

    /// Где в примере виден результат функции.
    static func start(_ place: AppPlace) -> AppPlace {
        switch place {
        case .scanRoom: return .room(ExampleData.living, .dims)
        case .drawRoom: return .room(ExampleData.pantry, .dims)
        case .ruler: return .wall(ExampleData.living, 0)
        case .roomDesign: return .room(ExampleData.living, .design)
        case .invite: return .report(ExampleData.report)
        case .contracts: return .contract(ExampleData.contract)
        case .calculators: return .calculator("tiles")
        case .price: return .estimate
        case .acceptance: return .acceptRoom(ExampleData.living)
        default: return place
        }
    }

    /// Место открывается внутри примера: у него есть данные дома или свой готовый экран.
    static func opens(_ place: AppPlace) -> Bool {
        switch place {
        case .room, .wall, .priceRoom, .materialsRoom, .networksRoom, .drawingsRoom, .apartment, .objectMap, .repairPath, .stage, .passport, .diary,
             .contracts, .contract, .handsFree,
             .estimate, .estimateNetworks, .price, .houseEstimate, .spending, .payments, .payment, .receipts, .warranties, .calculators, .calculator, .shopping,
             .schedule, .work, .remarks, .remark, .acceptance, .acceptRoom, .act, .reports, .report, .tasks, .task, .checklists, .bubbleLevel: return true
        default: return ready(place)
        }
    }

    /// Функции с камерой, ИИ или сервером: в примере у них готовый ответ (Views/ExampleScreens.swift).
    static func ready(_ place: AppPlace) -> Bool {
        switch place {
        case .planPhoto, .roomByPhotos, .item3D, .pile, .designPhoto, .tryFinish, .movie, .facade, .houseOutside, .parcel, .networks, .drawings,
             .quoteCheck, .estimateDocs, .comparePrices, .scanReceipt, .compareShops, .barcode, .countPhoto, .findMaster, .comparePlan, .nika, .files, .whoSees,
             .wallLens, .proposal: return true
        default: return false
        }
    }
}
