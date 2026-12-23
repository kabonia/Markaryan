// Один голос — живой, голоса iPhone нет: кэш только голосом помощника (метка голоса сервера, запасной голос не
// кэшируется), мгновенный сбой — ещё попытка, голос сервера, которым идёт разговор, держится до конца разговора. Сервер
// не успел — остаток текстом, следующая реплика снова живым голосом; две осечки подряд — пауза 2 минуты; без связи и
// при отказе (лимит, кредиты) — готовые фразы тем же живым голосом, новые текстом, «нет кредитов» снимает ответ
// сервера помощника; почему текстом — строка в панели и настройках. Ролики — живым голосом; частые фразы — заранее.
// Звук и сервер — заглушки (Stubs.swift).
import Foundation

Task.detached { try? await Task.sleep(nanoseconds: 60_000_000_000); print("FAIL: voice tests hung"); exit(1) }
var failures = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }
func ok(_ tag: String, fallback: Bool = false) -> (String) throws -> AssistantSpeechAudio {
    { text in AssistantSpeechAudio(data: Data((tag + text).utf8) + Data(repeating: 7, count: 300), voice: tag, fallback: fallback) }
}
/// Дождаться фоновой работы (стереть старый кэш, записать в кэш ответ сервера): ждём само событие, а не паузу, — на
/// загруженной машине фон идёт дольше. Не дождались за `timeout` секунд — дальше, проверка после покажет сбой.
@MainActor func settle(_ timeout: Double = 15, until done: () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
}
/// Звук фразы уже в кэше: ищем файл кэша ровно с тем звуком, что отдала заглушка сервера (`ok`). Только «*.audio»:
/// атомарная запись сначала пишет тот же звук во временный файл рядом, и по нему кэш ещё не читается.
func cached(_ text: String, _ tag: String) -> Bool {
    guard let sound = try? ok(tag)(text).data else { return false }
    let files = (try? FileManager.default.contentsOfDirectory(at: UserDataPaths.assistantSpeechCache, includingPropertiesForKeys: nil)) ?? []
    return files.contains { $0.pathExtension == "audio" && (try? Data(contentsOf: $0)) == sound }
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
    await settle { !FileManager.default.fileExists(atPath: legacy) }
    check(!FileManager.default.fileExists(atPath: legacy), "legacy cache dropped")
    check(defaults.integer(forKey: "assistant.speechCacheVersion") == 2, "cache version stored")
    let two = "Готово. Сейчас открою смету и покажу итог по материалам."

    // A: живой голос; повтор — из кэша, без сервера.
    speechScript = ok("aaa")
    await voice.say(two)
    check(speechCalls.count == 2 && playedAudio.count == 2, "A: two chunks by the server voice")
    await voice.say(two)
    check(speechCalls.count == 2 && playedAudio.count == 4, "A: repeat from the cache")

    // B: запасной голос звучит, но в кэш не идёт.
    speechScript = ok("bbb", fallback: true)
    await voice.say("Новая фраза запасным голосом.")
    await voice.say("Новая фраза запасным голосом.")
    check(speechCalls.count == 4 && playedAudio.count == 6, "B: fallback voice is not cached")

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
    let d = speechCalls.count, dp = playedAudio.count
    await voice.say("Фраза с осечкой.")
    check(speechCalls.count == d + 2 && playedAudio.count == dp + 1, "D: one quick retry keeps the server voice")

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

    // F: без связи — звучат только готовые фразы тем же живым голосом, без сервера; новые — текстом. Голоса iPhone нет.
    speechScript = ok("ccc")
    let f = speechCalls.count, fp = playedAudio.count
    await voice.sayOffline(two)
    check(speechCalls.count == f && playedAudio.count == fp + 2 && voice.silentReason == nil, "F: offline → cached phrases by the live voice")
    await voice.sayOffline("Без связи понимаю простые команды.")
    check(speechCalls.count == f && playedAudio.count == fp + 2 && voice.revealed == voice.caption.count && voice.silentReason == nil,
          "F: offline → a new phrase as text, no server")
    let f2 = playedAudio.count
    await voice.say("Связь вернулась, говорю живым голосом.")
    check(playedAudio.count == f2 + 1, "F: online again → live voice")
    voice.conversationEnded()

    // G: сервер не ответил — остаток реплики текстом и строка «почему»; следующая реплика — снова живой голос.
    let failing: (String) throws -> AssistantSpeechAudio = { _ in throw AssistantClientError.server(status: 500, message: "") }
    speechScript = failing
    let g0 = playedAudio.count
    await voice.say("Ещё одна новая фраза.")
    check(playedAudio.count == g0 && voice.revealed == voice.caption.count && voice.silentReason != nil && voice.notice == nil,
          "G: failure → text with a reason")
    speechScript = ok("ccc")
    let gp = playedAudio.count
    await voice.say("Реплика после осечки живым голосом.")
    check(playedAudio.count == gp + 1 && voice.silentReason == nil, "G: one failure does not stop the live voice")
    // Две осечки подряд — 2 минуты без ожидания сервера: готовые фразы звучат, новые — текстом.
    speechScript = failing
    await voice.say("Тишина номер один.")
    check(voice.notice == nil, "G: one failure in a row is not a pause")
    await voice.say("Молчание номер два.")
    check(voice.notice != nil, "G: two failures in a row → pause with a notice")
    speechScript = ok("ccc")
    let g2 = speechCalls.count, gp2 = playedAudio.count
    await voice.say("Пока пауза, новая фраза текстом.")
    check(speechCalls.count == g2 && playedAudio.count == gp2 && voice.silentReason == voice.notice, "G: paused → no server wait, text with the reason")
    await voice.say(two)
    check(speechCalls.count == g2 && playedAudio.count == gp2 + 2, "G: paused → cached phrases still by the live voice")
    // Новый разговор паузу не снимает: молчащий сервер не ждём по 6 с.
    voice.conversationEnded()
    await voice.say("Новый разговор во время паузы.")
    check(speechCalls.count == g2, "G: the pause outlives the conversation")
    // «Послушать» спрашивает сервер всегда; новая фраза с сервера снимает паузу.
    await voice.preview()
    check(voice.notice == nil, "G: a fresh server phrase lifts the pause")
    // Кэш заглушки различает фразы по первым буквам: «Послушать» из кэша не должно мешать проверке отказа ниже
    // (готовая фраза для неё — снова в кэше).
    try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
    let g3 = playedAudio.count
    await voice.say("После паузы снова живой голос.")
    check(playedAudio.count == g3 + 1 && voice.silentReason == nil, "G: live voice again after the pause")
    await voice.say(two)

    // Ролик‑подсказка — живым голосом, даже когда «Отвечать голосом» выключено; ответы тогда — только текстом.
    defaults.set(false, forKey: HumanVoice.speakKey)
    let n = playedAudio.count, nc = speechCalls.count
    await voice.say("Выключено — только текст.")
    check(playedAudio.count == n && speechCalls.count == nc && voice.revealed == voice.caption.count, "answers off → text only")
    await voice.narrate("Ролик живым голосом.")
    check(playedAudio.count == n + 1, "narration ignores the answers setting")
    defaults.removeObject(forKey: HumanVoice.speakKey)

    // Частые фразы — заранее, раз за запуск: потом звучат сразу, в том числе без связи.
    let w = speechCalls.count
    voice.warmUp([(text: "Секунду…", emotion: nil), (text: "Всегда рада помочь!", emotion: "good")])
    // Обе фразы спрошены у сервера, и ответ записан в кэш (запись — после ответа сервера, в фоне).
    await settle { speechCalls.count >= w + 2 && speechCalls[w..<(w + 2)].allSatisfy { cached($0, "ccc") } }
    let wp = playedAudio.count
    await voice.sayOffline("Всегда рада помочь!", emotion: "good")
    check(speechCalls.count == w + 2 && playedAudio.count == wp + 1, "warm-up: phrases cached ahead, played offline")
    voice.warmUp([(text: "Секунду…", emotion: nil)])
    try? await Task.sleep(for: .milliseconds(100))
    check(speechCalls.count == w + 2, "warm-up: once per launch")

    // E: голос на сегодня исчерпан (402 — прежний сервер) — новые фразы текстом, готовые — тем же живым голосом. О кредитах
    // за голос не говорим: ответ вслух входит в вопрос.
    voice.conversationEnded()
    speechScript = { _ in throw AssistantClientError.server(status: 402, message: "") }
    let e = playedAudio.count, ec = speechCalls.count
    await voice.preview()
    check(playedAudio.count == e && speechCalls.count - ec <= 2, "E: refusal → text, no retry")
    // Вторую фразу «Послушать» спрашивают заранее, вместе с первой. Её запрос мог уйти до отмены, а на загруженной
    // машине дойти до сервера уже после preview() — он не в счёт. Запросов других фраз при отказе быть не должно.
    let previewed = voice.caption
    func asked(since start: Int) -> [String] { speechCalls[start...].filter { !previewed.contains($0) } }
    let c2 = speechCalls.count, p2 = playedAudio.count
    await voice.say(two)
    check(asked(since: c2).isEmpty && playedAudio.count == p2 + 2, "E: while refused, cached phrases still play by the live voice")
    await voice.say("Отказ: новая фраза.")
    check(asked(since: c2).isEmpty && voice.notice?.contains("исчерпан") == true && voice.notice?.contains("кредит") == false && voice.silentReason == voice.notice,
          "E: new phrases as text; the panel and settings say why")
    // Сервер помощника снова ответил (ответ оплачен — значит, и озвучку есть чем оплатить): живой голос снова.
    speechScript = ok("ccc")
    voice.serverAnswered()
    let e3 = playedAudio.count
    await voice.say("Кредиты есть, снова живой голос.")
    check(playedAudio.count == e3 + 1 && voice.notice == nil && voice.silentReason == nil, "E: after the assistant answered, the live voice is back")
    // Лимит озвучки на день ответ помощника не снимает.
    speechScript = { _ in throw AssistantClientError.server(status: 429, message: "") }
    await voice.say("Лимит дня исчерпан.")
    voice.serverAnswered()
    speechScript = ok("ccc")
    let e4 = speechCalls.count
    await voice.say("Сверх лимита ещё фраза.")
    check(asked(since: e4).isEmpty && voice.notice != nil && voice.notice?.contains("кредит") == false,
          "E: the daily limit is not lifted by an assistant answer")
}
await run()
try? FileManager.default.removeItem(at: UserDataPaths.assistantSpeechCache)
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
