import Foundation

// Сети и цена ремонта — одно и то же: сумма под схемой = «Электрика» + «Сантехника» в «Сколько стоит ремонт».
// Запуск: sh Tests/run.sh.
var passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { print("FAIL: \(name)"); exit(1) } }
let villa = DemoVilla.apartment()
var bare = villa.rooms
let wet = bare.firstIndex { RoomKind.detect(plan: $0, proposal: $0.proposals.last) == .bathroom }!
bare[wet].proposals = []
for (name, plans) in [("дом", villa.rooms), ("первый этаж", villa.onLevel(0).rooms), ("санузел без дизайна", bare)] {
    let money = EngineeringMoney(Engineering.plan(EngineeringInput(plans: plans, kind: .house)))
    for itemized in [false, true] {
        for tier in [WorkTier.standard, .premium] {
            var settings = ObjectPriceSettings()
            settings.electricItemized = itemized
            func options(_ settings: ObjectPriceSettings) -> StudioEstimate.Options {
                StudioEstimate.Options(settings: RepairQuote.turnkey(settings, tier: tier), regionName: "Воронежская область", city: "Воронеж", floor: 1, roomWorks: { _ in nil },
                                       electrics: { plan, design in ElectricPlanner.workQuantities(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design), itemized: itemized) })
            }
            let rooms = plans.map { RepairQuote.room($0, works: nil) }
            func group(_ quote: RepairQuote, _ title: String) -> Double { quote.groups.first { $0.group == title }?.total ?? 0 }
            settings.take(money.takeoff)
            let quote = RepairQuote.make(rooms, options: options(settings)), sum = money.total(options(settings), itemized: itemized)
            let shown = group(quote, "Электрика") + group(quote, "Сантехника"), scheme = sum.work + sum.materials
            if name == "санузел без дизайна" { check(shown > scheme, "\(name): типовые приборы добавились") } else { check(abs(shown - scheme) < 0.01, "\(name): \(shown) и \(scheme)") }
        }
    }
}
// Схемы ещё нет — смета считает точки и светильники тем же правилом: «В смету» не должна резко менять сумму.
func typical(_ area: Double) -> [FloorPlan] { RepairQuote.rooms(.flat, area: area).map { room in var plan = room.plan; plan.proposals = [room.design]; return plan } }
for (name, plans) in [("дом", villa.rooms), ("квартира 38 м²", typical(38)), ("квартира 54 м²", typical(54)), ("квартира 92 м²", typical(92))] {
    let money = EngineeringMoney(Engineering.plan(EngineeringInput(plans: plans, kind: name == "дом" ? .house : .apartment)))
    var settings = ObjectPriceSettings()
    func options(_ settings: ObjectPriceSettings) -> StudioEstimate.Options {
        StudioEstimate.Options(settings: RepairQuote.turnkey(settings, tier: .standard), regionName: nil, city: "Москва", floor: 1, roomWorks: { _ in nil },
                               electrics: { plan, design in ElectricPlanner.workQuantities(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design)) })
    }
    let rooms = plans.map { RepairQuote.room($0, works: nil) }
    func sums(_ quote: RepairQuote) -> (Double, Double) {
        (quote.groups.first { $0.group == "Электрика" }?.total ?? 0, quote.groups.first { $0.group == "Сантехника" }?.total ?? 0)
    }
    let before = sums(RepairQuote.make(rooms, options: options(settings)))
    settings.take(money.takeoff)
    let after = sums(RepairQuote.make(rooms, options: options(settings)))
    print("  \(name): без схемы \(Int(before.0)) + \(Int(before.1)), по схеме \(Int(after.0)) + \(Int(after.1))")
    let was = before.0 + before.1, now = after.0 + after.1
    check(abs(was - now) <= now * 0.1, "\(name): «В смету» меняет сумму не больше чем на 10 %")
}
print("Сети и цена ремонта: \(passed) проверок прошли")
