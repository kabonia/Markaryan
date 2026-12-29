import Foundation

// MARK: - «Электрика и сантехника — примерно …»: что в сумме, чего в ней нет и «В смету»
// Сумма под схемой и группы «Электрика» и «Сантехника» сметы — одно и то же число: схема даёт точки и приборы комнат
// (`takeoff`), цены — те же, что у сметы объекта. Точка — каждый вывод: у раковины их три (холодная, горячая, канализация),
// у телевизора — розетка, ТВ и интернет. Радиаторы, котёл, трубы отопления и вентиляция в схеме есть, а в сумму не входят:
// так и пишем рядом с ней. Проверяется тестами на Linux (Tests/Engineering).

struct EngineeringMoney: Equatable {
    /// Точки и приборы комнат — их берёт смета («В смету»).
    let takeoff: NetworksTakeoff
    /// Электроточек, сантехточек и приборов — для подписи под суммой.
    let points: Int
    let waterPoints: Int
    let fixtures: Int
    /// Тёплый пол, который приложение учло само, м²; 0 — его нет.
    let floorHeating: Double
    /// Что есть в схеме, но не в сумме (ключи каталога строк).
    let missing: [String]

    init(_ plan: EngineeringPlan) {
        let places = Dictionary(plan.rooms.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var devices = Array(repeating: [EngDevice](), count: plan.rooms.count)
        for device in plan.devices {
            if let index = Self.owner(device, places) { devices[index].append(device) }
        }
        var rooms: [NetworksTakeoff.Room] = []
        var points = 0, waterPoints = 0, fixtures = 0, heated = 0.0
        for (room, own) in zip(plan.rooms, devices) {
            let electric = Self.electric(own, room: room), water = Self.plumbing(own, room: room)
            // Мат — 150 Вт на 1 м²; площадь — до десятых, как в закупке.
            let watts: Double = own.filter { $0.kind == .floorHeating }.compactMap(\.value).reduce(0, +)
            let area: Double = (watts / 150 * 10).rounded() / 10
            func work(itemized: Bool) -> [WorkQuantity] {
                (electric.quantities(itemized: itemized) + [WorkQuantity(code: "el.floorHeating", quantity: area)])
                    .filter { $0.quantity > 0 }.map { WorkQuantity(code: $0.code, quantity: $0.quantity) }
            }
            rooms.append(NetworksTakeoff.Room(id: room.id, mark: NetworksTakeoff.mark(room.furniture), electrics: work(itemized: false),
                                              itemized: work(itemized: true), plumbing: water.work))
            points += electric.points
            waterPoints += water.points
            fixtures += water.fixtures
            heated += area
        }
        takeoff = NetworksTakeoff(rooms: rooms)
        self.points = points
        self.waterPoints = waterPoints
        self.fixtures = fixtures
        floorHeating = heated
        var absent: [String] = []
        if plan.spec.contains(where: { $0.section == .hvac && $0.group == "Отопление" }) { absent.append("отопление") }
        if plan.spec.contains(where: { $0.section == .hvac && $0.group == "Вентиляция" }) { absent.append("вентиляция") }
        if plan.hasGas { absent.append("подключение газа") }
        if plan.devices.contains(where: { $0.kind == .alarmSensor || $0.kind == .doorContact }) { absent.append("сигнализация") }
        missing = absent
    }

    /// Чья точка: выключатель санузла висит на стене коридора, а считается с санузлом — по началу её номера.
    private static func owner(_ device: EngDevice, _ places: [UUID: Int]) -> Int? {
        let id = device.id.hasPrefix("lv-") ? device.id.dropFirst(3) : device.id[...]
        return UUID(uuidString: String(id.prefix(36))).flatMap { places[$0] } ?? device.roomID.flatMap { places[$0] }
    }

    /// Электрика комнаты по точкам схемы — теми же правилами, что в смете (`ElectricPlan.workSummary`).
    private static func electric(_ devices: [EngDevice], room: EngRoom) -> ElectricWorkSummary {
        let points = devices.compactMap { device -> ElectricPoint? in
            let kind: ElectricPoint.Kind?
            switch device.kind {
            // Розетки ТВ и интернета у телевизора — свои точки схемы, поэтому сам блок — одна.
            case .tvBlock, .acSocket, .rj45, .tvOutlet, .intercom: kind = .socket
            case .thermostat: kind = .switchOne
            default: kind = ElectricPoint.Kind(rawValue: device.kind.rawValue)
            }
            return kind.map { ElectricPoint(kind: $0, position: room.toLocal(device.position), facing: PlanPoint(x: 0, y: 1), height: device.height,
                                            purpose: device.purpose, circuit: device.circuit ?? 0, wall: device.wall) }
        }
        return ElectricPlan(points: points, circuits: [], notes: [])
            .workSummary(entry: room.toLocal(ElectricPlanner.entry(room.plan)), ceilingHeight: room.ceiling)
    }

    /// Сантехника комнаты: точки — выводы воды и канализации (у водяного полотенцесушителя — два), работы — точки и установка приборов.
    private static func plumbing(_ devices: [EngDevice], room: EngRoom) -> (points: Int, fixtures: Int, work: [WorkQuantity]) {
        let towels = devices.filter { $0.kind == .towelRail }, fixtures = EngPlumbing.fixtures(room)
        let points = devices.filter { [.coldOutlet, .hotOutlet, .drainOutlet].contains($0.kind) }.count
            + towels.filter { $0.detail != "электрический" }.count * 2
        var work = points > 0 ? [WorkQuantity(code: "pl.point", quantity: Double(points))] : []
        for code in fixtures.flatMap(install) + towels.map({ _ in "pl.towel" }) {
            if let index = work.firstIndex(where: { $0.code == code }) { work[index].quantity += 1 } else { work.append(WorkQuantity(code: code, quantity: 1)) }
        }
        return (points, fixtures.count + towels.count, work)
    }

    /// Установка прибора — коды прайса работ.
    private static func install(_ fixture: MEPFixture) -> [String] {
        switch fixture.kind {
        case .toilet:
            let hung = ["инсталляц", "подвесн"].contains { fixture.name.lowercased().contains($0) }
            return [hung ? "pl.toilet.wall" : "pl.toilet"]
        case .bidet, .washbasin, .kitchenSink: return ["pl.sink", "pl.mixer"]
        case .bathtub: return ["pl.bathtub", "pl.mixer"]
        case .shower: return ["pl.shower", "pl.mixer"]
        case .washer, .dishwasher: return ["pl.appliance"]
        case .boiler: return ["pl.boiler"]
        }
    }

    /// Работы и материалы, ₽ — ценами сметы объекта: уровень, город и ваши цены те же (`store.networksTotal`).
    func total(_ options: StudioEstimate.Options, itemized: Bool = false) -> (work: Double, materials: Double) {
        let pricer = WorkPricer(tier: options.tier, laborFactor: options.laborFactor, materialsFactor: options.materialsFactor, overrides: options.overrides)
        return takeoff.using(itemized: itemized).work.reduce(into: (work: 0.0, materials: 0.0)) { sum, quantity in
            guard let line = pricer.line(quantity, id: quantity.code, roomID: StudioEstimate.objectRoomID, room: "") else { return }
            sum.work += line.labor
            sum.materials += line.material
        }
    }

    /// «Отопление и вентиляция не входят» — уже переведено; nil — в сумме всё, что есть в схеме.
    var missingText: String? {
        guard !missing.isEmpty else { return nil }
        let list = ScreenText.sentence(ScreenText.list(missing.map(ScreenText.tr)))
        return ScreenText.fill(missing.count == 1 ? "%@ не входит" : "%@ не входят", list)
    }

    /// «Учтён тёплый пол в санузлах» (ключ каталога строк): его поставило приложение — рядом «изменить»; nil — нет.
    var floorHeatingNote: String? { floorHeating > 0 ? "Учтён тёплый пол в санузлах" : nil }

    // MARK: «В смету»

    /// Схема и смета объекта: её там ещё нет, она там та же, или с тех пор поправили схему, комнату или точки в смете.
    enum InEstimate: Equatable {
        case absent, same, changed

        /// Кнопка под суммой (ключ каталога строк); nil — уже в смете: вместо кнопки «в смете: 367 000 ₽ ✓».
        var button: String? {
            switch self {
            case .absent: return "В смету"
            case .changed: return "Обновить в смете"
            case .same: return nil
            }
        }
    }

    /// `works` — сохранённые работы комнаты: точки, вписанные там руками, главнее схемы.
    func inEstimate(_ settings: ObjectPriceSettings, works: (UUID) -> RoomWorks?) -> InEstimate {
        guard let saved = settings.networks else { return .absent }
        let itemized = settings.electricItemized == true
        let included = settings.includeElectrics != false && settings.includePlumbing != false
        let typed = takeoff.rooms.contains { works($0.id)?.typedPoints == true }
        // Комнату удалили — смета её и не считает; важно, чтобы те, что есть, были такими же.
        let was = Dictionary(saved.using(itemized: itemized).rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return included && !typed && takeoff.using(itemized: itemized).rooms.allSatisfy { was[$0.id] == $0 } ? .same : .changed
    }
}

extension RoomWorks {
    /// Точки комнаты вписаны руками.
    var typedPoints: Bool { electricPointsOverride != nil || plumbingPoints != nil }
}

extension ObjectPriceSettings {
    /// «В смету»: точки и приборы схемы вместо прежнего расчёта; электрика и сантехника — в смете.
    mutating func take(_ networks: NetworksTakeoff) {
        self.networks = networks
        includeElectrics = true
        includePlumbing = true
    }

    /// «Отменить»: сети — как до «В смету»; другие цены, которые успели поправить, остаются.
    mutating func returnNetworks(from before: ObjectPriceSettings) {
        networks = before.networks
        includeElectrics = before.includeElectrics
        includePlumbing = before.includePlumbing
    }
}
