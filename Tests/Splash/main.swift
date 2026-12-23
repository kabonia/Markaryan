import Foundation

// Заставка: складной метр остаётся метром (звенья не растягиваются, движение без рывков), в конце — ровный замкнутый
// дом, в начале — пачка по центру; приложение открывается, когда готово, а линейка показывает загрузку честно.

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

// Картинка первого кадра: части не налезают друг на друга и помещаются в неё.
let houseHeight = LaunchMark.base * (FoldingRuler.rise + FoldingRuler.width)
check(near(houseHeight, LaunchMark.houseHeight, 0.5), "высота дома на картинке: \(houseHeight)")
check(LaunchMark.titleTop > LaunchMark.houseTop + LaunchMark.houseHeight, "название ниже дома")
check(LaunchMark.trackTop > LaunchMark.titleTop && LaunchMark.trackTop + LaunchMark.trackHeight < LaunchMark.height, "линейка ниже названия")
check(LaunchMark.base * (1 + FoldingRuler.width) < LaunchMark.width && LaunchMark.width <= 320, "по ширине входит в самый узкий iPhone")

check(LaunchMark.base * (1 + FoldingRuler.width) <= LaunchMark.houseHeight, "сложенный метр помещается на месте дома")

// Экран загрузки: готово раньше — ролик доигрывает, дольше — ждём; касание и «Уменьшение движения» ролика не ждут.
let long = SplashPlan.length
check(!SplashPlan.opens(ready: true, elapsed: 0.4, tapped: false, still: false), "готово раньше — ролик доигрывает")
check(SplashPlan.opens(ready: true, elapsed: long, tapped: false, still: false), "доиграл — сразу приложение")
check(!SplashPlan.opens(ready: false, elapsed: 9, tapped: true, still: true), "не загрузилось — дом стоит, даже если коснулись")
check(SplashPlan.opens(ready: true, elapsed: 0.4, tapped: true, still: false), "касание — сразу в приложение")
check(SplashPlan.opens(ready: true, elapsed: 0, tapped: false, still: true), "без ролика — сразу")

// Полоса: только вперёд, без скачков, и сама до конца не доходит, сколько бы ни шла загрузка.
let fills = (0...600).map { SplashPlan.fill(at: Double($0) * 0.05) }
check(fills[0] == 0 && zip(fills, fills.dropFirst()).allSatisfy { $1 > $0 && $1 - $0 < 0.04 }, "полоса идёт вперёд и плавно")
check((fills.last ?? 1) < 0.97, "не готово — полоса не полная: \(fills.last ?? 0)")
check(near(SplashPlan.finish(elapsed: 0.45, tapped: false, still: false), 1, 1e-9), "полоса доходит вместе с роликом")
check(SplashPlan.finish(elapsed: 5, tapped: false, still: false) == SplashPlan.lastPush, "после ролика — быстро, но не прыжком")
check(SplashPlan.finish(elapsed: 0.1, tapped: true, still: false) == SplashPlan.lastPush, "после касания — тоже")

print(failures == 0 ? "Splash: всё верно" : "Splash: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
