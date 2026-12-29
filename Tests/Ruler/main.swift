import Foundation

// Рулетка: числа из речи, подпись голосом и «влезет ли», размеры на одном фото без наложений, краска на стену без окон.
var failures = 0
func check(_ ok: Bool, _ name: String) { if !ok { failures += 1; print("FAIL:", name) } }
func near(_ a: Double, _ b: Double, _ gap: Double = 0.001) -> Bool { abs(a - b) <= gap }
func metres(_ text: String, bare: Double = 30) -> [Double] { SpokenSizes(text).lengths(bare: bare).map { ($0.metres * 1000).rounded() / 1000 } }

// MARK: Длины из речи

for (text, wanted) in [
    ("комната четыре на пять", [4.0, 5.0]), ("комната 4 на 5", [4, 5]), ("4x5", [4, 5]), ("3,5 на 4,2 метра", [3.5, 4.2]), ("3.5 × 4.2 м", [3.5, 4.2]),
    ("метр восемьдесят", [1.8]), ("два метра десять", [2.1]), ("2 м 10", [2.1]), ("2 м 10 см", [2.1]), ("два семьдесят", [2.7]), ("2 70 высота", [2.7]),
    ("сто восемьдесят сантиметров", [1.8]), ("180 см", [1.8]), ("1840 мм", [1.84]), ("полтора метра", [1.5]), ("три с половиной на четыре", [3.5, 4]),
    ("400 на 500", [4, 5]), ("three by four and a half", [3, 4.5]), ("cuatro por cinco metros", [4, 5]), ("四米乘五米", [4, 5]), ("двадцать пять сантиметров", [0.25]),
    ("четыре метра на пять метров", [4, 5]), ("окно метр сорок", [1.4]),
] as [(String, [Double])] {
    check(metres(text) == wanted, "\(text): \(metres(text)) != \(wanted)")
}
check(metres("комната 20 квадратных метров") == [] && SpokenSizes("комната 20 квадратных метров").area == 20, "area is not a length")
check(SpokenSizes("комната 18 кв. м").area == 18 && SpokenSizes("room of 18 m2").area == 18, "short area")
check(metres("180", bare: 10) == [1.8] && metres("2", bare: 10) == [2], "bare numbers")
check(metres("") == [] && metres("окно напротив двери") == [], "no numbers")

// MARK: Подпись и вопрос

let rooms: (String) -> Bool = { ["спальню", "спальне", "спальни", "bedroom"].contains($0) }
check(RulerWords.hear("Запиши: ширина ниши под шкаф в спальню", length: 1.84, isRoom: rooms) == .title("Ширина ниши под шкаф"), "title: \(RulerWords.hear("Запиши: ширина ниши под шкаф в спальню", length: 1.84, isRoom: rooms))")
check(RulerWords.hear("это высота подоконника", length: 0.9) == .title("Высота подоконника"), "title without the order")
check(RulerWords.hear("save it as wardrobe niche in the bedroom", length: 1.84, isRoom: rooms) == .title("Wardrobe niche in the"), "english title: \(RulerWords.hear("save it as wardrobe niche in the bedroom", length: 1.84, isRoom: rooms))")
check(RulerWords.hear("запиши пожалуйста", length: 1) == .nothing && RulerWords.hear("", length: 1) == .nothing, "nothing said")
func fits(_ text: String, _ length: Double) -> (String, Double, Double)? {
    if case .fits(let item, let size, let spare) = RulerWords.hear(text, length: length, isRoom: rooms) { return (item, size, spare) }
    return nil
}
let wardrobe = fits("Влезет шкаф 180?", 1.84)
check(wardrobe?.0 == "шкаф" && near(wardrobe?.1 ?? 0, 1.8) && near(wardrobe?.2 ?? 0, 0.04), "wardrobe fits: \(String(describing: wardrobe))")
let sofa = fits("а встанет ли сюда диван два метра десять", 2.0)
check(near(sofa?.2 ?? 0, -0.1), "sofa does not fit: \(String(describing: sofa))")
let fridge = fits("will a 60 cm fridge fit", 0.62)
check(fridge?.0 == "fridge" && near(fridge?.2 ?? 0, 0.02), "fridge: \(String(describing: fridge))")
check(RulerWords.hear("влезет шкаф 180", length: nil) == .title("Влезет шкаф 180"), "no measurement yet")
check(fits("влезет ли шкаф", 1.84) == nil, "no size named")

// MARK: Все размеры на одном фото

let size = CGSize(width: 390, height: 700)
func line(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, _ text: String = "2,30 м") -> PhotoMarks.Line {
    PhotoMarks.Line(id: UUID(), a: CGPoint(x: ax, y: ay), b: CGPoint(x: bx, y: by), text: text)
}
let plate: (String) -> CGSize = { CGSize(width: CGFloat($0.count) * 11 + 20, height: 30) }
/// Плашки в кадре и не лежат друг на друге.
func tidy(_ placed: [PhotoMarks.Placed]) -> Bool {
    placed.allSatisfy { CGRect(origin: .zero, size: size).contains($0.plate) }
        && placed.indices.allSatisfy { i in placed.indices.allSatisfy { j in j <= i || placed[i].plate.intersection(placed[j].plate).isNull || placed[i].plate.intersection(placed[j].plate).height < 0.5 } }
}
let window = [line(60, 200, 330, 200, "2,80 м"), line(60, 200, 60, 460), line(20, 520, 370, 520, "4,12 м"), line(368, 150, 368, 520, "2,74 м")]
let shown = PhotoMarks.place(window, in: size, plate: plate)
check(shown.placed.count == 4 && shown.missing.isEmpty && shown.placed.map(\.id) == window.map(\.id) && tidy(shown.placed), "four sizes: \(shown.placed.map(\.plate))")
// Двенадцать замеров в одном углу — ни одна подпись не закрывает другую.
let crowd = (0..<8).map { line(150 + CGFloat($0) * 6, 300, 190 + CGFloat($0) * 6, 330 + CGFloat($0) * 4) }
check(tidy(PhotoMarks.place(crowd, in: size, plate: plate).placed), "a crowd stays readable")
// За кадром: совсем мимо и почти мимо — в `missing`, половина видна — остаётся и обрезана по краю.
let outside = [line(-300, 100, -20, 100), line(-300, 100, 30, 100), line(-100, 300, 200, 300)]
let cut = PhotoMarks.place(outside, in: size, plate: plate)
check(cut.missing == [outside[0].id, outside[1].id] && cut.placed.count == 1, "lines out of the frame")
check(cut.placed.first?.a == CGPoint(x: 0, y: 300) && cut.placed.first?.aSeen == false && cut.placed.first?.bSeen == true, "cut at the edge: \(String(describing: cut.placed.first))")
check(PhotoMarks.place([], in: size, plate: plate).placed.isEmpty, "nothing measured")
check(PhotoMarks.place([line(.nan, 0, 10, 10)], in: size, plate: plate).missing.count == 1, "a point behind the camera")

// MARK: Краска

check(near(WallPaint.litres(8.6), 2.838), "litres")
func cans(_ area: Double) -> String { WallPaint.buy(area).map { "\($0.count)×\($0.size)" }.joined(separator: "+") }
check(cans(7) == "1×2.5", "one can: \(cans(7))")
check(cans(8.6) == "1×2.5+1×0.9", "a can and a small one: \(cans(8.6))")
check(cans(2) == "1×0.9" && cans(0) == "" && cans(-3) == "", "small and empty: \(cans(2))")
for area in stride(from: 1.0, through: 400, by: 7.3) {
    let total = WallPaint.buy(area).reduce(0) { $0 + $1.size * Double($1.count) }
    check(total >= WallPaint.litres(area) - 1e-9 && total < WallPaint.litres(area) + 0.9 + 1e-9, "enough and little extra: \(area)")
}

// MARK: Окна на стене

let wall = (length: 4.2, height: 2.7)
let mine = WallGap(door: false, x: 1, y: 0.9, width: 1.5, height: 1.4)
let same = WallGap(door: false, x: 1.05, y: 0.85, width: 1.45, height: 1.5, found: true)
let door = WallGap(door: true, x: 3.4, y: -0.1, width: 1, height: 2.15, found: true)
let huge = WallGap(door: false, x: 0, y: 0, width: 4.2, height: 2.7, found: true)
let slit = WallGap(door: false, x: 4.1, y: 1, width: 1, height: 1, found: true)
let gaps = WallGaps.merged([same, huge, door, slit, mine], length: wall.length, height: wall.height)
check(gaps.count == 2 && gaps[0].id == mine.id && near(gaps[1].width, 0.8) && near(gaps[1].height, 2.05), "openings: \(gaps)")
let pieces = WallGaps.pieces(gaps, length: wall.length, height: wall.height)
let painted = pieces.reduce(0) { $0 + $1.area }
check(near(painted, wall.length * wall.height - gaps.reduce(0) { $0 + $1.area }), "painted area: \(painted)")
check(pieces.allSatisfy { piece in gaps.allSatisfy { WallGaps.shared(piece, $0) < 1e-9 } }, "paint does not cover the window")
check(near(WallGaps.pieces([], length: 3, height: 2).reduce(0) { $0 + $1.area }, 6), "a plain wall is one piece")
let typed = WallGap(door: true, x: 0, y: 0, width: 0.9, height: 2.05, isLoose: true)
let withTyped = WallGaps.merged([typed, mine, door], length: wall.length, height: wall.height)
check(withTyped.count == 3 && withTyped.last == typed, "a typed door has no place on the wall and stays as is: \(withTyped)")
check(near(WallGaps.pieces(withTyped, length: wall.length, height: wall.height).reduce(0) { $0 + $1.area }, painted), "and leaves no hole in the paint")

// Точки датчика на окне — одна рамка; россыпь — ничего; дверь стоит на полу.
var glass: [SIMD2<Double>] = []
for x in stride(from: 1.05, to: 2.5, by: 0.14) { for y in stride(from: 0.95, to: 2.3, by: 0.17) { glass.append(SIMD2(x, y)) } }
let seen = WallGaps.found(glass, door: false, length: 4.2, height: 2.7)
check(seen.count == 1 && near(seen[0].x, 1, 0.11) && near(seen[0].width, 1.5, 0.21) && near(seen[0].y, 0.9, 0.11) && near(seen[0].height, 1.4, 0.21) && seen[0].found, "a window from points: \(seen)")
let twoWindows = WallGaps.found(glass.map { SIMD2($0.x - 0.9, $0.y) } + glass.map { SIMD2($0.x + 1.2, $0.y) }, door: false, length: 4.2, height: 2.7)
check(twoWindows.count == 2, "two windows: \(twoWindows.count)")
check(WallGaps.found([SIMD2(0.1, 0.1), SIMD2(4, 2.5), SIMD2(2, 1), SIMD2(3, 0.2), SIMD2(1, 2.4), SIMD2(0.5, 1.7), SIMD2(3.7, 1.1), SIMD2(2.6, 2.6), SIMD2(9, 9)], door: false, length: 4.2, height: 2.7).isEmpty, "stray points")
let doorway = WallGaps.found(glass.map { SIMD2($0.x, $0.y - 0.75) }, door: true, length: 4.2, height: 2.7)
check(doorway.first?.y == 0, "a door stands on the floor: \(doorway)")

// MARK: За спиной не рисуем

let camera: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 1.5, 0, 1]
check(FrontClip.line(SIMD3(0, 1, -2), SIMD3(1, 1, -2), camera: camera).map { $0.0 == SIMD3(0, 1, -2) && $0.1 == SIMD3(1, 1, -2) } == true, "ahead stays whole")
check(FrontClip.line(SIMD3(0, 1, 2), SIMD3(1, 1, 3), camera: camera) == nil, "behind is gone")
if let cut = FrontClip.line(SIMD3(0, 1, -2), SIMD3(0, 1, 2), camera: camera) { check(near(Double(cut.1.z), -0.05, 0.001), "cut at the lens: \(cut)") } else { check(false, "half ahead") }
let quad = FrontClip.polygon([SIMD3(-1, 0, -3), SIMD3(1, 0, -3), SIMD3(1, 0, 3), SIMD3(-1, 0, 3)], camera: camera)
check(quad.count == 4 && quad.allSatisfy { $0.z <= -0.049 }, "floor under the feet: \(quad)")
check(FrontClip.polygon([SIMD3(-1, 0, 3), SIMD3(1, 0, 3), SIMD3(1, 0, 5)], camera: camera).isEmpty, "all behind")

print(failures == 0 ? "Ruler: OK" : "Ruler: \(failures) failures")
exit(failures == 0 ? 0 : 1)
