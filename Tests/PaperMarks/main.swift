import Foundation

// Где на снимке строка сметы, и сколько стоит забытое.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func piece(_ text: String, _ x: Double, _ y: Double, _ width: Double = 0.2) -> PaperText { PaperText(text: text, box: .init(x: x, y: y, width: width, height: 0.02)) }

check(PaperMarks.numbers("Штукатурка 58 м² 900 52 200").contains(52_200) && PaperMarks.numbers("52900,50 ₽").contains(52_900.5) && PaperMarks.numbers("1 250 000").contains(1_250_000), "числа с пробелами и запятой: \(PaperMarks.numbers("Штукатурка 58 м² 900 52 200"))")
check(PaperMarks.stems("Штукатурка стен по маякам").isSuperset(of: PaperMarks.stems("штукатурки стены")) || !PaperMarks.stems("штукатурки стены").isDisjoint(with: PaperMarks.stems("Штукатурка стен по маякам")), "окончания не мешают")

let page = [
    piece("Смета на ремонт", 0.1, 0.05), piece("Штукатурка стен по маякам", 0.1, 0.20), piece("58 м²", 0.55, 0.203, 0.08), piece("900", 0.67, 0.199, 0.05), piece("52 200", 0.8, 0.201, 0.08),
    piece("Грунтовка стен", 0.1, 0.25), piece("58 м²", 0.55, 0.251, 0.08), piece("60", 0.67, 0.25, 0.05), piece("3 480", 0.8, 0.25, 0.08),
    piece("Паркет, укладка", 0.1, 0.30), piece("18 м²", 0.55, 0.30, 0.08), piece("2 600", 0.67, 0.30, 0.05), piece("46 800", 0.8, 0.30, 0.08),
    piece("Покраска стен в два слоя", 0.1, 0.35), piece("58", 0.55, 0.35, 0.08), piece("380", 0.67, 0.35, 0.05), piece("22 040", 0.8, 0.35, 0.08),
    piece("Итого", 0.1, 0.45), piece("124 520", 0.8, 0.45, 0.08),
]
let rows = PaperMarks.rows(page.shuffled())
check(rows.count == 6, "шесть строк: \(rows.map(\.text))")
let plaster = rows.first { $0.text.contains("Штукатурка") }!
check(plaster.text.hasPrefix("Штукатурка") && plaster.text.hasSuffix("52 200") && plaster.box.x == 0.1 && abs(plaster.box.width - 0.78) < 0.001, "строка целиком слева направо: \(plaster)")
typealias W = PaperMarks.Wanted
let found = PaperMarks.find([W(name: "Штукатурка стен по маякам", values: [58, 900, 52_200]), W(name: "Паркет, укладка", values: [18, 2_600, 46_800]), W(name: "Покраска стен", values: [58, 380]),
                             W(name: "Монтаж дверей", values: [3, 4_500]), W(name: "Штукатурка откосов", values: [12, 750])], pages: [[], page])
check(found.map(\.index) == [0, 1, 2] && found.allSatisfy { $0.page == 1 }, "нашли своё, чужого не отметили: \(found.map(\.index))")
check(found[0].box.middle < found[1].box.middle && found[1].box.middle < found[2].box.middle, "каждая — на своей строке")
check(PaperMarks.find([W(name: "Стен", values: [])], pages: [page]).count <= 1 && PaperMarks.find([], pages: [page]).isEmpty && PaperMarks.find([W(name: "Паркет", values: [])], pages: []).isEmpty, "пусто и коротко")

// Забытое с ценой: по объёмам этой же сметы.
let volumes = WorkVolumes([("Штукатурка стен по маякам", "м²", 120), ("Стяжка полусухая", "м²", 40), ("Плитка на пол и стены", "м²", 28), ("Ламинат", "м²", 34), ("Покраска стен", "м²", 90), ("Демонтаж плитки", "м²", 20), ("Розетки", "шт", 12)])
check(volumes.floor == 40 && volumes.walls == 120 && volumes.tile == 28 && volumes.laminate == 34 && volumes.hasDemolition, "объёмы: \(volumes)")
func price(_ title: String, factor: Double = 1) -> Double { ForgottenWorks.price(title, volumes: volumes, factor: factor) ?? -1 }
check(price("Вывоз мусора") > 15_000 && price("Вывоз мусора") < 45_000, "вывоз: \(price("Вывоз мусора"))")
check(price("Гидроизоляция санузла") > 4_000 && price("Гидроизоляция санузла") < 12_000, "гидроизоляция — на пол санузла, а не на всю плитку: \(price("Гидроизоляция санузла"))")
check(price("Плинтус и порожки") > 10_000 && price("Затирка швов") == 5_000 && price("Электрощит с автоматами и УЗО") == 29_000, "плинтус, затирка, щит: \(price("Плинтус и порожки")) \(price("Затирка швов")) \(price("Электрощит с автоматами и УЗО"))")
check(price("Грунтовка", factor: 0.7) < price("Грунтовка"), "в городе дешевле — и здесь дешевле")
check(ForgottenWorks.price("Авторский надзор", volumes: volumes) == nil && ForgottenWorks.price("Вывоз мусора", volumes: WorkVolumes([])) == nil, "не знаем — цены нет")
let list = ForgottenWorks.list(["Вывоз мусора", "вывоз мусора", "Авторский надзор"], volumes: volumes)
check(list.count == 2 && ForgottenWorks.total(list) == price("Вывоз мусора"), "повтор — одной строкой, без цены в сумму не входит")
for title in ["Грунтование стен и потолков", "Гидроизоляция санузла", "Затирка швов", "Подложка под напольное покрытие", "Вывоз мусора", "Шпаклёвка под покраску", "Электрощит с автоматами и УЗО", "Демпферная лента"] {
    check(price(title) > 0, "проверка сметы: «\(title)» с ценой")
}

print(failures == 0 ? "paper marks tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
