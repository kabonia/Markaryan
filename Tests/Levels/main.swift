import Foundation

// Этажи: комната на втором этаже не мешает первому, этажи в общих координатах; лестница — в каталоге.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

guard var first = FloorPlanBuilder.manual(name: "Гостиная", width: 6, depth: 4),
      var second = FloorPlanBuilder.manual(name: "Спальня", width: 4, depth: 3.5),
      var hall = FloorPlanBuilder.manual(name: "Холл", width: 3, depth: 4) else { fatalError("комнаты не построились") }
let id = UUID()
for index in [0, 1, 2] {
    var plan = [first, second, hall][index]
    plan.apartmentID = id
    plan.apartmentName = "Дом"
    plan.createdAt = Date(timeIntervalSince1970: Double(index))
    if index == 0 { first = plan } else if index == 1 { second = plan } else { hall = plan }
}
hall.placement = PlanPlacement(x: 6, y: 0, rotation: 0)
second.level = 1
let apartment = Apartment.group([first, second, hall]).first!
check(apartment.levels == [0, 1], "этажи \(apartment.levels)")
check(apartment.onLevel(0).rooms.count == 2 && apartment.onLevel(1).rooms.count == 1, "комнаты по этажам")
let full = apartment.layout
let ground = ApartmentLayout(apartment, level: 0), upper = ApartmentLayout(apartment, level: 1)
check(ground.rooms.count == 2 && upper.rooms.count == 1, "раскладка по этажам \(ground.rooms.count)/\(upper.rooms.count)")
check(ground.bounds == full.bounds && upper.bounds == full.bounds, "рамка этажей не общая")
check(upper.rooms.first?.number == 1, "номера на этаже с единицы")
// Спальня второго этажа — там же, где и во всей квартире.
let inFull = full.rooms.first { $0.id == second.id }!.plan.bounds, inUpper = upper.rooms[0].plan.bounds
check(abs(inFull.minX - inUpper.minX) < 1e-9 && abs(inFull.minY - inUpper.minY) < 1e-9, "этаж сдвинулся")
// Сохранение этажа.
let data = try! JSONEncoder().encode(second)
let back = try! JSONDecoder().decode(FloorPlan.self, from: data)
check(back.level == 1, "этаж не сохранился")
check(FurnitureCatalog.all.contains { $0.item.model == "stairs" }, "лестницы нет в каталоге")
print(failures == 0 ? "Levels tests passed" : "Levels: \(failures) problems")
if failures > 0 { exit(1) }
