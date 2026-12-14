// Голос помощника не скачет: кэш только голосом помощника (метка голоса сервера, запасной голос не кэшируется),
// мгновенный сбой — ещё попытка, голос сервера, которым идёт разговор, держится до конца разговора. Живой голос — главный:
// одна осечка не включает голос iPhone до конца разговора, две подряд — пауза 2 минуты; работа без сервера — голос
// iPhone до ответа сервера помощника; отказ (лимит, кредиты) — голос iPhone и для готовых фраз, «нет кредитов» снимает
// ответ сервера помощника; почему голос iPhone — строка в панели и настройках. Голос iPhone — нужного пола, выбор
// начинается заново, когда голоса iPhone изменились.
// Звук и сервер — заглушки (Stubs.swift).
import Foundation

Task.detached { try? await Task.sleep(nanoseconds: 60_000_000_000); print("FAIL: voice tests hung"); exit(1) }
var failures = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }
func ok(_ tag: String, fallback: Bool = false) -> (String) throws -> AssistantSpeechAudio {
    { text in AssistantSpeechAudio(data: Data((tag + text).utf8) + Data(repeating: 7, count: 300), voice: tag, fallback: fallback) }
}

let defaults = UserDefaults.standard
defaults.removeObject(forKey: "assistant.speechVoices")
defaults.removeObject(forKey: "assistant.speechCacheVersion")
try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
// Старый кэш (v1) — стирается один раз при первом запуске новой версии.
try? FileManager.default.createDirectory(at: UserDataPaths.assistantSpeechCache, withIntermediateDirectories: true)
_ = FileManager.default.createFile(atPath: UserDataPaths.assistantSpeechCache.appendingPathComponent("old.audio").path, contents: Data(repeating: 1, count: 400))

@MainActor func run() async {
    let voice = HumanVoice.shared
    let legacy = UserDataPaths.assistantSpeechCache.appendingPathComponent("old.audio").path
    for _ in 0..<60 where FileManager.default.fileExists(atPath: legacy) { try? await Task.sleep(for: .milliseconds(50)) }
    check(!FileManager.default.fileExists(atPath: legacy), "legacy cache dropped")
    check(defaults.integer(forKey: "assistant.speechCacheVersion") == 2, "cache version stored")
    let two = "Готово. Сейчас открою смету и покажу итог по материалам."

    // A: живой голос; повтор — из кэша, без сервера.
    speechScript = ok("aaa")
    await voice.say(two)
    check(speechCalls.count == 2 && deviceSpoken.isEmpty && playedAudio.count == 2, "A: two chunks by the server voice")
    await voice.say(two)
    check(speechCalls.count == 2 && playedAudio.count == 4, "A: repeat from the cache")

    // B: запасной голос звучит, но в кэш не идёт.
    speechScript = ok("bbb", fallback: true)
    await voice.say("Новая фраза запасным голосом.")
    await voice.say("Новая фраза запасным голосом.")
    check(speechCalls.count == 4 && deviceSpoken.isEmpty, "B: fallback voice is not cached")

    // C: сервер сменил голос помощника — после первой новой фразы прежние из кэша не звучат.
    speechScript = ok("ccc")
    await voice.say("Совсем новая фраза.")
    check(speechCalls.count == 5, "C: new phrase asks the server")
    let before = speechCalls.count
    await voice.say(two)
    check(speechCalls.count == before + 2, "C: old voice's phrases are not served after the voice changed")
    await voice.say(two)
    check(speechCalls.count == before + 2, "C: new voice's phrases are cached")

    // D: мгновенный сбой — ещё одна попытка, голос тот же.
    var first = true
    speechScript = { text in
        if first { first = false; throw AssistantClientError.server(status: 500, message: "") }
        return try ok("ccc")(text)
    }
    let d = speechCalls.count
    await voice.say("Фраза с осечкой.")
    check(speechCalls.count == d + 2 && deviceSpoken.isEmpty, "D: one quick retry keeps the server voice")

    // H: разговор начал запасной голос сервера (голос помощника молчал) — им разговор и продолжается, даже когда голос
    // помощника вернулся: сервер получает метку голоса разговора, фразы голоса помощника из кэша не звучат.
    func voiced(_ tag: String, from start: Int) -> Bool { playedAudio[start...].allSatisfy { $0.starts(with: Data(tag.utf8)) } }
    voice.conversationEnded()
    speechScript = ok("fff", fallback: true)
    let h = speechCalls.count, hp = playedAudio.count
    await voice.say("Секунду. Открываю раздел с материалами и считаю итог.")
    check(playedAudio.count == hp + 2 && voiced("fff", from: hp) && speechPrefers[h...].allSatisfy { $0 == nil }, "H: a conversation may start with the fallback voice")
    speechVoiceScript = { text, prefer in try (prefer == "fff" ? ok("fff", fallback: true) : ok("ccc"))(text) }
    let h2 = speechCalls.count, hp2 = playedAudio.count
    await voice.say(two)
    check(speechCalls.count == h2 + 2 && speechPrefers[h2...].allSatisfy { $0 == "fff" } && playedAudio.count == hp2 + 2 && voiced("fff", from: hp2),
          "H: the conversation keeps its voice; cached phrases of another voice do not play")
    // Новый разговор — снова голос помощника (готовые фразы — из кэша, без сервера).
    voice.conversationEnded()
    let h3 = speechCalls.count, hp3 = playedAudio.count
    await voice.say(two)
    check(speechCalls.count == h3 && playedAudio.count == hp3 + 2 && voiced("ccc", from: hp3), "H: the next conversation starts with the assistant's voice")
    // Посреди ответа голос разговора осёкся и сказал запасной — дальше разговор идёт им, без возврата туда‑обратно.
    speechVoiceScript = { text, prefer in
        try (prefer == "ggg" || text.hasPrefix("Второе") ? ok("ggg", fallback: true) : ok("ccc"))(text)
    }
    await voice.say("Первое предложение ответа. Второе предложение ответа, которое длиннее первого.")
    let h4 = speechCalls.count, hp4 = playedAudio.count
    await voice.say("Следующий ответ в том же разговоре.")
    check(speechPrefers[h4...].allSatisfy { $0 == "ggg" } && playedAudio.count == hp4 + 1 && voiced("ggg", from: hp4), "H: after a switch the conversation keeps the new voice")
    speechVoiceScript = nil
    voice.conversationEnded()

    // F: голос iPhone уже звучал в разговоре — до конца разговора говорит он; новый разговор — снова живой голос.
    speechScript = ok("ccc")
    await voice.sayOnDevice("Без связи понимаю простые команды.")
    let f = speechCalls.count
    await voice.say(two)
    check(speechCalls.count == f && deviceSpoken.count == 3, "F: the rest of the conversation stays on the iPhone voice")
    voice.conversationEnded()
    let played = playedAudio.count
    await voice.say(two)
    check(playedAudio.count == played + 2 && deviceSpoken.count == 3, "F: next conversation uses the server voice again")
    // Сервер помощника снова ответил — голос iPhone работы без сервера больше не держится, и строки «почему» нет.
    await voice.sayOnDevice("Без связи понимаю простые команды.")
    check(voice.deviceReason == nil, "F: no reason line when the assistant works without the server")
    voice.serverAnswered()
    let f2 = playedAudio.count
    await voice.say(two)
    check(playedAudio.count == f2 + 2 && deviceSpoken.count == 4, "F: the assistant's server answered → live voice again")
    voice.conversationEnded()

    // G: сервер не ответил — остаток реплики голосом iPhone и строка «почему»; следующая реплика — снова живой голос.
    let failing: (String) throws -> AssistantSpeechAudio = { _ in throw AssistantClientError.server(status: 500, message: "") }
    speechScript = failing
    await voice.say("Ещё одна новая фраза.")
    check(deviceSpoken.last == "Ещё одна новая фраза." && voice.deviceReason != nil && voice.notice == nil, "G: failure → iPhone voice with a reason")
    speechScript = ok("ccc")
    let g = deviceSpoken.count, gp = playedAudio.count
    await voice.say("Реплика после осечки живым голосом.")
    check(deviceSpoken.count == g && playedAudio.count == gp + 1 && voice.deviceReason == nil, "G: one failure does not lock the iPhone voice")
    // Две осечки подряд — 2 минуты сразу голос iPhone, без ожидания сервера.
    speechScript = failing
    await voice.say("Тишина номер один.")
    check(voice.notice == nil, "G: one failure in a row is not a pause")
    await voice.say("Молчание номер два.")
    check(voice.notice != nil, "G: two failures in a row → pause with a notice")
    speechScript = ok("ccc")
    let g2 = speechCalls.count, gd = deviceSpoken.count
    await voice.say("Пока пауза, фраза голосом iPhone.")
    check(speechCalls.count == g2 && deviceSpoken.count == gd + 1 && voice.deviceReason == voice.notice, "G: paused → iPhone voice at once, with the reason")
    // Новый разговор паузу не снимает: молчащий сервер не ждём по 6 с.
    voice.conversationEnded()
    await voice.say("Новый разговор во время паузы.")
    check(speechCalls.count == g2 && deviceSpoken.count == gd + 2, "G: the pause outlives the conversation")
    // «Послушать» пробует живой голос; новая фраза с сервера снимает паузу.
    await voice.preview()
    check(voice.notice == nil, "G: a fresh server phrase lifts the pause")
    // Кэш заглушки различает фразы по первым буквам: «Послушать» из кэша не должно мешать проверке отказа ниже
    // (готовая фраза для неё — снова в кэше).
    try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
    let g3 = playedAudio.count
    await voice.say("После паузы снова живой голос.")
    check(playedAudio.count == g3 + 1 && voice.deviceReason == nil, "G: live voice again after the pause")
    await voice.say(two)

    // E: кончились лимит или кредиты — голос iPhone и для готовых фраз (полчаса).
    voice.conversationEnded()
    speechScript = { _ in throw AssistantClientError.server(status: 402, message: "") }
    let e = deviceSpoken.count, ec = speechCalls.count
    await voice.preview()
    check(deviceSpoken.count > e && speechCalls.count - ec <= 2, "E: refusal → iPhone voice, no retry")
    // Готовая фраза из кэша — тоже голосом iPhone: новые и готовые не звучат разными голосами.
    voice.conversationEnded()
    let e2 = deviceSpoken.count, c2 = speechCalls.count, p2 = playedAudio.count
    await voice.say(two)
    check(deviceSpoken.count == e2 + 2 && speechCalls.count == c2 && playedAudio.count == p2, "E: cached phrases also on the iPhone voice while refused")
    check(voice.notice?.contains("кредит") == true && voice.deviceReason == voice.notice, "E: the panel and settings say why")
    // Сервер помощника снова ответил (ответ оплачен — значит, и озвучку есть чем оплатить): живой голос снова.
    speechScript = ok("ccc")
    voice.serverAnswered()
    let e3 = playedAudio.count
    await voice.say(two)
    check(playedAudio.count == e3 + 2 && voice.notice == nil && voice.deviceReason == nil, "E: after the assistant answered, the live voice is back")
    // Лимит озвучки на день ответ помощника не снимает.
    speechScript = { _ in throw AssistantClientError.server(status: 429, message: "") }
    await voice.say("Лимит дня исчерпан.")
    voice.serverAnswered()
    speechScript = ok("ccc")
    let e4 = speechCalls.count
    await voice.say("Сверх лимита ещё фраза.")
    check(speechCalls.count == e4 && voice.notice != nil && voice.notice?.contains("кредит") == false, "E: the daily limit is not lifted by an assistant answer")

    // Голос iPhone: сначала пол, потом качество; выбор запоминается.
    AVSpeechSynthesisVoice.all = [
        AVSpeechSynthesisVoice(id: "yuri-premium", gender: .male, quality: .premium),
        AVSpeechSynthesisVoice(id: "milena-enhanced", gender: .female, quality: .enhanced),
        AVSpeechSynthesisVoice(id: "katya-default", gender: .female, quality: .default),
    ]
    check(HumanVoice.deviceVoice(male: false, language: "ru")?.identifier == "milena-enhanced", "device voice: gender first")
    check(HumanVoice.deviceVoice(male: true, language: "ru")?.identifier == "yuri-premium", "device voice: male")
    check(!HumanVoice.deviceVoiceIsBasic(male: false), "device voice: enhanced is not basic")
    AVSpeechSynthesisVoice.all.insert(AVSpeechSynthesisVoice(id: "new-female-premium", gender: .female, quality: .premium), at: 0)
    check(HumanVoice.deviceVoice(male: false, language: "ru")?.identifier == "milena-enhanced", "device voice: remembered for the session")
    // Скачали голос лучше — выбор начинается заново.
    HumanVoice.voicesChanged()
    check(HumanVoice.deviceVoice(male: false, language: "ru")?.identifier == "new-female-premium", "device voice: chosen again after voices changed")
    // Только обычный голос — в настройках подсказка, где скачать улучшенный.
    AVSpeechSynthesisVoice.all = [AVSpeechSynthesisVoice(id: "katya-default", gender: .female, quality: .default)]
    HumanVoice.voicesChanged()
    check(HumanVoice.deviceVoiceIsBasic(male: false), "device voice: basic voice is detected")
}
await run()
try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
