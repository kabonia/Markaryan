import Foundation

// Блок «Подписки и кредиты» (отказ App Review 2.1 на iPad): не вечная загрузка, встроенный список ID, «Восстановить покупки».
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }

// Какие ID спрашивать у App Store.
check(StoreOffers.productIDs(fromServer: nil) == StoreOffers.fallbackIDs, "Сервер не ответил — встроенный список")
check(StoreOffers.productIDs(fromServer: []) == StoreOffers.fallbackIDs, "Сервер не прислал список — встроенный список")
check(StoreOffers.productIDs(fromServer: ["", ""]) == StoreOffers.fallbackIDs, "Пустые ID — встроенный список")
check(StoreOffers.productIDs(fromServer: ["a", "b", "a"]) == ["a", "b"], "Список сервера без повторов, в его порядке")
check(Set(StoreOffers.fallbackIDs) == ["smetapro.v2.credits.100", "smetapro.v2.credits.500", "smetapro.v2.pack.smeta"],
      "Встроенный список = видимые товары server/src/billing.js")
for retired in ["smetapro.pack.house", "smetapro.pack.room", "smetapro.pack.smeta3", "smetapro.pack.object", "smetapro.pack.foreman",
                "smetapro.pro.monthly2", "smetapro.v2.credits.1500", "smetapro.v2.pack.renovation"] {
    check(!StoreOffers.fallbackIDs.contains(retired), "Скрытый или снятый с продажи товар не во встроенном списке: \(retired)")
}

// Когда спрашивать заново: пустой результат не запоминаем.
check(StoreOffers.needsFetch(wanted: ["a"], fetched: nil, loadedCount: 0), "Ещё не спрашивали — спросить")
check(StoreOffers.needsFetch(wanted: ["a"], fetched: ["a"], loadedCount: 0), "App Store вернул пусто — спросить снова")
check(!StoreOffers.needsFetch(wanted: ["a", "b"], fetched: ["b", "a"], loadedCount: 2), "Тот же список уже загружен — не спрашивать")
check(StoreOffers.needsFetch(wanted: ["a", "c"], fetched: ["a"], loadedCount: 1), "Сервер прислал другой список — спросить")

// Состояния: загрузка → загружено или «не удалось».
check(StoreOffers.state(afterFetch: 3) == .loaded, "Есть предложения — загружено")
check(StoreOffers.state(afterFetch: 0) == .failed, "Пустой список — не удалось (а не вечная загрузка)")
check(StoreOffers.state(afterFetch: nil) == .failed, "Ошибка App Store — не удалось")
check(StoreOffers.state(afterTimeout: .loading) == .failed, "Тайм-аут во время загрузки — не удалось")
check(StoreOffers.state(afterTimeout: .loaded) == .loaded, "Тайм-аут после ответа ничего не меняет")
check(StoreOffers.timeout >= 10 && StoreOffers.timeout <= 15, "Тайм-аут 10–15 с")
check(StoreOffers.serverTimeout < StoreOffers.timeout, "Сервер ждём меньше общего тайм-аута — успеваем спросить App Store")

// Оплата прошла, связи нет: досылаем сами, пока человек ждёт, но не бесконечно.
var pauses: [TimeInterval] = []
while let pause = StoreOffers.resendPause(after: pauses.count), pauses.count < 1_000 { pauses.append(pause) }
check(pauses.first == 5 && pauses.prefix(24).allSatisfy { $0 == 5 }, "Первые две минуты — раз в 5 секунд")
check(zip(pauses, pauses.dropFirst()).allSatisfy { $0 <= $1 } && (600...900).contains(pauses.reduce(0, +)), "Дальше реже и не дольше четверти часа")

// «Восстановить покупки»: понятный итог.
check(StoreOffers.restoreResult(sync: .ok, found: 0, notDelivered: false, otherAccount: false) == .nothingToRestore, "Нечего восстанавливать")
check(StoreOffers.restoreResult(sync: .failed, found: 0, notDelivered: false, otherAccount: false) == .appStoreFailed, "App Store не ответил — ошибка, а не «нечего»")
check(StoreOffers.restoreResult(sync: .cancelled, found: 0, notDelivered: false, otherAccount: false) == .cancelled, "Отменили вход в Apple ID")
check(StoreOffers.restoreResult(sync: .ok, found: 2, notDelivered: false, otherAccount: false) == .restored, "Восстановлено")
check(StoreOffers.restoreResult(sync: .failed, found: 1, notDelivered: false, otherAccount: false) == .restored, "Нашлось на устройстве — восстановлено")
check(StoreOffers.restoreResult(sync: .ok, found: 1, notDelivered: true, otherAccount: true) == .serverUnavailable, "Сервер не ответил")
check(StoreOffers.restoreResult(sync: .ok, found: 1, notDelivered: false, otherAccount: true) == .otherAccount, "Другой аккаунт")
check(StoreOffers.restoreResult(sync: .ok, found: 2, notDelivered: false, otherAccount: false, refused: true) == .refused, "Сервер не принял — не «нет связи»")

if failures > 0 { print("StoreOffers: \(failures) FAIL"); exit(1) }
print("StoreOffers tests passed")
