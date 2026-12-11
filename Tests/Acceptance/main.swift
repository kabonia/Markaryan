import Foundation

// Приёмка в мм: допуски по СП, «в норме» как на сервере (|отклонение| ≤ допуск), пункты для рейтинга подрядчика
// (только числа, не больше 200), ввод и вид чисел в мм или дюймах. Данные вымышленные. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double?, _ b: Double, _ eps: Double = 1e-6) -> Bool { a.map { abs($0 - b) < eps } ?? false }

// 1. Виды и допуски.
check(AcceptanceMeasureKind.allCases.allSatisfy { $0.rawValue.count <= 40 && $0.toleranceMm > 0 }, "kind до 40 знаков, допуск задан")
check(Set(AcceptanceMeasureKind.allCases.map(\.rawValue)).count == AcceptanceMeasureKind.allCases.count, "kind не повторяются")
check(AcceptanceMeasureKind.flatnessFloorTile.toleranceMm == 4 && AcceptanceMeasureKind.verticalWall.toleranceMm == 1, "допуски СП")
check(AcceptanceMeasureKind.flatness(surface: "wallTile") == .flatnessWallTile && AcceptanceMeasureKind.slope(surface: "floorLaminate") == .slopeFloor, "поверхность лидара → вид")
check(AcceptanceMeasureKind.flatness(surface: "нет") == nil, "неизвестная поверхность")
check(AcceptanceMeasureKind.verticalWall.perMeter && !AcceptanceMeasureKind.tileJoint.perMeter, "на 1 м — только вертикаль и горизонталь")

// 2. «В норме» — как на сервере.
check(AcceptanceMeasure.ok(deviationMm: 2, toleranceMm: 2), "на границе — в норме")
check(!AcceptanceMeasure.ok(deviationMm: 2.1, toleranceMm: 2), "больше допуска")
check(AcceptanceMeasure.ok(deviationMm: -1.5, toleranceMm: 2), "по модулю")
check(AcceptanceItem(kind: "defect").ok == false, "замечание — не в норме")
check(AcceptanceItem(kind: "flatness_wall_paint", deviationMm: 3, toleranceMm: 0).ok == nil, "без допуска — не считается")

// 3. Тело запроса: только числа, округление, лимит.
let item = AcceptanceItem(kind: "flatness_wall_paint", deviationMm: 2.345, toleranceMm: 2)
check(Set(item.json.keys) == ["kind", "deviationMm", "toleranceMm"], "только kind и числа")
check(near(item.json["deviationMm"] as? Double, 2.3), "до 0,1 мм")
check(near(AcceptanceItem(kind: "tile_joint", deviationMm: 0.347, toleranceMm: 0.5).json["deviationMm"] as? Double, 0.35), "меньше 1 мм — до 0,01")
check(AcceptanceItem(kind: "defect").json.count == 1, "замечание — только kind")
check((AcceptanceItem(kind: String(repeating: "x", count: 60)).json["kind"] as? String)?.count == 40, "kind обрезан до 40")
let many = (0..<250).map { AcceptanceItem(kind: "slope_floor", deviationMm: Double($0 % 4), toleranceMm: 2) } + [AcceptanceItem(kind: "x", deviationMm: nil, toleranceMm: nil)]
let payload = AcceptanceMeasure.payload(many)
check(payload.count == 200, "не больше 200 пунктов")
check(AcceptanceMeasure.payload([AcceptanceItem(kind: "x")]).isEmpty, "непосчитанное не уходит")
check((try? JSONSerialization.data(withJSONObject: ["items": payload]))?.count ?? 99_999 < 16_384, "тело меньше 16 КБ")

// 4. Ввод и вид чисел.
check(near(AcceptanceMeasure.parse("2,5", imperial: false), 2.5), "запятая")
check(near(AcceptanceMeasure.parse(" -3 ", imperial: false), -3), "знак и пробелы")
check(near(AcceptanceMeasure.parse("0.1", imperial: true), 2.54), "дюймы → мм")
check(near(AcceptanceMeasure.parse("0.012″", perMeter: true, imperial: true), 0.012 * 25.4 / 0.3048), "дюймы на фут → мм на метр")
check(AcceptanceMeasure.parse("abc", imperial: false) == nil && AcceptanceMeasure.parse("", imperial: false) == nil, "мусор")
let ru = Locale(identifier: "ru_RU")
check(AcceptanceMeasure.format(mm: 2.5, imperial: false, locale: ru) == "2,5 мм", "2,5 мм: \(AcceptanceMeasure.format(mm: 2.5, imperial: false, locale: ru))")
check(AcceptanceMeasure.format(mm: 2, imperial: false, locale: ru) == "2 мм", "целые без запятой")
check(AcceptanceMeasure.format(mm: 1, perMeter: true, imperial: false, locale: ru) == "1 мм/м", "на метр")
check(AcceptanceMeasure.format(mm: 2.54, imperial: true, locale: Locale(identifier: "en_US")) == "0.10″", "дюймы")
check(AcceptanceMeasure.format(mm: 0.5, imperial: false, locale: ru, mmLabel: "mm") == "0,50 mm", "подпись единицы снаружи")

print("Acceptance tests passed: \(passed)")
