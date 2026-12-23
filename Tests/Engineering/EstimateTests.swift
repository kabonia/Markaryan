import Foundation
// «В смету» из схемы: сумма под схемой = группы «Электрика» и «Сантехника» сметы, что бы в неё ещё ни включили. Комнату
// обставили заново или вписали точки руками — смета считает сама. «Отменить», старые сохранения, копия объекта.

private func designed(_ plan: FloorPlan) -> (plan: FloorPlan, proposal: DesignProposal?) { (plan, plan.proposals.last?.placed(in: plan)) }

/// Своя цена работы за единицу.
func ownPrice(_ code: String, _ labor: Double, _ material: Double) -> WorkPriceOverride {
    WorkPriceOverride(code: code, title: code, unit: "", labor: labor, material: material)
}

/// Параметры сметы — как их собирает приложение (`AppStore.studioOptions`).
private func options(_ settings: ObjectPriceSettings, _ works: [UUID: RoomWorks] = [:]) -> StudioEstimate.Options {
    StudioEstimate.Options(settings: settings, regionName: "Воронежская область", city: "Воронеж", floor: 3,
                           overrides: ["pl.point": ownPrice("pl.point", 5_100, 1_900)], roomWorks: { works[$0.id] },
                           electrics: { plan, design in
                               ElectricPlanner.workQuantities(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design),
                                                              itemized: settings.electricItemized == true, pointsOverride: works[plan.id]?.electricPointsOverride)
                           })
}

/// Строки «Электрика» и «Сантехника» сметы.
private func networks(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], _ settings: ObjectPriceSettings, _ works: [UUID: RoomWorks] = [:]) -> [StudioEstimate.Line] {
    StudioEstimate.make(rooms, options: options(settings, works)).lines.filter { $0.group == "Электрика" || $0.group == "Сантехника" }
}

private func quantity(_ lines: [StudioEstimate.Line], _ code: String, in room: UUID? = nil) -> Double {
    lines.filter { $0.code == code && (room == nil || $0.roomID == room) }.reduce(0) { $0 + $1.quantity }
}

func estimateTests() {
    let homes: [(name: String, plans: [FloorPlan], kind: ProjectKind)] = [
        ("flat", [bath, kitchen, hall], .apartment), ("gas flat", [bath, gasKitchen, hall], .apartment), ("two storeys", villa.rooms, .house)]
    // Главное: одна и та же сумма — на трёх объектах, точками и по видам работ, с черновыми, логистикой, уровнем и своими ценами.
    for home in homes {
        let money = EngineeringMoney(Engineering.plan(EngineeringInput(plans: home.plans, kind: home.kind)))
        for itemized in [false, true] {
            for full in [false, true] {
                var settings = ObjectPriceSettings()
                settings.electricItemized = itemized
                settings.tier = full ? .premium : nil
                settings.includeRough = full
                settings.includeLogistics = full
                settings.overrides = full ? [ownPrice("el.panel", 20_500, 31_000)] : nil
                check(money.inEstimate(settings, works: { _ in nil }) == .absent, "\(home.name): not in the estimate yet")
                settings.take(money.takeoff)
                let lines = networks(home.plans.map(designed), settings)
                let sum = money.total(options(settings), itemized: itemized)
                near(lines.reduce(0) { $0 + $1.labor }, sum.work, "\(home.name), itemized \(itemized), full \(full): works", 0.01)
                near(lines.reduce(0) { $0 + $1.material }, sum.materials, "\(home.name), itemized \(itemized), full \(full): materials", 0.01)
                check(sum.work > 0 && sum.materials > 0 && money.inEstimate(settings, works: { _ in nil }) == .same, "\(home.name): in the estimate")
            }
        }
        // Без схемы смета считает по мебели — другое число: из‑за этого «В смету» и показывала не ту сумму.
        var plain = ObjectPriceSettings()
        plain.includeElectrics = true
        plain.includePlumbing = true
        var taken = plain
        taken.take(money.takeoff)
        let guessed = networks(home.plans.map(designed), plain), exact = networks(home.plans.map(designed), taken)
        check(abs(guessed.reduce(0) { $0 + $1.total } - exact.reduce(0) { $0 + $1.total }) > 1_000 && quantity(exact, "el.panel") == 1, "\(home.name): the scheme replaces the guess")
        print("  \(home.name): по мебели \(Int(guessed.reduce(0) { $0 + $1.total })) ₽, по схеме \(Int(exact.reduce(0) { $0 + $1.total })) ₽")
    }
    pointTests()
    changeTests()
    buttonTests()
    savedNetworksTests()
}

// MARK: Правило точек

private func pointTests() {
    let money = EngineeringMoney(flat)
    func work(_ id: UUID) -> [WorkQuantity] { money.takeoff.rooms.first { $0.id == id }.map { $0.electrics + $0.plumbing } ?? [] }
    func count(_ id: UUID, _ code: String) -> Double { work(id).first { $0.code == code }?.quantity ?? 0 }
    check(count(kitchen.id, "pl.point") == 3 && count(kitchen.id, "pl.mixer") == 1 && count(kitchen.id, "el.power32") == 1, "Kitchen: three outlets at the sink, the hob on its own line")
    let outlets = flat.devices.filter { [.coldOutlet, .hotOutlet, .drainOutlet].contains($0.kind) }.count
    check(money.waterPoints == outlets && outlets > money.fixtures, "Every outlet is a point: \(money.waterPoints)")
    // Выключатель санузла — на стене прихожей, а считается с санузлом.
    let own = flat.devices.filter { $0.id.hasPrefix(bath.id.uuidString) && $0.kind.isSwitch }
    check(own.contains { $0.roomID == hall.id } && count(bath.id, "el.point") >= Double(own.count), "The switch outside belongs to the bathroom")
    let electric = flat.devices.filter { ($0.kind.isSocket && $0.kind != .powerSocket) || $0.kind.isSwitch || $0.kind.isLight || [.rj45, .tvOutlet, .intercom].contains($0.kind) }
    check(money.points == electric.count, "No point is lost or counted twice: \(money.points) of \(electric.count)")
    check(count(bath.id, "el.floorHeating") > 0 && abs(count(bath.id, "el.floorHeating") * 10 - (count(bath.id, "el.floorHeating") * 10).rounded()) < 1e-9, "The heated floor in square metres")
    // Полотенцесушитель: водяной — два вывода, электрический — без них; ставит сантехник оба.
    func towel(_ name: String) -> [WorkQuantity] {
        var warm = bath
        warm.proposals[0].furniture.append(item(name, "towel", 4.9, 1.0, 0.5, 0.1, 90))
        return EngineeringMoney(Engineering.plan(EngineeringInput(plans: [warm, kitchen, hall], kind: .apartment))).takeoff.rooms.first { $0.id == bath.id }!.plumbing
    }
    func points(_ list: [WorkQuantity]) -> Double { list.first { $0.code == "pl.point" }?.quantity ?? 0 }
    check(points(towel("Полотенцесушитель")) == count(bath.id, "pl.point") + 2 && points(towel("Полотенцесушитель электрический")) == count(bath.id, "pl.point")
          && towel("Полотенцесушитель электрический").contains { $0.code == "pl.towel" }, "Towel rails: water and electric")
}

// MARK: Что‑то поменяли после «В смету»

private func changeTests() {
    let money = EngineeringMoney(flat)
    var settings = ObjectPriceSettings()
    settings.take(money.takeoff)
    let before = networks([bath, kitchen, hall].map(designed), settings)
    // Цветок и другой диван смету не сбивают.
    var green = kitchen
    green.proposals[0].furniture.append(item("Монстера", "plant", 0.4, -0.5, 0.3, 0.3))
    check(networks([bath, green, hall].map(designed), settings) == before, "A plant does not touch the networks")
    // Санузел обставили заново — он считается сам, кухня остаётся по схеме.
    var small = bath
    small.proposals[0].furniture = [item("Душевая кабина", "shower", 3.6, 1.5, 0.9, 0.9)]
    let mixed = networks([small, kitchen, hall].map(designed), settings)
    let alone = networks([small].map(designed), { var s = ObjectPriceSettings(); s.includeElectrics = true; s.includePlumbing = true; return s }())
    check(quantity(mixed, "pl.point", in: bath.id) == 3 && quantity(mixed, "el.point", in: bath.id) == quantity(alone, "el.point", in: bath.id), "A new set of fixtures — counted anew")
    check(quantity(mixed, "el.point", in: kitchen.id) == quantity(before, "el.point", in: kitchen.id), "Other rooms stay as on the scheme")
    // Комната, которой в схеме не было, считается сама.
    var late = kitchen
    late.id = UUID()
    check(quantity(networks([bath, kitchen, hall, late].map(designed), settings), "pl.point", in: late.id) == 3, "A room added later")
    // Точки, вписанные руками, главнее схемы — и без черновых работ в смете.
    var typed = RoomWorks()
    typed.plumbingPoints = 21
    typed.electricPointsOverride = 33
    let own = networks([bath, kitchen, hall].map(designed), settings, [bath.id: typed])
    check(quantity(own, "pl.point", in: bath.id) == 21 && quantity(own, "el.point", in: bath.id) == 33 && quantity(own, "pl.point", in: kitchen.id) == 3, "Typed points win")
    // Санузел без дизайна: в схеме приборов нет, а смета под ключ ставит типовые.
    var bare = bath
    bare.proposals = []
    let plain = EngineeringMoney(Engineering.plan(EngineeringInput(plans: [bare, kitchen, hall], kind: .apartment)))
    var turnkey = ObjectPriceSettings()
    turnkey.take(plain.takeoff)
    let typical = networks([(plan: bare, proposal: bath.proposals[0]), designed(kitchen)], turnkey)
    check(quantity(typical, "pl.point", in: bath.id) > 0 && quantity(typical, "el.point", in: bath.id) == plain.takeoff.rooms.first { $0.id == bath.id }?.electrics.first { $0.code == "el.point" }?.quantity,
          "A bathroom without a design: sockets from the scheme, fixtures as usual")
}

// MARK: Кнопка под суммой и «Отменить»

private func buttonTests() {
    let money = EngineeringMoney(flat)
    var settings = ObjectPriceSettings()
    settings.includePlumbing = true
    settings.tier = .economy
    let before = settings
    func state(_ money: EngineeringMoney, _ works: RoomWorks? = nil) -> EngineeringMoney.InEstimate { money.inEstimate(settings, works: { _ in works }) }
    check(state(money) == .absent && EngineeringMoney.InEstimate.absent.button == "В смету", "First — «В смету»")
    settings.take(money.takeoff)
    check(state(money) == .same && EngineeringMoney.InEstimate.same.button == nil, "In the estimate — a sum instead of the button")
    // В смете осталась удалённая комната — на сумму она не влияет; комнаты в другом порядке — та же схема.
    settings.networks = NetworksTakeoff(rooms: money.takeoff.rooms.reversed() + [.init(id: UUID(), mark: "", electrics: [WorkQuantity(code: "el.point", quantity: 9)], itemized: [], plumbing: [])])
    check(state(money) == .same, "A deleted room does not ask for an update")
    settings.networks?.rooms.removeFirst()
    check(state(money) == .changed, "A room the estimate does not know yet does")
    settings.take(money.takeoff)
    // Розетку передвинули: точек столько же, а метры кабеля другие.
    var edits = EngineeringEdits()
    let kitchenPlace = flat.rooms.first { $0.id == kitchen.id }!
    let socket = flat.devices.first { $0.id.hasPrefix(kitchen.id.uuidString) && $0.kind.isSocket && $0.movable }!
    edits.move(socket.id, to: kitchenPlace.toObject(pt(1.5, -1.6)), in: kitchenPlace)
    let moved = EngineeringMoney(Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, edits: edits)))
    check(state(moved) == .same, "A moved socket is still one point")
    settings.electricItemized = true
    check(state(money) == .same && state(moved) == .changed && EngineeringMoney.InEstimate.changed.button == "Обновить в смете", "…but another length of cable")
    settings.electricItemized = nil
    var cold = EngineeringOptions()
    cold.floorHeating = false
    let colder = EngineeringMoney(Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, options: cold)))
    check(state(colder) == .changed, "The heated floor is off — update the estimate")
    var typed = RoomWorks()
    typed.plumbingPoints = 4
    check(state(money, RoomWorks()) == .same && state(money, typed) == .changed, "Typed points change the sum")
    settings.includeElectrics = false
    check(state(money) == .changed, "Electrics switched off in the estimate")
    // «Отменить» возвращает сети, а уровень, который успели сменить, остаётся.
    settings.tier = .premium
    settings.returnNetworks(from: before)
    var expected = before
    expected.tier = .premium
    check(settings == expected && state(money) == .absent, "Undo returns only the networks")
}

// MARK: Старые сохранения, пересылка соавторам и копия объекта

private func savedNetworksTests() {
    let money = EngineeringMoney(flat)
    let old = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(#"{"tier":"premium","includePlumbing":true}"#.utf8))
    check(old?.networks == nil && old?.tier == .premium && old?.includePlumbing == true, "Old prices open")
    let strange = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(#"{"networks":{"rooms":7},"tier":"premium"}"#.utf8))
    check(strange?.networks == nil && strange?.tier == .premium, "A broken scheme does not lose the prices")
    var settings = ObjectPriceSettings()
    settings.take(money.takeoff)
    let back = (try? JSONEncoder().encode(settings)).flatMap { try? JSONDecoder().decode(ObjectPriceSettings.self, from: $0) }
    check(back == settings && back.map { money.inEstimate($0, works: { _ in nil }) } == .same, "Saved and opened — still the same")
    // Копия объекта: у комнат новые номера, а сумма та же.
    var copies: [String: String] = [:]
    let rooms = [bath, kitchen, hall].map { plan -> FloorPlan in
        var copy = plan
        copy.id = UUID()
        copies[plan.id.uuidString] = copy.id.uuidString
        return copy
    }
    var copied = settings
    copied.networks = settings.networks?.renamed(copies)
    func total(_ lines: [StudioEstimate.Line]) -> Double { lines.reduce(0) { $0 + $1.total } }
    near(total(networks(rooms.map(designed), copied)), total(networks([bath, kitchen, hall].map(designed), settings)), "A copy of the object keeps the sum", 0.01)
}
