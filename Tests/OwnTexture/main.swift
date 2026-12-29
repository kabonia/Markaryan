import Foundation

// «Добавить своё»: размеры на выбор, рамка на фото, ровный свет, стык без шва, шов плитки, цвет краски.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func same<T: Equatable>(_ a: T, _ b: T, _ message: String) { check(a == b, "\(message): \(a) ≠ \(b)") }
func near(_ a: Double, _ b: Double, _ by: Double, _ message: String) { check(abs(a - b) <= by, "\(message): \(a) ≠ \(b)") }

// MARK: Что добавляют
for kind in OwnKind.allCases {
    check(!kind.title.isEmpty && !kind.button.isEmpty && !kind.hint.isEmpty, "\(kind): слова")
    if kind == .paint { check(kind.sizes.isEmpty, "у краски нет размера"); continue }
    check(kind.sizes.count >= 2, "\(kind): есть из чего выбрать")
    same(Set(kind.sizes.map(\.title)).count, kind.sizes.count, "\(kind): размеры не повторяются")
    check(kind.sizes.allSatisfy { $0.width >= 5 && $0.height >= 5 && $0.width <= 400 && $0.height <= 400 }, "\(kind): настоящие размеры")
}
same(OwnKind.wallTile.own(15, 15).edge, .joint, "своя плитка — тоже со швом")
same(OwnKind.wallpaper.own(70, 70).edge, .soft, "свой рулон — без шва")
same(OwnKind.allCases.filter { $0.surface == .floor }, [.laminate, .floorTile, .carpet], "на пол")

// MARK: Рамка
let square = OwnCrop().rect(photo: 4000, 3000, ratio: 1)
same([square.x, square.y, square.width, square.height], [500, 0, 3000, 3000], "квадрат из середины")
let tile = OwnCrop().rect(photo: 4000, 3000, ratio: 0.5)
same([tile.x, tile.y, tile.width, tile.height], [1250, 0, 1500, 3000], "плитка 30×60 целиком, не сплющена")
let close = OwnCrop(zoom: 2).rect(photo: 3000, 3000, ratio: 1)
same([close.x, close.width], [750, 1500], "вдвое ближе")
let far = OwnCrop(zoom: 2, x: 9, y: -9).rect(photo: 3000, 3000, ratio: 1)
check(far.x == 0 && far.y == 1500, "за край фото рамка не выходит")
let held = OwnCrop(zoom: 2, x: 9, y: -9).held(photo: 3000, 3000, ratio: 1)
near(held.x, 0.5, 1e-9, "сдвиг остановился у края"); near(held.y, -0.5, 1e-9, "и снизу")
same(held.held(photo: 3000, 3000, ratio: 1), held, "второй раз ничего не меняет")
same(OwnCrop(zoom: 0.1).held(photo: 3000, 2000, ratio: 1).zoom, 1, "меньше рамки фото не бывает")

// MARK: Свет
func picture(_ w: Int, _ h: Int, _ color: (Int, Int) -> (Double, Double, Double)) -> OwnPixels {
    var data = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let c = color(x, y), i = (y * w + x) * 4
        data[i] = UInt8(min(255, max(0, c.0))); data[i + 1] = UInt8(min(255, max(0, c.1))); data[i + 2] = UInt8(min(255, max(0, c.2)))
    } }
    return OwnPixels(width: w, height: h, data: data)
}
func gray(_ p: OwnPixels, _ x: Int, _ y: Int) -> Double { Double(p.data[(y * p.width + x) * 4]) }

// Слева светлее, справа темнее — от окна.
var slope = picture(200, 160) { x, _ in let v = 200 - Double(x) * 0.5; return (v, v, v) }
slope.evenLight()
check(abs(gray(slope, 5, 80) - gray(slope, 194, 80)) < 14, "свет стал ровным: \(gray(slope, 5, 80)) и \(gray(slope, 194, 80))")
// Рисунок остаётся: полосы как были.
var stripes = picture(200, 160) { x, _ in let v = (x / 10) % 2 == 0 ? 210.0 : 90.0; return (v, v, v) }
let before = stripes
stripes.evenLight()
check(abs(gray(stripes, 5, 80) - gray(before, 5, 80)) < 12 && abs(gray(stripes, 15, 80) - gray(before, 15, 80)) < 12, "рисунок не тронут")
var tiny = picture(4, 4) { _, _ in (10, 20, 30) }
tiny.evenLight()
same(tiny, picture(4, 4) { _, _ in (10, 20, 30) }, "крошечная картинка — как есть")

// MARK: Без шва
let wave = picture(220, 220) { x, y in let v = 128 + 90 * sin(Double(x) / 23) + 25 * cos(Double(y) / 17); return (v, v, v) }
let soft = wave.seamless(200, 200)
same([soft.width, soft.height, soft.data.count], [200, 200, 160_000], "размер куска")
let jump = (0..<200).map { abs(gray(soft, 199, $0) - gray(soft, 0, $0)) }.max()!, step = (0..<200).map { abs(gray(wave, 199, $0) - gray(wave, 200, $0)) }.max()!
check(jump <= step + 6, "справа налево — без скачка: \(jump) при шаге \(step)")
let drop = (0..<200).map { abs(gray(soft, $0, 199) - gray(soft, $0, 0)) }.max()!
check(drop <= 8, "сверху вниз — без скачка: \(drop)")
same(gray(soft, 150, 150), gray(wave, 150, 150), "середина не тронута")
let plain = picture(200, 200) { x, y in (Double(x), Double(y), 0) }
same(plain.seamless(200, 200), plain, "лишней полосы нет — картинка как есть")
same(plain.seamless(300, 300), plain, "просят больше, чем есть, — как есть")

// MARK: Швы
var tiled = picture(600, 600) { _, _ in (100, 100, 100) }
tiled.border(.joint, widthCM: 30, heightCM: 60)
check(gray(tiled, 0, 300) > 200 && gray(tiled, 599, 300) > 200 && gray(tiled, 300, 0) > 200, "шов по краям")
same(gray(tiled, 300, 300), 100, "внутри плитка")
same((0..<600).filter { gray(tiled, $0, 300) > 200 }.count, 6, "шов 3 мм на 30 см")
var plank = picture(190, 1280) { _, _ in (160, 160, 160) }
plank.border(.gap, widthCM: 19, heightCM: 128)
same(gray(plank, 0, 600), 80, "щель доски темнее")
var bare = picture(50, 50) { _, _ in (9, 9, 9) }
bare.border(.soft, widthCM: 53, heightCM: 53)
same(gray(bare, 0, 0), 9, "у обоев шва нет")

let rows = picture(10, 90) { _, y in y < 2 ? (20, 20, 20) : (100, 100, 100) }.staggered(3)
same([rows.width, rows.height], [30, 90], "три доски рядом")
check(gray(rows, 5, 0) < 30 && gray(rows, 15, 0) > 80 && gray(rows, 25, 0) > 80, "торцы не в линию")
check(gray(rows, 15, 60) < 30 && gray(rows, 25, 30) < 30, "сдвиг на треть")
same(plain.staggered(1), plain, "один ряд — как есть")

// MARK: Цвет
let half = picture(100, 100) { x, _ in x < 50 ? (255, 0, 0) : (0, 128, 255) }
same(half.color(x: 0.2, y: 0.5), "#FF0000", "цвет слева")
same(half.color(x: 0.8, y: 0.5), "#0080FF", "цвет справа")
same(half.color(x: 5, y: -3), "#0080FF", "мимо фото — ближайший край")
var saved = ""
for i in 0..<20 { saved = OwnPaints.adding(.init(hex: String(format: "#0000%02x", i), name: "Цвет \(i);="), to: saved) }
same(OwnPaints.read(saved).count, OwnPaints.limit, "не больше двенадцати")
same(OwnPaints.read(saved).first, .init(hex: "#000013", name: "Цвет 19"), "последний — первым")
saved = OwnPaints.adding(.init(hex: "#00000F", name: "Снова"), to: saved)
same(OwnPaints.read(saved).map(\.hex).filter { $0 == "#00000F" }.count, 1, "тот же цвет не повторяется")
check(OwnPaints.read("мусор;#12;#GGGGGG=а;=;").isEmpty, "сломанная запись не мешает")

if failures > 0 { print("OwnTexture: ошибок \(failures)"); exit(1) }
print("OwnTexture: всё верно")
