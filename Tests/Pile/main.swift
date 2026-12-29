import Foundation

// «Сколько кубов в куче»: формы, откос, машины, сверка с накладной.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func near(_ a: Double, _ b: Double, _ share: Double = 0.02) -> Bool { abs(a - b) <= max(abs(b) * share, 0.005) }
let sand = PileMaterial.at(0), gravel = PileMaterial.at(1)

// Самосвал 10 м³ песка: конус с откосом 34° — подошва около 5,1 м, обойти ≈ 16 м.
var ten = PileCount(shape: .round, around: 1)
let r10 = pow(10 * 3 / (Double.pi * tan(34 * Double.pi / 180)), 1.0 / 3)
ten.around = 2 * .pi * r10
check(near(ten.volume(sand), 10), "10 м³ песка: \(ten.volume(sand))")
check(ten.around > 14 && ten.around < 17, "обойти 10 м³ — около 15 м: \(ten.around)")
check(ten.natural(sand) > 1.4 && ten.natural(sand) < 1.8, "высота такой кучи — около 1,6 м: \(ten.natural(sand))")
check(near(ten.tons(sand), 16), "10 м³ песка — 16 т")
check(ten.volume(gravel) > ten.volume(sand), "щебень ложится круче — в том же круге его больше")

// Знают высоту — считаем по ней.
var known = ten; known.height = ten.natural(sand) / 2
check(near(known.volume(sand), 5), "вдвое ниже — вдвое меньше")

// То же тело, что умеет скан: конус, посчитанный сеткой, и формула сходятся.
var verts: [P3] = [], tris: [(Int, Int, Int)] = []
let n = 81, side = 7.0, R = ten.span / 2, H = ten.natural(sand)
for j in 0..<n { for i in 0..<n {
    let x = -side / 2 + side * Double(i) / Double(n - 1), z = -side / 2 + side * Double(j) / Double(n - 1)
    verts.append(P3(x: x, y: max(0, H * (1 - (x * x + z * z).squareRoot() / R)), z: z))
} }
for j in 0..<(n - 1) { for i in 0..<(n - 1) { let a = j * n + i; tris.append((a, a + n, a + 1)); tris.append((a + 1, a + n, a + n + 1)) } }
if let heap = MeshMeasure.heap(verts, triangles: tris, seed: P2(x: 0, z: 0)) {
    check(near(heap.volume, ten.volume(sand), 0.06), "скан и обход сходятся: \(heap.volume) и \(ten.volume(sand))")
} else { check(false, "куча на сетке найдена") }

// Длинная: короткая превращается в круглую, стороны можно назвать наоборот.
let roundish = PileCount(shape: .long, length: 4, width: 4), circle = PileCount(shape: .round, around: 4 * .pi)
check(near(roundish.volume(sand), circle.volume(sand)), "длина равна ширине — это круглая")
check(near(PileCount(shape: .long, length: 3, width: 6).volume(sand), PileCount(shape: .long, length: 6, width: 3).volume(sand)), "длина и ширина местами")
check(near(PileCount(shape: .long, length: 3, width: 6).natural(sand), PileCount(shape: .long, length: 6, width: 3).natural(sand)), "и высота та же")
check(PileCount(shape: .long, length: 9, width: 3).volume(sand) > PileCount(shape: .long, length: 6, width: 3).volume(sand), "длиннее — больше")

// Кузов и яма.
check(near(PileCount(shape: .truck, length: 4.5, width: 2.3, height: 1).volume(sand), 10.35), "кузов — три размера")
let pit = PileCount.start(.pit)
check(near(pit.volume(sand), 18) && near(pit.hauled(sand), 22.5), "яма 18 м³, вывезти 22,5: \(pit.hauled(sand))")
check(near(PileCount.start(.truck).hauled(sand), PileCount.start(.truck).volume(sand)), "в кузове уже рыхлое")
check(PileCount(shape: .round, around: 0).volume(sand) == 0, "нет кучи — ноль")
for shape in PileCount.Shape.allCases { check(PileCount.start(shape).shape == shape && PileCount.start(shape).volume(sand) > 0.5, "начало \(shape)") }

// Накладная.
check(PileDelivery(ordered: 10, counted: 9, tolerance: PileCount.Shape.round.tolerance) == .matches, "в пределах точности — сошлось")
if case .short(let gap) = PileDelivery(ordered: 10, counted: 7.5, tolerance: 0.15) { check(near(gap, 2.5), "не хватает 2,5") } else { check(false, "недовоз виден") }
if case .short = PileDelivery(ordered: 10, counted: 9, tolerance: PileCount.Shape.truck.tolerance) {} else { check(false, "кузов меряют точнее") }
if case .extra(let more) = PileDelivery(ordered: 5, counted: 7, tolerance: 0.15) { check(near(more, 2), "больше на 2") } else { check(false, "больше заказанного") }
check(PileDelivery(ordered: 0, counted: 7, tolerance: 0.15) == .matches, "накладной нет — не сверяем")
check(PileCount.steps(12) == 17 && PileCount.steps(0) == 0, "шаги")

check(PileMaterial.all.prefix(5).map(\.id) == ["sand", "gravel", "soil", "debris", "snow"], "порядок материалов хранится на телефоне")
check(PileMaterial.at(-1).id == "sand" && PileMaterial.at(99).id == "black", "номер вне списка")
check(PileMaterial.all.allSatisfy { $0.angle > 25 && $0.angle < 45 && $0.density > 0.2 && $0.density < 2 }, "числа похожи на правду")


// Обход: кольцо зажигается по дороге и замыкается, прыжок в сторону круга не добавляет.
var trail = CircleTrail()
for step in 0...30 { trail.add(Double(step) * 6 * .pi / 180) }
check(near(trail.share, 0.5, 0.08) && !trail.isClosed, "полкруга: \(trail.share)")
for step in 30...60 { trail.add(Double(step) * 6 * .pi / 180) }
check(trail.isClosed && trail.share == 1, "круг замкнулся: \(trail.share)")
var jump = CircleTrail()
jump.add(0); jump.add(.pi)
check(jump.share < 0.1, "отвернули телефон — это не обход")
var behind = CircleTrail()
for step in 0...60 { behind.add(-Double(step) * 6 * .pi / 180) }
check(behind.isClosed, "в другую сторону — тоже круг")

// Точки по низу: круг даёт тот же конус, что обход рулеткой; вытянутая подошва — вал.
let ring = (0..<24).map { P2(x: ten.span / 2 * cos(Double($0) / 24 * 2 * .pi) + 3, z: ten.span / 2 * sin(Double($0) / 24 * 2 * .pi) - 1) }
if let round = PileOutline.heap(ring, angle: sand.angle) {
    check(near(round.volume, 10, 0.07), "10 м³ по точкам: \(round.volume)")
    check(near(round.height, ten.natural(sand), 0.06), "и высота та же: \(round.height)")
} else { check(false, "по точкам посчитали") }
let long = [P2(x: 0, z: 0), P2(x: 8, z: 0), P2(x: 8, z: 3), P2(x: 0, z: 3)]
if let ridge = PileOutline.heap(long, angle: 34) { check(ridge.volume > 9 && ridge.volume < 13 && near(ridge.area, 24, 0.05), "вал 8 × 3: \(ridge)") } else { check(false, "вал") }
check(PileOutline.heap([P2(x: 0, z: 0), P2(x: 0.1, z: 0)], angle: 34) == nil, "двух точек мало")
check(near(PileOutline.area(long), 24), "площадь по краю")
let mixed = [ring[5], ring[0], ring[17], ring[11], ring[20], ring[8], ring[2], ring[14]]
check(near(PileOutline.area(PileOutline.ordered(mixed)), 0.9 * PileOutline.area(ring), 0.06), "точки вразнобой — тот же круг")

// Золотая сетка лежит на песке и не вылезает за подошву; купол по точкам — тоже сетка.
if let heap = MeshMeasure.heap(verts, triangles: tris, seed: P2(x: 0, z: 0)) {
    let net = PileNet.lines(verts, triangles: tris, toe: heap.toe)
    check(net.count > 14, "линий хватает: \(net.count)")
    let all = net.flatMap { $0 }, top = all.map(\.y).max() ?? 0
    check(near(top, H, 0.12), "сетка доходит до верхушки: \(top) из \(H)")
    check(all.allSatisfy { ($0.x * $0.x + $0.z * $0.z).squareRoot() < R * 1.2 }, "и не лежит на земле вокруг")
} else { check(false, "куча есть") }
check(PileNet.dome(ring, ground: -1.4, angle: 34).flatMap { $0 }.map(\.y).max().map { near($0, -1.4 + ten.natural(sand), 0.1) } == true, "купол по точкам")
var soup = PileSoup()
soup.add(verts, faces: tris, around: P2(x: 0, z: 0), inside: 2)
check(!soup.isEmpty && soup.triangles.count < tris.count && soup.vertices.count < verts.count, "далёкое отбросили")
check(soup.triangles.allSatisfy { $0.0 < soup.vertices.count && $0.1 < soup.vertices.count && $0.2 < soup.vertices.count }, "номера точек пересчитаны")

// Камера точнее размеров; яму засыпают с запасом на утрамбовку.
var shot = PileCount.start(.round); shot.scanned = 4.2
check(shot.volume(sand) == 4.2 && shot.tolerance == 0.1 && near(shot.tons(sand), 6.72), "сняли — считаем по съёмке")
check(near(PileCount.start(.pit).fill(gravel), 23.4), "18 м³ ямы — 23,4 м³ щебня: \(PileCount.start(.pit).fill(gravel))")

// Накладная по фото: число у единицы, цена сходится с суммой, тонны — в кубы.
let bill = Waybill.read(["ООО «Карьер» ИНН 2310000000", "Товарная накладная № 118 от 24.12.2026", "1 Песок карьерный 5,0 м3 1 800,00 9 000,00", "Итого 9 000,00"])
check(bill?.quantity == 5 && bill?.unit == .cubic && bill?.price == 1800, "песок 5 м³ по 1800: \(String(describing: bill))")
let after = Waybill.read(["Щебень 20-40 м³ 10 2100 21000"])
check(after?.quantity == 10 && after?.price == 2100, "число после единицы: \(String(describing: after))")
let tons = Waybill.read(["Кол-во Цена Сумма", "Щебень гранитный 7,5т 1200-00 9000-00"])
check(tons?.unit == .ton && tons?.quantity == 7.5 && tons?.price == 1200, "слипшиеся тонны: \(String(describing: tons))")
check(tons.flatMap { $0.cubes(density: 1.5) } == 5 && tons.flatMap { $0.cubePrice(density: 1.5) } == 1800, "7,5 т — 5 м³ по 1800")
let taxed = Waybill.read(["Песок 10 куб.м 1000 10000 20% 2000 12000"])
check(taxed?.quantity == 10 && taxed?.price == 1000, "НДС рядом не мешает: \(String(describing: taxed))")
let truck = Waybill.read(["Кузов 20 м3", "Песок речной 12 м3 1500 18000"])
check(truck?.quantity == 12, "кузов — не груз: \(String(describing: truck))")
check(Waybill.read(["Спасибо за покупку", "Тел. 8 900 000-00-00"]) == nil, "не накладная — не выдумываем")
check(Waybill.read(["Труба 57×3,5 44 шт 1300 57200"], wants: [.piece])?.quantity == 44, "штуки — для счёта труб")
let split = Waybill.read(["Песок м³ 5 900,00 4 500,00"])
check(split?.quantity == 5 && split?.price == 900, "пять по 900, а не 5 900: \(String(describing: split))")
check(Waybill.read(["Кирпич шт 1 250 18,00 22 500,00"], wants: [.piece]).map { $0.quantity == 1_250 && $0.price == 18 } == true, "а здесь — тысяча с пробелом")
check(Waybill.read(["Кирпич 1 250 шт"], wants: [.piece])?.quantity == 1_250 && Waybill.read(["Кирпич 1 250 шт 18,00 22 500,00"], wants: [.piece])?.price == 18, "тысячи — и перед единицей")
check(Waybill.read(["Арматура 12 100 шт"], wants: [.piece])?.quantity == 100, "диаметр — не тысячи")
check(Waybill.read(["Песок м³ 5 900,00"])?.quantity == 5 && Waybill.read(["Песок 5900 м³"]) == nil, "без суммы — меньшее; 5 900 кубов частный дом не везёт")
let short = PileShortage(ordered: 5, counted: 4.2, tolerance: 0.1, cubePrice: 1800)
check(short.map { near($0.cubes, 0.8) && near($0.money ?? 0, 1440) } == true, "не довезли 0,8 — это 1440 ₽: \(String(describing: short))")
check(PileShortage(ordered: 5, counted: 4.7, tolerance: 0.1, cubePrice: 1800) == nil, "в пределах точности — не обвиняем")


// Рамка вокруг вещи: кресло 78 × 82 × 74 под углом, с парой прицепившихся точек.
var chairPoints: [P3] = []
for i in 0...20 { for j in 0...20 { for k in 0...20 where [i, j, k].contains(where: { $0 == 0 || $0 == 20 }) {
    let u = (Double(i) / 20 - 0.5) * 0.82, w = (Double(j) / 20 - 0.5) * 0.78, a = 27.0 * Double.pi / 180
    chairPoints.append(P3(x: 1 + u * cos(a) - w * sin(a), y: -0.3 + Double(k) / 20 * 0.74, z: 2 + u * sin(a) + w * cos(a)))
} } }
let clean = ItemBox(chairPoints)
check(clean.map { near($0.length, 0.82) && near($0.width, 0.78) && near($0.height, 0.74) } == true, "кресло измерено: \(String(describing: clean))")
check(clean.map { near($0.base.x, 1) && near($0.base.z, 2) && near($0.base.y, -0.3, 0.05) } == true, "рамка стоит там, где вещь")
let stray = ItemBox(chairPoints + [P3(x: 4, y: 1, z: 2), P3(x: 1, y: 3, z: 2)])
check(stray.map { near($0.length, 0.82, 0.03) && near($0.height, 0.74, 0.03) } == true, "одинокие точки размер не раздувают: \(String(describing: stray))")
check(clean?.corners.count == 8 && ItemBox.edges.count == 12, "углы и рёбра")
if let box = clean { for (a, b) in ItemBox.labels { let long = (box.corners[b] - box.corners[a]).length; check(near(long, box.length) || near(long, box.width) || near(long, box.height), "подпись у своей стороны") } }
check(ItemBox([P3(x: 0, y: 0, z: 0)]) == nil, "из одной точки размера нет")


// Похожие вещи: новый сервер — с размерами и магазином, прежний — только ссылка и цена.
let mine = (length: 0.82, width: 0.78, height: 0.74)
let goods = SimilarGoods.read(Data(#"{"items":[{"sources":[{"title":"Кресло Осло","url":"https://www.ozon.ru/product/1","price":19400},{"title":"Кресло Норд","url":"https://hoff.ru/nord","price":14900,"shop":"Hoff","width":76,"depth":80,"height":82},{"title":"Точно такое","url":"https://divan.ru/x","price":21000,"width":82,"depth":78,"height":74},{"title":"Дубль","url":"https://hoff.ru/nord","price":14900},{"title":"Без цены","url":"https://a.ru","price":0},{"title":7}]}]}"#.utf8), like: mine)
check(goods.map(\.title) == ["Точно такое", "Кресло Норд", "Кресло Осло"], "ближе по размеру — выше: \(goods.map(\.title))")
check(goods[1].size == "76 × 80 × 82 см" && goods[2].size == nil && goods[2].shopName == "ozon.ru" && goods[1].shopName == "Hoff", "размер и магазин — как написано: \(goods[1].size ?? "")")
check(SimilarGoods.gap(goods[0], mine) == 0 && SimilarGoods.gap(goods[1], mine) == 8, "разница в сантиметрах")
check(SimilarGoods.words(mine) == "82 × 78 × 74 см" && SimilarGoods.read(Data("нет".utf8)).isEmpty, "слова запроса и пустой ответ")
check(SimilarGoods.date(Data(#"{"updatedAt":"2026-12-26T10:00:00Z","items":[]}"#.utf8)) == Date(timeIntervalSince1970: 1_798_279_200) && SimilarGoods.date(Data("нет".utf8)) == nil, "дата поиска")

// Куча из камеры: форма для рисунка, кубы — из съёмки.
let ringShot = (0..<16).map { i in P2(x: 3 + 2 * cos(Double(i) / 16 * 2 * .pi), z: 1 + 2 * sin(Double(i) / 16 * 2 * .pi)) }
let sandShot = PileCount.shot(toe: ringShot, volume: 4.2, height: 1.3, pit: false)
check(sandShot?.shape == .round && near(sandShot?.volume(PileMaterial.at(0)) ?? 0, 4.2) && near(sandShot?.tolerance ?? 0, 0.1), "сняли камерой — кубы оттуда")
let dots = PileCount.shot(toe: ringShot, volume: nil, height: nil, pit: false)
let cone = Double.pi * 4 * (2 * tan(34 * Double.pi / 180)) / 3
check(dots.map { near($0.volume(PileMaterial.at(0)), cone, 0.35) && near($0.tolerance, 0.15) && $0.isShot } == true, "по точкам — конус: \(dots?.volume(PileMaterial.at(0)) ?? 0) из \(cone)")
check((dots?.volume(PileMaterial.at(1)) ?? 0) > (dots?.volume(PileMaterial.at(0)) ?? 0), "щебень ложится круче — его больше")
let ditch = PileCount.shot(toe: [P2(x: 0, z: 0), P2(x: 6, z: 0), P2(x: 6, z: 2), P2(x: 0, z: 2)], volume: nil, height: nil, pit: true)
check(ditch.map { $0.shape == .pit && near($0.length, 6) && near($0.width, 2) && !$0.isShot } == true, "яма точками — площадь, глубину впишут")
check(PileCount.shot(toe: [P2(x: 0, z: 0)], volume: 1, height: 1, pit: false) == nil, "одной точки мало")

// Бумага снята косо: строки собираются по соседям.
let paper: [Waybill.Label] = [
    .init(text: "10", x: 0.55, y: 0.315, height: 0.02), .init(text: "Песок речной", x: 0.1, y: 0.300, height: 0.02), .init(text: "м3", x: 0.45, y: 0.311, height: 0.02),
    .init(text: "1 200,00", x: 0.7, y: 0.320, height: 0.02), .init(text: "12 000,00", x: 0.9, y: 0.327, height: 0.02),
    .init(text: "Товар", x: 0.1, y: 0.26, height: 0.02), .init(text: "Цена", x: 0.7, y: 0.279, height: 0.02), .init(text: "Итого", x: 0.1, y: 0.34, height: 0.02)]
check(Waybill.rows(paper) == ["Товар Цена", "Песок речной м3 10 1 200,00 12 000,00", "Итого"], "строки таблицы: \(Waybill.rows(paper))")
check(Waybill.read(Waybill.rows(paper)).map { $0.quantity == 10 && $0.price == 1200 } == true, "накладная целиком")

print(failures == 0 ? "pile tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
