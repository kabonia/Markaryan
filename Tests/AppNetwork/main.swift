import Foundation

// «Связь вернулась» — один раз на обрыв и только когда связь продержалась; ответ на «потянуть вниз» — одной строкой.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

var watch = ConnectionWatch()
check(watch.online && watch.change(to: true) == nil, "приложение открыли со связью — обновлять нечего")
check(watch.change(to: false) == nil && !watch.online, "связь пропала — ждём")
check(watch.change(to: false) == nil, "пропала второй раз подряд — ничего нового")
guard let first = watch.change(to: true) else { fatalError("FAIL: связь появилась — ждать, продержится ли") }
check(watch.online, "полоска «Нет сети» уходит сразу")
check(watch.isBack(first), "продержалась — обновляем")
check(!watch.isBack(first), "на один обрыв — одно обновление")

// Лифт: появилась на секунду и снова пропала.
_ = watch.change(to: false)
guard let blink = watch.change(to: true) else { fatalError("FAIL: появилась") }
_ = watch.change(to: false)
check(!watch.isBack(blink), "мигнула — не обновляем")
guard let steady = watch.change(to: true) else { fatalError("FAIL: появилась снова") }
check(!watch.isBack(blink) && watch.isBack(steady), "считается последнее возвращение")

// Приложение открыли без связи: iOS говорит об этом первым делом.
var cold = ConnectionWatch()
check(cold.change(to: false) == nil, "открыли без связи")
check(cold.change(to: true).map { cold.isBack($0) } == true, "и она появилась — обновляем")

print("AppNetwork tests passed: \(passed)")
