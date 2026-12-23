import Foundation

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО: \(what)") } }

let t0 = Date(timeIntervalSince1970: 1_000_000)
func parcel(_ n: Int, job: String = "дом", state: FrameParcel.State = .ready, file: String? = nil) -> FrameParcel {
    FrameParcel(key: "walk:\(job):k\(n)-AB12CD:a1", job: job, file: file ?? "\(job)-\(n)", state: state, at: t0)
}

var queue = FrameQueue()
for n in 0..<5 { check(queue.add(parcel(n)) == nil, "новая посылка \(n)") }
check(queue.waiting.map(\.file) == (0..<5).map { "дом-\($0)" }, "ждут по порядку кадров")

// Кадр готов обычным путём — посылка не нужна.
check(queue.remove(parcel(0).key) == "дом-0", "файл готового кадра — удалить")
check(queue.remove(parcel(0).key) == nil, "второй раз удалять нечего")

// Свернули: ушли, один нарисован, один отказан.
for item in queue.waiting { queue.mark(item.key, .sent, at: t0) }
check(queue.waiting.isEmpty && queue.sending.count == 4, "все ушли")
queue.mark(parcel(1).key, .answered, at: t0)
queue.mark(parcel(2).key, .failed, at: t0)
check(queue.progress("дом") == (1, 4), "нарисован один из четырёх")
check(queue.isAnswered(prefix: "walk:дом:k1-"), "первый кадр уже оплачен")
check(!queue.isAnswered(prefix: "walk:дом:k3-"), "третий ещё нет")
check(!queue.isAnswered(prefix: "walk:дача:k1-"), "чужая прогулка не считается")

check(queue.isAnswered(launch: "AB12CD") && !queue.isAnswered(launch: "FFFFFF") && !queue.isAnswered(launch: ""), "метка запуска с оплаченным ответом")

// Вернулись раньше отправки — кадр снова ждёт; нарисованный не трогаем.
queue.recall(parcel(3).key, at: t0); queue.recall(parcel(1).key, at: t0)
check(queue.parcel(parcel(3).key)?.state == .ready, "неотправленный вернулся в очередь")
check(queue.parcel(parcel(1).key)?.state == .answered, "оплаченный ответ на месте")

// Тот же вид снят заново: оплаченный ответ важнее нового запроса.
check(queue.add(parcel(1, file: "новый")) == "новый", "лишний — новый запрос")
check(queue.add(parcel(2, file: "новый-2")) == "дом-2", "у отказанного лишний — прежний файл")
check(queue.parcel(parcel(2).key)?.state == .ready, "отказанный ждёт снова")

// «Остановить»: оплаченное остаётся, соседняя работа не тронута.
_ = queue.add(parcel(0, job: "дача"))
let gone = queue.stop("дом")
check(Set(gone) == ["новый-2", "дом-3", "дом-4"], "остановили — удалить неоплаченное")
check(queue.isAnswered(prefix: "walk:дом:k1-") && queue.waiting.map(\.job) == ["дача"], "оплаченное и чужое на месте")

// Сутки прошли.
check(queue.prune(now: t0.addingTimeInterval(3600)).isEmpty, "через час всё нужно")
check(queue.prune(now: t0.addingTimeInterval(FrameQueue.life + 1)).count == 2 && queue.parcels.isEmpty, "через сутки — убрать")

// Темп: четыре сразу, дальше не чаще предела сервера и не чаще раза в 8 секунд.
check(FrameQueue.starts(count: 0, pace: 17).isEmpty, "отправлять нечего")
check(FrameQueue.starts(count: 3, pace: 17) == [0, 0, 0], "первые — сразу")
let starts = FrameQueue.starts(count: 24, pace: 5)
check(starts[4] == 12 && starts[23] == 240, "пять в минуту — по 12 секунд")
check(FrameQueue.starts(count: 6, pace: 60)[5] == 16, "чаще 8 секунд не шлём")
check(zip(starts, starts.dropFirst()).allSatisfy { $0 <= $1 }, "по порядку")

check(FrameQueue.job(ofKey: "walk:K1:k3-AB:a1") == "K1" && FrameQueue.job(ofKey: "facade") == nil, "работа из ключа")

// Список переживает перезапуск.
let data = try! JSONEncoder().encode(queue)
check((try? JSONDecoder().decode(FrameQueue.self, from: data)) == queue, "запись и чтение")

// Слова честные: до оплаты сказано и что нельзя, и что можно.
for wait in [FrameWait.film, .photo360] {
    check(wait.before.contains("не сворачивайте") && wait.before.contains("без приложения"), "до оплаты — обе половины правды")
    check(wait.now(prepared: false).contains("не сворачивайте") && wait.now(prepared: true).contains("Можно свернуть"), "во время работы — по факту")
}

print("FrameQueue: \(passed) проверок прошло, \(failed) нет")
if failed > 0 { exit(1) }
