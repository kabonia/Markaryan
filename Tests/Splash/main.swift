import Foundation

// Заставка: складной метр остаётся метром (звенья не растягиваются, движение без рывков), в конце — ровный замкнутый
// дом, в начале — пачка по центру; живая заставка показывается раз в день.

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("✗ \(what)") }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 0.002) -> Bool { abs(a - b) <= eps }

let steps = 120
var previous: FoldingRuler.Pose?
for step in 0...steps {
    let pose = FoldingRuler.pose(at: Double(step) / Double(steps))
    check(pose.angles.count == 5 && pose.joints.count == 6, "пять звеньев и шесть концов")
    for index in FoldingRuler.lengths.indices {
        let a = pose.joints[index], b = pose.joints[index + 1]
        let length = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        check(near(length, FoldingRuler.lengths[index], 1e-9), "звено \(index) не растягивается, шаг \(step)")
    }
    if let previous {
        for index in pose.angles.indices {
            check(abs(pose.angles[index] - previous.angles[index]) < 15, "звено \(index) без рывка, шаг \(step)")
        }
    }
    previous = pose
}

// Дом: пол замкнул контур, стены отвесные, крыша посередине, всё по центру.
let house = FoldingRuler.pose(at: 1)
check(near(house.joints[5].x, house.joints[0].x) && near(house.joints[5].y, house.joints[0].y), "контур дома замкнут")
check(near(house.joints[1].x, -0.5) && near(house.joints[3].x, 0.5) && near(house.joints[2].x, 0), "дом по центру")
check(near(house.joints[1].y, house.joints[3].y), "стены одной высоты")
check(near(house.joints[2].y - house.joints[0].y, FoldingRuler.rise), "высота дома")
check(near(house.joints[2].y, -house.joints[0].y), "дом по середине высоты")

// Сложенный метр: все звенья на одной вертикали, пачка по центру.
let folded = FoldingRuler.pose(at: 0)
check(folded.joints.allSatisfy { near($0.x, 0, 1e-9) }, "сложенный метр стоит ровно")
check(near(folded.joints.map(\.y).min() ?? 9, -0.5) && near(folded.joints.map(\.y).max() ?? 9, 0.5), "пачка по центру")
check(FoldingRuler.pose(at: -3) == folded && FoldingRuler.pose(at: 7) == house, "вне ролика — его края")

// Ролик начинается и кончается готовым домом — первый кадр тот же, что у системного экрана запуска; посередине — метр.
check(FoldingRuler.replay(at: 0) == 1 && FoldingRuler.replay(at: 1) == 1, "ролик — от дома до дома")
let run = (0...200).map { FoldingRuler.replay(at: Double($0) / 200) }
check((run.min() ?? 1) < 0.01, "дом разбирается в метр целиком")
check(zip(run, run.dropFirst()).allSatisfy { abs($0 - $1) < 0.05 }, "без скачков")

// Картинка первого кадра: части не налезают друг на друга и помещаются в неё.
let houseHeight = LaunchMark.base * (FoldingRuler.rise + FoldingRuler.width)
check(near(houseHeight, LaunchMark.houseHeight, 0.5), "высота дома на картинке: \(houseHeight)")
check(LaunchMark.titleTop > LaunchMark.houseTop + LaunchMark.houseHeight, "название ниже дома")
check(LaunchMark.trackTop > LaunchMark.titleTop && LaunchMark.trackTop + LaunchMark.trackHeight < LaunchMark.height, "линейка ниже названия")
check(LaunchMark.base * (1 + FoldingRuler.width) < LaunchMark.width && LaunchMark.width <= 320, "по ширине входит в самый узкий iPhone")

// Раз в день: по календарному дню, а не через 24 часа; часы, переведённые назад, заставку не прячут навсегда.
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
check(SplashDay.isDue(last: nil, now: at(22, 9, 0), calendar: calendar), "первый запуск — с роликом")
check(!SplashDay.isDue(last: at(22, 0, 5), now: at(22, 23, 55), calendar: calendar), "в тот же день — без ролика")
check(SplashDay.isDue(last: at(22, 23, 55), now: at(23, 0, 5), calendar: calendar), "после полуночи — снова ролик")
check(SplashDay.isDue(last: at(25, 9, 0), now: at(22, 9, 0), calendar: calendar), "часы перевели назад — ролик есть")

print(failures == 0 ? "Splash: всё верно" : "Splash: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
