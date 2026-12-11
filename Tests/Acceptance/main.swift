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

// 2. «В норме» — как на сервере: по числам, округлённым как в теле запроса.
check(AcceptanceMeasure.ok(deviationMm: 2, toleranceMm: 2), "на границе — в норме")
check(!AcceptanceMeasure.ok(deviationMm: 2.1, toleranceMm: 2), "больше допуска")
check(AcceptanceMeasure.ok(deviationMm: -1.5, toleranceMm: 2), "по модулю")
check(AcceptanceMeasure.ok(deviationMm: 2.03, toleranceMm: 2), "2,03 уходит как 2,0 — в норме и в акте, и на сервере")
check(!AcceptanceMeasure.ok(deviationMm: 2.06, toleranceMm: 2), "2,06 уходит как 2,1 — больше допуска")
check(!AcceptanceMeasure.ok(deviationMm: 0.507, toleranceMm: 0.5), "меньше 1 мм — до 0,01: 0,51 больше 0,5")
check(AcceptanceItem(kind: "defect").ok == false, "замечание — не в норме")
check(AcceptanceItem(kind: "flatness_wall_paint", deviationMm: 3, toleranceMm: 0).ok == nil, "без допуска — не считается")
check(AcceptanceItem(kind: "x", deviationMm: 1, toleranceMm: 2).ok == nil, "неизвестный вид сервер не считает")

// 3. Тело запроса: только числа, округление, лимит.
let item = AcceptanceItem(kind: "flatness_wall_paint", deviationMm: 2.345, toleranceMm: 2)
check(Set(item.json.keys) == ["kind", "deviationMm", "toleranceMm"], "только kind и числа")
check(near(item.json["deviationMm"] as? Double, 2.3), "до 0,1 мм")
check(near(AcceptanceItem(kind: "tile_joint", deviationMm: 0.347, toleranceMm: 0.5).json["deviationMm"] as? Double, 0.35), "меньше 1 мм — до 0,01")
check(AcceptanceItem(kind: "defect").json.count == 1, "замечание — только kind")
let slope = AcceptanceItem(kind: "slope_floor", deviationMm: 1.4, toleranceMm: 2).json
check(Set(slope.keys) == ["kind", "deviationMm", "toleranceMm", "lengthM"] && (slope["lengthM"] as? Double) == 1, "на 1 м — с lengthM: 1, иначе сервер не засчитает")
check(AcceptanceItem(kind: "tile_joint", deviationMm: 0.3, toleranceMm: 0.5).json["lengthM"] == nil, "просвет и шов — без длины")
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
let en = Locale(identifier: "en_US")
check(AcceptanceMeasure.format(mm: 2.54, imperial: true, locale: en) == "0.098″", "дюймы — от того же 2,5 мм, что уходит на сервер: \(AcceptanceMeasure.format(mm: 2.54, imperial: true, locale: en))")
check(AcceptanceMeasure.format(mm: 0.5, imperial: true, locale: en) == "0.0197″", "меньше 0,05″ — четыре знака")
check(AcceptanceMeasure.format(mm: 1, perMeter: true, imperial: true, locale: en) == "0.012″/ft", "дюймы на фут")
check(AcceptanceMeasure.format(mm: 2.03, imperial: false, locale: ru) == "2 мм", "показано то же, что уходит: 2,03 → 2 мм")
// Допуск, введённый в дюймах так, как он показан, — в норме для каждого вида.
for kind in AcceptanceMeasureKind.allCases {
    let shown = AcceptanceMeasure.format(mm: kind.toleranceMm, perMeter: kind.perMeter, imperial: true, locale: en)
        .replacingOccurrences(of: "/ft", with: "")
    let typed = AcceptanceMeasure.parse(shown, perMeter: kind.perMeter, imperial: true)
    check(typed.map { AcceptanceMeasure.ok(deviationMm: $0, toleranceMm: kind.toleranceMm) } ?? false, "показанный допуск в дюймах — в норме: \(kind.rawValue) \(shown)")
}
check(AcceptanceMeasure.format(mm: 0.5, imperial: false, locale: ru, mmLabel: "mm") == "0,50 mm", "подпись единицы снаружи")

print("Acceptance tests passed: \(passed)")
