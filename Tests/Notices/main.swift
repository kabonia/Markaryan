import Foundation

// Сообщения приложения: вид беды и кнопки по делу, слова и строка о кредитах, стопка (без повторов, не больше трёх),
// что убирает сообщение само (дело получилось, баланс пополнили) — и что по времени оно не исчезает.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

let t0 = Date(timeIntervalSince1970: 1_797_900_000)
func fail(_ text: String, action: String? = nil, explained: Bool = false, topUp: Bool = false, offline: Bool = false,
          retry: Bool = false, task: String? = nil) -> AppNotice? {
    AppNotice.make(.init(description: text, action: action, explained: explained, needsTopUp: topUp, offline: offline, canRetry: retry, task: task), at: t0)
}

// MARK: Вид и кнопки

let render = fail("ИИ временно недоступен. Попробуйте через несколько минут. Кредиты не списаны.", action: "Рендер HD", explained: true, retry: true)!
check(render.kind == .failure && render.title == "Рендер HD: не получилось", "title from the action")
check(render.text == "ИИ временно недоступен. Попробуйте через несколько минут." && render.money == "Кредиты не списаны.", "money goes to its own line (\(render.text) | \(render.money ?? "-"))")
check(render.buttons == [.retry, .support, .askNika], "retry first, then support and Nika")
check(fail("ошибка", action: "Рендер HD", explained: true)!.buttons == [.support, .askNika], "no retry closure — no retry button")

let credits = fail("Недостаточно кредитов: нужно 4, на балансе 1. Пополните баланс в Профиле → «Тарифы и баланс».", action: "Рендер HD", explained: true, topUp: true, retry: true)!
check(credits.kind == .credits && credits.buttons == [.topUp], "credits → only top up")
check(credits.title == "Не хватает кредитов" && credits.text == "Нужно кредитов: 4, на балансе: 1.", "numbers, no screen address (\(credits.text))")
check(!fail("Не хватает кредитов. Пополните баланс в Профиле.", explained: true)!.text.contains("Профил"), "generic 402 text without the address")
check(AppNotice.shortfall("Недостаточно кредитов: нужно 12 сверх пакета, на балансе 3.").map { [$0.need, $0.have] } == [12, 3], "shortfall over a pack")
check(AppNotice.shortfall("Not enough credits") == nil, "no numbers")

let offline = fail("The Internet connection appears to be offline.", action: "Видеоролик прогулки", retry: true)!
check(offline.kind == .offline && offline.buttons == [.retry], "offline → retry only, support needs a network too")
check(fail("что угодно", offline: true)!.kind == .offline, "system says offline")
check(fail("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.", explained: true)!.kind == .offline, "server text about the link")
check(fail("Ошибка нейросети", action: "Рендер HD")!.kind == .failure, "«нейросети» is not a network")
check(fail("Пропала сеть")!.kind == .offline, "«сеть» is a network")
check(fail("Нужен доступ к камере")!.buttons == [.settings], "permission → settings")
check(fail("Нет доступа к этой функции", explained: true)!.kind == .failure, "explained text is never a permission")
check(fail("Нет доступа к фото")!.kind == .access && fail("Доступ к камере закрыт")!.kind == .access, "access from the start of the word")
check(fail("Сервер временно недоступен")!.kind == .failure && fail("Макет дома снаружи сейчас недоступен")!.buttons == [.support, .askNika], "«недоступен» is not a permission")
check(fail("Дневной лимит исчерпан")!.kind == .limit, "limit")
check(fail("неизвестно что")!.title == "Что‑то пошло не так", "no action → plain title")
check(fail("неизвестно что")!.text.hasPrefix("Попробуйте ещё раз"), "no explanation → advice")

// Остановили сами — молчим.
check(fail("Операция отменена") == nil && fail("cancelled") == nil && fail("The operation was cancelled.") == nil, "cancel is not an error")

let consent = AppNotice.consent(at: t0)
check(consent.kind == .consent && consent.buttons == [.allow] && consent.money == AppNotice.notCharged, "consent → allow, not charged")
check(consent.spoken == "Нужно ваше согласие. Запрос к ИИ не отправлен: вы ещё не разрешили передавать данные ИИ‑сервисам. Кредиты не списаны.", "spoken (\(consent.spoken))")

// Другой язык: заголовок, совет и строка о кредитах — переведёнными ключами.
let english: [String: String] = ["%@: не получилось": "%@: failed", "Рендер HD": "HD render", "Кредиты не списаны.": "No credits were charged."]
let en = AppNotice.make(.init(description: "The AI is busy. No credits were charged.", action: "Рендер HD", explained: true), at: t0) { english[$0] ?? $0 }!
check(en.title == "HD render: failed" && en.text == "The AI is busy." && en.money == "No credits were charged.", "translated notice")

// Две короткие фразы и никаких адресов экранов.
for kind in AppNotice.Kind.allCases where kind != .failure && kind != .consent {
    let text: String
    switch kind {
    case .offline: text = offline.text
    case .credits: text = fail("кредиты кончились", topUp: true)!.text
    case .access: text = fail("доступ")!.text
    case .limit: text = fail("лимит")!.text
    default: continue
    }
    check(text.count <= 125, "\(kind) text is short (\(text.count))")
    check(!text.contains("→") && !text.contains("Профил"), "\(kind) text has no screen address")
}
for button in NoticeButton.allCases { check(!button.title.isEmpty && !button.symbol.isEmpty, "button \(button)") }

// MARK: Стопка

var deck = NoticeDeck()
check(deck.current == nil && deck.isEmpty, "empty deck")
let first = deck.show(render)
check(deck.current?.id == render.id && deck.more == 0, "shown")

// Восемь кадров с одной бедой — одно сообщение, тот же id (экран не моргает).
for _ in 0..<7 { deck.show(fail("ИИ временно недоступен.", action: "Рендер HD", explained: true)!) }
check(deck.items.count == 1 && deck.current?.id == first.id && deck.current?.count == 8, "same trouble does not pile up")
check(deck.current?.money == nil, "the money line belongs to the latest error")

deck.show(fail("нет сети", action: "Проверка сметы", offline: true, retry: true)!)
deck.show(fail("нет сети", action: "План по картинке", offline: true)!)
check(deck.items.count == 2 && deck.current?.kind == .offline && deck.current?.scope == "План по картинке", "one offline notice for all")
deck.show(credits)
check(deck.items.count == 3 && deck.more == 2 && deck.current?.kind == .credits, "newest on top")
deck.show(fail("Нужен доступ к микрофону")!)
check(deck.items.count == NoticeDeck.limit && !deck.items.contains { $0.scope == "Рендер HD" && $0.kind == .failure }, "not more than three, the oldest leaves")

// Время ничего не убирает — только крестик, успех и общая беда, которая прошла.
let later = deck
check(later == deck, "no timer in the model")
deck.close(deck.current!.id)
check(deck.current?.kind == .credits, "closed → the next one is seen")
deck.resolve(.credits)
check(deck.items.map(\.kind) == [.offline], "topped up → the credits notice leaves")
deck.resolve(scope: "Рендер HD")
check(deck.items.count == 1, "other scope untouched")
deck.resolve(scope: "План по картинке")
check(deck.isEmpty, "the job worked → its notice leaves")

var tasks = NoticeDeck()
tasks.show(fail("сбой", action: "Рендер HD", explained: true, task: "render-1")!)
tasks.show(fail("сбой", action: "Рендер HD", explained: true, task: "render-2")!)
check(tasks.items.count == 2, "two tasks — two notices")
tasks.resolve(scope: "render-1")
check(tasks.items.map(\.scope) == ["render-2"], "a restarted task takes its own notice away")
tasks.closeAll()
check(tasks.isEmpty, "close all")

// MARK: Фразы в одну строку

check(Phrases.line(["Рендер готов · за 42 с", "Нажмите, чтобы открыть результат."]) == "Рендер готов · за 42 с. Нажмите, чтобы открыть результат.", "a full stop between")
check(Phrases.line(["Попробуйте позже.", "Откройте — там причина."]) == "Попробуйте позже. Откройте — там причина.", "never two in a row")
check(Phrases.line(["Кредиты закончились!", nil, "", "  ", "Пополните."]) == "Кредиты закончились! Пополните.", "empty ones are skipped")
check(Phrases.line(["渲染完成", "点按即可打开结果。"]) == "渲染完成。点按即可打开结果。" && Phrases.line(["已完成。", "点按"]) == "已完成。点按", "Chinese full stop, no space")
check(Phrases.line([]) == "" && Phrases.line([nil, " "]) == "", "nothing to say")

// MARK: Плашка «Удалено · Отменить»

func toast(_ kind: AppToast.Kind, _ text: String, note: String? = nil) -> AppToast { AppToast(kind: kind, text: text, note: note, button: AppToast.undoTitle) }
let many: (Int) -> String = { "Удалено: \($0)" }
check(AppToast.seconds(voiceOver: false) == 10 && AppToast.seconds(voiceOver: true) >= 10, "ten seconds for everybody")
let one = AppToast.next(after: nil, toast(.deleted, "Чек убран"), many: many)
check(!one.merged && one.toast.message == "Чек убран" && one.toast.count == 1, "first deletion")
let two = AppToast.next(after: one.toast, toast(.deleted, "Смета удалена", note: DeletedRecord.keptPaid), many: many)
check(two.merged && two.toast.count == 2 && two.toast.message == "Удалено: 2" && two.toast.note == nil, "deletions in a row add up")
check(AppToast.next(after: two.toast, toast(.deleted, "Чек убран"), many: many).toast.count == 3, "and the third")
check(two.toast.id != one.toast.id, "the merged toast lives its own ten seconds")
check(!AppToast.next(after: two.toast, toast(.done, "Оплата отмечена"), many: many).merged, "an action replaces a deletion")
check(!AppToast.next(after: toast(.done, "Оплата отмечена"), toast(.deleted, "Чек убран"), many: many).merged, "a deletion replaces an action")
check(!AppToast.next(after: toast(.saved, "Сохранено"), toast(.saved, "Сохранено"), many: many).merged, "saved toasts do not add up")
check(toast(.deleted, "Смета удалена", note: DeletedRecord.keptPaid).message == "Смета удалена. Осталась в «Оплаченных»", "one line with the note")
check(toast(.deleted, "Чек убран").message == "Чек убран", "one line without a note")

check(DeletedRecord.allCases.count == 15, "fifteen kinds of records")
check(Set(DeletedRecord.allCases.map(\.message)).count == 15, "every kind has its own words")
check(DeletedRecord.act.question(signed: true)?.title == "Удалить акт с подписями?" && DeletedRecord.act.question(signed: false) == nil, "signed act asks first")
check(DeletedRecord.houseWalk.question() != nil && DeletedRecord.houseWalk.question(sent: true) == nil, "unsent house walk asks first")
check(DeletedRecord.allCases.filter { $0 != .act && $0 != .houseWalk }.allSatisfy { $0.question(signed: true) == nil }, "the rest never ask")

struct Row: Identifiable, Equatable { let id: Int }
var rows = [Row(id: 1), Row(id: 2), Row(id: 3)]
let gone = rows.remove(at: 1)
rows.putBack(gone, at: 1)
check(rows.map(\.id) == [1, 2, 3], "back to its place")
rows.putBack(gone, at: 0)
check(rows.map(\.id) == [1, 2, 3], "never twice")
rows = [Row(id: 1)]
rows.putBack(Row(id: 9), at: 7)
rows.putBack(Row(id: 8), at: -3)
check(rows.map(\.id) == [8, 1, 9], "a shorter list — the nearest place")

// «Удалённое»: плашка ушла, а запись ещё можно вернуть — свежие первыми, старые сверх тридцати уходят.
func past(_ text: String) -> PastDeletion<Int> { PastDeletion(text: text, at: Date(), object: nil, undo: 0) }
let kept = PastDeletion.adding([past("вторая"), past("третья")], to: [past("первая")])
check(kept.map(\.text) == ["третья", "вторая", "первая"], "the latest deletion first")
let full = PastDeletion.adding((0..<40).map { past("\($0)") }, to: kept)
check(full.count == 30 && full.first?.text == "39" && full.last?.text == "10", "no more than thirty")

print("Notices: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)
