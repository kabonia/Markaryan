import Foundation

// Согласие на обработку нейросетью: какие запросы его требуют, окно один раз на все ждущие запросы,
// «Не сейчас» не пускает запрос, новая версия текста спрашивает снова, отзыв, ответ на сервер, хранение.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
// Потерянное ожидание не должно вешать CI на час: через 30 с — провал.
Task.detached { try? await Task.sleep(nanoseconds: 30_000_000_000); print("FAIL: AI consent tests hung"); exit(1) }

// MARK: Какие запросы несут содержимое человека

check(AIConsent.kind(forPath: "v1/ai/price-estimate") == nil, "price list needs no consent")
check(AIConsent.kind(forPath: "v1/ai/capabilities") == nil && AIConsent.kind(forPath: "v1/ai/attest/challenge") == nil, "service calls")
check(AIConsent.kind(forPath: "v1/ai/tts") == nil, "speaking the assistant's own answer")
check(AIConsent.kind(forPath: "v1/billing/me") == nil && AIConsent.kind(forPath: "v1/tenders") == nil, "not AI")
check(AIConsent.kind(forPath: "v1/ai/smeta") == .document && AIConsent.kind(forPath: "v1/ai/smeta/abc/start") == .document, "documents")
check(AIConsent.kind(forPath: "v1/ai/image-edit") == .photo && AIConsent.kind(forPath: "/v1/ai/scan-details") == .photo, "photos")
check(AIConsent.kind(forPath: "v1/ai/house/scans") == .photo && AIConsent.kind(forPath: "v1/ai/material-identify") == .photo, "scans, materials")
check(AIConsent.kind(forPath: "v1/ai/assistant") == .voice, "assistant phrase")
check(AIConsent.kind(forPath: "v1/ai/smetana") == .text, "prefix is a whole segment")
let withPhoto: [String: Any] = ["system": "s", "messages": [["role": "user", "content": "что это?", "image": "AAAA"]]]
check(AIConsent.kind(forPath: "v1/ai/json", body: withPhoto) == .photo, "json with a photo")
check(AIConsent.kind(forPath: "v1/ai/json", body: ["messages": [["role": "user", "content": "x", "image": ""]]]) == .text, "empty image")
check(AIConsent.kind(forPath: "v1/ai/chat", body: ["messages": [["role": "user", "content": "привет"]]]) == .text, "chat text")
check(AIConsent.kind(forPath: "v1/ai/image", body: ["prompt": "кухня"]) == .text, "picture by description")
check(AIConsent.kind(forPath: "v1/ai/smeta", body: ["text": "дом 10×12", "docs": [] as [Any]]) == .text, "estimate without files is request text")
check(AIConsent.kind(forPath: "v1/ai/smeta", body: ["docs": [["name": "смета.pdf"]]]) == .document, "estimate with files")
check(AIConsent.kind(forPath: "v1/ai/json", body: ["frames": [["jpeg": "AAAA"]]]) == .photo, "scan frames")
check(AIConsent.kind(forPath: "v1/ai/json", body: ["images": [String](), "photo": NSNull()]) == .text, "empty images and null photo")
check(AIConsent.kind(forPath: "v1/ai/chat", body: ["messages": [["role": "user", "text": "что это?", "image": Data([1])]]]) == .photo, "chat turn with photo data")

// MARK: Окно, ответы, хранение

let suite = "ai-consent-tests-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
var clock = Date(timeIntervalSince1970: 1_796_551_500)
var reported: [AIConsentRecord] = []
var shown: [AIConsentKind] = []
var closed = 0
let consent = await MainActor.run { () -> AIConsent in
    let c = AIConsent(defaults: defaults, now: { clock })
    c.report = { reported.append($0) }
    c.close = { closed += 1 }
    return c
}

await MainActor.run {
    check(consent.record == nil && !consent.isGranted, "nothing asked yet")
}

// Показать окно некому — запрос не уходит и не ждёт вечно.
let noHost = await consent.require(.photo)
check(!noHost, "no consent sheet host → request blocked")
await MainActor.run { check(consent.asking == nil, "no prompt without host") }

await MainActor.run { consent.present = { shown.append($0) } }

/// Ждать, пока окно появится (запросы ждут ответа в отдельных задачах).
func waitForPrompt() async -> AIConsentKind? {
    for _ in 0..<200 {
        if let kind = await MainActor.run(body: { consent.asking }) { return kind }
        await Task.yield()
    }
    return nil
}

// Два запроса сразу — одно окно; «Не сейчас» — оба не уходят.
let first = Task { await consent.require(.photo) }
let second = Task { await consent.require(.document) }
check(await waitForPrompt() == .photo, "prompt for the first request")
for _ in 0..<50 { await Task.yield() }
await MainActor.run { check(shown == [.photo], "one window for both requests (\(shown))") }
await MainActor.run { consent.answer(false, prompt: consent.prompt) }
let declined = (await first.value, await second.value)
check(!declined.0 && !declined.1, "not now → both requests blocked")
await MainActor.run {
    check(consent.asking == nil && consent.record == nil && reported.isEmpty, "not now stores nothing, sends nothing")
    check(closed == 1, "window closed after the answer")
    consent.answer(false)
    check(closed == 1 && consent.record == nil, "late decline without a window is ignored")
}

// Сразу после «Не сейчас» остальные запросы того же действия не открывают окно снова.
check(!(await consent.require(.photo)), "chained request right after not now is declined")
await MainActor.run { check(shown.count == 1 && consent.asking == nil, "no second window within the quiet time (\(shown))") }
clock = clock.addingTimeInterval(AIConsent.quietAfterDecline + 1)

// Отказ старого окна (сторож, закрытие) не закрывает новое.
let stale = Task { await consent.require(.text) }
check(await waitForPrompt() == .text, "asked again after the quiet time")
await MainActor.run {
    consent.answer(false, prompt: consent.prompt - 1)
    check(consent.asking == .text, "a stale window's decline does not touch the new one")
}

// «Разрешить» — запрос уходит, ответ сохранён и отправлен; дальше без окна.
await MainActor.run { consent.answer(true, prompt: consent.prompt) }
check(await stale.value, "allowed → request goes")
await MainActor.run {
    check(consent.isGranted && consent.record == AIConsentRecord(version: AIConsent.version, granted: true, at: clock), "record saved")
    check(reported.count == 1 && reported[0].granted, "agreement sent to the server")
    check(closed == 2, "window closed after allow")
}
check(await consent.require(.photo), "granted → no prompt")
check(await AIConsent.require(forPath: "v1/ai/price-estimate"), "no consent needed for prices")

// Хранится между запусками.
let relaunched = await MainActor.run { AIConsent(defaults: defaults, now: { clock }) }
await MainActor.run { check(relaunched.isGranted, "kept after relaunch") }

// Отзыв: снова нужно окно; отзыв тоже уходит на сервер.
clock = clock.addingTimeInterval(3600)
await MainActor.run {
    consent.revoke()
    check(!consent.isGranted && consent.record?.granted == false && consent.record?.at == clock, "revoked")
    check(reported.count == 2 && !reported[1].granted, "revocation sent")
}
let afterRevoke = Task { await consent.require(.text) }
check(await waitForPrompt() != nil, "prompt after revocation")
await MainActor.run { consent.answer(false) }
check(!(await afterRevoke.value), "still blocked")

// Согласие из настроек, пока запрос ждёт окна: запрос уходит, окно закрывается.
clock = clock.addingTimeInterval(AIConsent.quietAfterDecline + 1)
let waiting = Task { await consent.require(.photo) }
check(await waitForPrompt() == .photo, "prompt before settings")
let closedBefore = await MainActor.run { closed }
await MainActor.run { consent.grant() }
check(await waiting.value, "consent given in settings releases the waiting request")
await MainActor.run { check(consent.asking == nil && closed == closedBefore + 1, "window closed by settings consent") }

// «Разрешить» из окна, которое уже устарело (его запросы отпустил сторож), всё равно сохраняет согласие.
await MainActor.run {
    consent.revoke()
    consent.answer(true, prompt: consent.prompt - 5)
    check(consent.isGranted, "allow from a stale window still saves consent")
    consent.revoke()
}

// Окно показать не удалось (нет сцены, Siri поверх приложения): презентер сразу, изнутри present, отвечает
// `unshown` — запрос не уходит, но это не «Не сейчас»: следующий запрос спрашивает сразу, без паузы.
var unshownCalls = 0
await MainActor.run { consent.present = { _ in unshownCalls += 1; consent.unshown(prompt: consent.prompt) } }
check(!(await consent.require(.photo)), "sheet could not be shown → request blocked at once")
await MainActor.run { check(consent.asking == nil && !consent.isGranted, "nothing left waiting after the sheet could not be shown") }
check(!(await consent.require(.text)), "next request is blocked too while the sheet cannot be shown")
check(unshownCalls == 2, "…but it tried to show the sheet again: no quiet time after unshown (\(unshownCalls))")
await MainActor.run {
    consent.unshown(prompt: consent.prompt - 1)
    check(consent.asking == nil, "a stale unshown is ignored")
    consent.present = { shown.append($0) }
}
let afterUnshown = Task { await consent.require(.photo) }
check(await waitForPrompt() == .photo, "sheet shown right away once the app can show it")
await MainActor.run {
    consent.unshown(prompt: consent.prompt - 1)
    check(consent.asking == .photo, "unshown of an older window does not touch the new one")
    consent.answer(false, prompt: consent.prompt)
}
check(!(await afterUnshown.value), "not now from the shown sheet")
let shownBefore = shown.count
check(!(await consent.require(.photo)), "a real not now still starts the quiet time")
await MainActor.run { check(shown.count == shownBefore, "no window within the quiet time after a real not now") }
clock = clock.addingTimeInterval(AIConsent.quietAfterDecline + 1)

// Старая версия текста — спросить снова.
let old = try! JSONEncoder().encode(AIConsentRecord(version: AIConsent.version - 1, granted: true, at: clock))
defaults.set(old, forKey: AIConsent.storageKey)
let older = await MainActor.run { AIConsent(defaults: defaults, now: { clock }) }
await MainActor.run { check(!older.isGranted && older.record?.granted == true, "older text version needs a new answer") }

// Тело для сервера.
let body = AIConsent.payload(AIConsentRecord(version: 3, granted: true, at: Date(timeIntervalSince1970: 0)))
check(body["version"] as? Int == 3 && body["granted"] as? Bool == true && body["at"] as? String == "1970-01-01T00:00:00Z", "server payload")
check(body["accepted"] as? Bool == true, "server payload: accepted for the first counter version")
let withdrawn = AIConsent.payload(AIConsentRecord(version: 1, granted: false, at: Date(timeIntervalSince1970: 0)))
check(withdrawn["granted"] as? Bool == false && withdrawn["accepted"] as? Bool == false, "server payload: withdrawn")
check(AIConsentDeclined().errorDescription?.isEmpty == false, "declined message")
// Помощник по словам в тексте ошибки решает, что случилось: отказ не должен выглядеть обрывом связи или разрешением iOS.
let declinedText = AIConsentDeclined.key.lowercased()
check(!["сеть", "интернет", "доступ", "разреш", "отмен", "лимит"].contains { declinedText.contains($0) }, "declined text has no trigger words")

// Переключатель включили снова сразу после «Не сейчас» — это новое действие человека: окно снова, а не тихий отказ.
let toggled = await MainActor.run { () -> AIConsent in
    let c = AIConsent(defaults: UserDefaults(suiteName: suite + "-toggle")!, now: { clock })
    c.close = {}
    return c
}
var toggleShown = 0
await MainActor.run { toggled.present = { _ in toggleShown += 1 } }
func waitForToggle() async -> Bool {
    for _ in 0..<200 {
        if await MainActor.run(body: { toggled.asking != nil }) { return true }
        await Task.yield()
    }
    return false
}
let firstSwitch = Task { await toggled.require(.photo, askAgain: true) }
check(await waitForToggle(), "switch on asks")
await MainActor.run { toggled.answer(false, prompt: toggled.prompt) }
check(!(await firstSwitch.value), "not now → switch goes off")
check(!(await toggled.require(.photo)), "a chained request right after not now stays quiet")
let secondSwitch = Task { await toggled.require(.photo, askAgain: true) }
check(await waitForToggle(), "switching on again right away asks again")
await MainActor.run {
    check(toggleShown == 2, "two windows for two switch-ons (\(toggleShown))")
    toggled.answer(true, prompt: toggled.prompt)
}
check(await secondSwitch.value, "allowed on the second switch-on")
UserDefaults.standard.removePersistentDomain(forName: suite + "-toggle")

defaults.removePersistentDomain(forName: suite)
if failures == 0 { print("AI consent tests passed") } else { print("\(failures) AI consent test(s) failed"); exit(1) }
