import Foundation

// Согласие на обработку нейросетью: какие запросы его требуют, окно один раз на все ждущие запросы,
// «Не сейчас» не пускает запрос, новая версия текста спрашивает снова, отзыв, ответ на сервер, хранение.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }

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

// MARK: Окно, ответы, хранение

let suite = "ai-consent-tests-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
var clock = Date(timeIntervalSince1970: 1_796_551_500)
var reported: [AIConsentRecord] = []
var shown: [AIConsentKind] = []
let consent = await MainActor.run { () -> AIConsent in
    let c = AIConsent(defaults: defaults, now: { clock })
    c.report = { reported.append($0) }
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
await MainActor.run { consent.answer(false) }
let declined = (await first.value, await second.value)
check(!declined.0 && !declined.1, "not now → both requests blocked")
await MainActor.run {
    check(consent.asking == nil && consent.record == nil && reported.isEmpty, "not now stores nothing, sends nothing")
    consent.answer(true)
    check(consent.record == nil, "late answer without a window is ignored")
}

// «Согласен» — запрос уходит, ответ сохранён и отправлен; дальше без окна.
let third = Task { await consent.require(.voice) }
check(await waitForPrompt() == .voice, "asked again next time")
await MainActor.run { consent.answer(true) }
check(await third.value, "agreed → request goes")
await MainActor.run {
    check(consent.isGranted && consent.record == AIConsentRecord(version: AIConsent.version, granted: true, at: clock), "record saved")
    check(reported.count == 1 && reported[0].granted, "agreement sent to the server")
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

defaults.removePersistentDomain(forName: suite)
if failures == 0 { print("AI consent tests passed") } else { print("\(failures) AI consent test(s) failed"); exit(1) }
