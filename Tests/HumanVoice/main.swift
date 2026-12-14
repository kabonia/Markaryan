// Голос помощника не скачет: кэш только голосом помощника (метка голоса сервера, запасной голос не кэшируется),
// мгновенный сбой — ещё попытка, голос сервера, которым идёт разговор, держится до конца разговора, голос iPhone в
// разговоре — до конца разговора, отказ (лимит, кредиты) — голос iPhone и для готовых фраз; голос iPhone — нужного пола.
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

    // G: сервер не отвечает — голос iPhone; минуту после сбоя и новый разговор начинается им.
    speechScript = { _ in throw AssistantClientError.server(status: 500, message: "") }
    await voice.say("Ещё одна новая фраза.")
    check(deviceSpoken.last == "Ещё одна новая фраза.", "G: failure → iPhone voice")
    voice.conversationEnded()
    speechScript = ok("ccc")
    let g = deviceSpoken.count
    await voice.say(two)
    check(deviceSpoken.count == g + 2, "G: within a minute of a failure the next conversation stays on the iPhone voice")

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

    // Голос iPhone: сначала пол, потом качество; выбор запоминается.
    AVSpeechSynthesisVoice.all = [
        AVSpeechSynthesisVoice(id: "yuri-premium", gender: .male, quality: .premium),
        AVSpeechSynthesisVoice(id: "milena-enhanced", gender: .female, quality: .enhanced),
        AVSpeechSynthesisVoice(id: "katya-default", gender: .female, quality: .default),
    ]
    check(HumanVoice.deviceVoice(male: false, language: "ru")?.identifier == "milena-enhanced", "device voice: gender first")
    check(HumanVoice.deviceVoice(male: true, language: "ru")?.identifier == "yuri-premium", "device voice: male")
    AVSpeechSynthesisVoice.all.insert(AVSpeechSynthesisVoice(id: "new-female-premium", gender: .female, quality: .premium), at: 0)
    check(HumanVoice.deviceVoice(male: false, language: "ru")?.identifier == "milena-enhanced", "device voice: remembered for the session")
}
await run()
try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
