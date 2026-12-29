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
let doubt = PaperMarks.find([W(name: "Штукатурка стен по маякам", values: [64]), W(name: "Паркет, укладка", values: [18])], pages: [page])
check(doubt.map(\.hasNumber) == [false, true], "строка похожа, а числа в ней нет — так и скажем: \(doubt)")
check(PaperMarks.find([W(name: "Стен", values: [])], pages: [page]).count <= 1 && PaperMarks.find([], pages: [page]).isEmpty && PaperMarks.find([W(name: "Паркет", values: [])], pages: []).isEmpty, "пусто и коротко")

// Забытое с ценой: по объёмам этой же сметы.
let volumes = WorkVolumes([("Штукатурка стен по маякам", "м²", 120), ("Стяжка полусухая", "м²", 40), ("Плитка на пол и стены", "м²", 28), ("Ламинат", "м²", 34), ("Покраска стен", "м²", 90), ("Демонтаж плитки", "м²", 20), ("Розетки", "шт", 12)])
check(volumes.floor == 40 && volumes.walls == 120 && volumes.tile == 28 && volumes.laminate == 34 && volumes.hasDemolition, "объёмы: \(volumes)")
func price(_ title: String, factor: Double = 1) -> Double { ForgottenWorks.price(title, volumes: volumes, factor: factor) ?? -1 }
check(price("Вывоз мусора") > 15_000 && price("Вывоз мусора") < 45_000, "вывоз: \(price("Вывоз мусора"))")
check(price("Гидроизоляция санузла") > 4_000 && price("Гидроизоляция санузла") < 12_000, "гидроизоляция — на пол санузла, а не на всю плитку: \(price("Гидроизоляция санузла"))")
check(price("Плинтус и порожки") > 10_000 && price("Затирка швов") == 5_000 && price("Электрощит с автоматами и УЗО") == 29_000, "плинтус, затирка, щит: \(price("Плинтус и порожки")) \(price("Затирка швов")) \(price("Электрощит с автоматами и УЗО"))")
check(price("Грунтовка", factor: 0.7) < price("Грунтовка"), "в городе дешевле — и здесь дешевле")
// Дорогой ремонт, город и «+10 % ко всем» — как в смете комнат.
do {
    let line = WorkPricer(tier: .premium, laborFactor: 0.8, materialsFactor: 1.1, overrides: [:]).line(WorkQuantity(code: "rough.screed.semidry", quantity: 40), id: "", roomID: UUID(), room: "")!
    check(ForgottenWorks.price("Стяжка", volumes: volumes, tier: .premium, factor: 0.8, materials: 1.1) == (line.total / 100).rounded() * 100, "стяжка в дорогом ремонте: \(line.total)")
    let raised = ["rough.screed.semidry": WorkPriceOverride(code: "rough.screed.semidry", title: "", unit: "м²", labor: nil, material: nil, share: 1.1)]
    check((ForgottenWorks.price("Стяжка", volumes: volumes, overrides: raised) ?? 0) > price("Стяжка"), "поправка действует и здесь")
}
check(ForgottenWorks.price("Авторский надзор", volumes: volumes) == nil && ForgottenWorks.price("Вывоз мусора", volumes: WorkVolumes([])) == nil, "не знаем — цены нет")
let list = ForgottenWorks.list(["Вывоз мусора", "вывоз мусора", "Авторский надзор"], volumes: volumes)
check(list.count == 2 && ForgottenWorks.total(list) == price("Вывоз мусора"), "повтор — одной строкой, без цены в сумму не входит")
// «щит» внутри «защиты» — не электрощит; порожки — не плинтус вокруг квартиры.
let flat = WorkVolumes([("Ламинат", "м²", 54)])
check(ForgottenWorks.price("Защита пола и лифта плёнкой", volumes: flat) == 4_900 && ForgottenWorks.price("Укрывная плёнка от мусора", volumes: flat) == 4_900, "защита пола: \(ForgottenWorks.price("Защита пола и лифта плёнкой", volumes: flat) ?? -1)")
check(ForgottenWorks.price("Автоматы защиты и УЗО", volumes: flat) == 29_000, "автоматы защиты — щит, а не плёнка")
check(ForgottenWorks.price("Порожки и стыки", volumes: flat) == nil && (ForgottenWorks.price("Плинтус напольный", volumes: flat) ?? 0) > 0, "сколько порожков, по площади не узнать")
// Одна площадь двумя строками — один раз.
let twice = WorkVolumes([("Стяжка полусухая", "м²", 54), ("Наливной пол", "м²", 54), ("Плитка на пол", "м²", 28), ("Затирка плитки", "м²", 28), ("Подложка под ламинат", "м²", 26), ("Укладка ламината", "м²", 26)])
check(twice.floor == 54 && twice.tile == 28 && twice.laminate == 26, "площади не удвоились: \(twice)")
check(WorkVolumes([("Плитка на клей", "м²", 28), ("Укладка плитки с затиркой", "м²", 12)]).tile == 40, "клей и затирка внутри работы — всё равно плитка")
check(WorkVolumes([("плитка Tiling", "sq m", 28), ("плитка 铺砖", "平方米", 5), ("потолок Ceiling painting", "sq m", 50)]) == WorkVolumes([("Плитка", "м²", 33)]), "смета на другом языке: вид работы — по‑русски")
// Строка — одна работа: «под покраску» — это для чего, а не что.
let painted = WorkVolumes([("Шпаклёвка стен под покраску", "м²", 100), ("Покраска стен в два слоя", "м²", 100), ("Шпаклёвка и покраска потолка", "м²", 40), ("Шлифовка стен после шпаклёвки", "м²", 100)])
check(painted.walls == 100 && painted.paint == 100, "шпаклёвка под покраску — не вторая покраска: \(painted)")
check(WorkVolumes([("Поклейка обоев под покраску", "м²", 130), ("Покраска стен", "м²", 130)]).walls == 130 && WorkVolumes([("Поклейка обоев", "м²", 60), ("Покраска обоев", "м²", 60)]).walls == 60, "обои красят — стены те же")
check(WorkVolumes([("Поклейка обоев", "м²", 60), ("Покраска стен", "м²", 40)]).walls == 100, "одни стены в обоях, другие покрашены — складываем")
check(WorkVolumes([("Штукатурка потолка", "м²", 40), ("Штукатурка стен", "м²", 100)]).walls == 100 && WorkVolumes([("Покраска стен и потолков", "м²", 140)]).walls == 140, "потолок — не стены")
let ground = WorkVolumes([("Стяжка под плитку", "м²", 6), ("Укладка плитки", "м²", 28), ("Подготовка пола под ламинат", "м²", 30), ("Укладка паркета", "м²", 20), ("Лакировка паркета", "м²", 20)])
check(ground.tile == 28 && ground.laminate == 20 && ground.floor == 20, "стяжка под плитку — не плитка: \(ground)")
check(ForgottenWorks.list(["Debris removal"], works: ["вывоз мусора"], volumes: volumes).first?.sum == price("Вывоз мусора"), "забытое на другом языке — с ценой")
for what in ["вывоз мусора", "уборка", "гидроизоляция", "грунтовка", "шпаклёвка", "затирка", "подложка", "демпферная лента", "плинтус", "электрощит", "стяжка", "наливной пол", "штукатурка", "демонтаж", "защита пола", "доставка и подъём", "расходники"] {
    check(price("Work " + what) > 0, "вид «\(what)» с ценой")
}
for title in ["Грунтование стен и потолков", "Гидроизоляция санузла", "Затирка швов", "Подложка под напольное покрытие", "Вывоз мусора", "Шпаклёвка под покраску", "Электрощит с автоматами и УЗО", "Демпферная лента"] {
    check(price(title) > 0, "проверка сметы: «\(title)» с ценой")
}

print(failures == 0 ? "paper marks tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
