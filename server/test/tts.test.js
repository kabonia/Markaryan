// Озвучка помощника: проверка запроса, кэш на диске (ключ — и от того, чей голос; уборка давних фраз), порядок
// голосов (модели OpenRouter по очереди → Yandex SpeechKit), запасной голос не подменяет голос помощника, голос
// разговора (prefer) — первый, быстрая осечка — ещё попытка тем же голосом, страховка скорости (медленная модель —
// рядом следующая), один голос навсегда (lock), разбор потока SpeechKit. Сеть подменена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';

process.env.NODE_ENV = 'test';
const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tts-'));
config.openrouter.apiKey = 'sk-or-test';
config.openrouter.base = 'https://openrouter.ai/api/v1';
config.openrouter.ttsModels = ['elevenlabs/eleven-v3-conversational', 'microsoft/mai-voice-2.1-flash'];
config.yandex.apiKey = 'ya-key';
config.yandex.folderId = 'b1folder';
config.tts.providers = ['openrouter', 'yandex'];
const tts = await import('../src/tts.js');
const { parseSpeechChunks } = await import('../src/providers/yandex.js');
const { speechVoice } = await import('../src/providers/openrouter.js');

const MP3 = (tag) => Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0x64]), Buffer.alloc(600, tag)]);
const calls = [];
let script = () => { throw new Error('нет ответа'); };
globalThis.fetch = async (url, options = {}) => {
  const call = { url: String(url), headers: options.headers || {}, body: options.body ? JSON.parse(options.body) : null };
  calls.push(call);
  return script(call);
};
const audio = (bytes, type = 'audio/mpeg') => new Response(bytes, { status: 200, headers: { 'content-type': type } });
const jsonError = (status, message) => new Response(JSON.stringify({ error: { code: status, message } }), { status, headers: { 'content-type': 'application/json' } });

test('запрос озвучки: текст, голос, интонация, скорость, язык', () => {
  assert.throws(() => tts.normalize({}), (e) => e.status === 400);
  assert.throws(() => tts.normalize({ text: '😊 **' }), (e) => e.status === 400);
  const input = tts.normalize({ text: '  **Готово!** Убрала ковёр 😊  ', voice: 'robot', emotion: 'angry', speed: 3, language: 'ru-RU' });
  assert.deepEqual(input, { text: 'Готово! Убрала ковёр', voice: 'female', emotion: 'neutral', speed: 1.3, language: 'ru' });
  assert.equal(tts.normalize({ text: 'ok', speed: 0.2, language: 'de' }).speed, 0.8);
  assert.equal(tts.normalize({ text: 'ok', language: 'de' }).language, 'ru');
  // Голос разговора — метка из прошлого ответа (12 знаков hex); другое не принимается.
  assert.equal(tts.normalize({ text: 'ok', prefer: '0123456789ab' }).prefer, '0123456789ab');
  assert.ok(!('prefer' in tts.normalize({ text: 'ok', prefer: 'openrouter:x' })));
  assert.ok(!('prefer' in tts.normalize({ text: 'ok', prefer: 42 })));
  const long = tts.normalize({ text: 'Это фраза про ремонт. '.repeat(60) });
  assert.ok(long.text.length <= 700);
  assert.match(long.text, /\.$/);
  // Ключ кэша — от того, что и как сказать.
  const a = tts.normalize({ text: 'Секунду', voice: 'female' });
  assert.equal(tts.cacheKey(a), tts.cacheKey({ ...a }));
  assert.notEqual(tts.cacheKey(a), tts.cacheKey({ ...a, voice: 'male' }));
  assert.notEqual(tts.cacheKey(a), tts.cacheKey({ ...a, emotion: 'good' }));
  // …и от того, чей голос: фраза запасного голоса — под своим ключом.
  assert.equal(tts.cacheKey(a), tts.cacheKey(a, 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc'));
  assert.notEqual(tts.cacheKey(a), tts.cacheKey(a, 'yandex:alena'));
  assert.match(tts.voiceTag('yandex:alena'), /^[0-9a-f]{12}$/);
  assert.equal(tts.voiceTag('yandex:alena'), tts.voiceTag('yandex:alena'));
  assert.notEqual(tts.voiceTag('yandex:alena'), tts.voiceTag('yandex:filipp'));
});

test('голоса по порядку: модели OpenRouter, затем SpeechKit; голоса другого пола в списке нет', () => {
  assert.deepEqual(tts.voices({ voice: 'female', language: 'ru' }).map((v) => v.id), [
    'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc',
    'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash',
    'yandex:alena',
  ]);
  assert.deepEqual(tts.voices({ voice: 'female', language: 'ru' }).map((v) => v.primary), [true, false, false]);
  // Голос разговора — первый; голос помощника остаётся помощника (primary), чужая метка не меняет порядок.
  const alena = tts.voices({ voice: 'female', language: 'ru', prefer: tts.voiceTag('yandex:alena') });
  assert.deepEqual(alena.map((v) => v.id), ['yandex:alena', 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc',
    'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash']);
  assert.deepEqual(alena.map((v) => v.primary), [false, true, false]);
  assert.equal(tts.voices({ voice: 'male', language: 'ru', prefer: tts.voiceTag('yandex:alena') })[0].id,
    'openrouter:elevenlabs/eleven-v3-conversational:l7kNoIfnJKPg7779LI2t', 'женский голос разговора не подходит мужскому');
  assert.deepEqual(tts.voices({ voice: 'male', language: 'en' }).map((v) => v.id).at(-1), 'yandex:john');
  assert.ok(!tts.voices({ voice: 'female', language: 'en' }).some((v) => v.provider === 'yandex'), 'женский английский — не мужским john');
  assert.ok(!tts.voices({ voice: 'female', language: 'es' }).some((v) => v.provider === 'yandex'));
});

test('голоса моделей: по умолчанию, по языку и из .env', () => {
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'female'), 'QtY3JBOUKEB5xzrRfOKc');
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'male'), 'l7kNoIfnJKPg7779LI2t');
  assert.equal(speechVoice('microsoft/mai-voice-2.1-flash', 'female', 'ru'), 'ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(speechVoice('microsoft/mai-voice-2.1', 'male', 'es'), 'es-MX-Alejo:MAI-Voice-2.1');
  assert.equal(speechVoice('unknown/voice-model', 'female'), null);
  process.env.OPENROUTER_TTS_VOICE_FEMALE = 'elevenlabs=matilda, microsoft/mai-voice-2.1-flash=ru-RU-Harper:MAI-Voice-2.1-Flash';
  try {
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'female'), 'matilda');
    assert.equal(speechVoice('microsoft/mai-voice-2.1-flash', 'female', 'en'), 'ru-RU-Harper:MAI-Voice-2.1-Flash');
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'male'), 'l7kNoIfnJKPg7779LI2t');
  } finally { delete process.env.OPENROUTER_TTS_VOICE_FEMALE; }
});

test('женский голос ElevenLabs — ID библиотеки: уходит в OpenRouter буква в букву, фразы прежнего голоса из кэша не звучат', async () => {
  const ID = 'QtY3JBOUKEB5xzrRfOKc';
  const input = tts.normalize({ text: 'Проверка нового голоса', voice: 'female' });
  const old = 'openrouter:elevenlabs/eleven-v3-conversational:jessica';
  assert.notEqual(tts.cacheKey(input), tts.cacheKey(input, old), 'у прежнего голоса свой ключ кэша');
  // Фраза прежнего голоса уже лежит в кэше (его ставили настройкой) — новый голос её не берёт.
  script = () => audio(MP3(41));
  process.env.OPENROUTER_TTS_VOICE_FEMALE = 'elevenlabs=jessica';
  try {
    calls.length = 0;
    assert.equal((await tts.speak(input)).voice, old, 'настройка главнее голоса по умолчанию');
    assert.equal(calls[0].body.voice, 'jessica');
    assert.ok(tts.cachedVoice(input));
  } finally { delete process.env.OPENROUTER_TTS_VOICE_FEMALE; }
  assert.equal(tts.cachedVoice(input), null);
  script = () => audio(MP3(42));
  calls.length = 0;
  const said = await tts.speak(input);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].body.voice, ID);
  assert.equal(said.cached, false);
  assert.deepEqual(said.audio, MP3(42));
  // Метка прежнего голоса от приложения (prefer) очередь не меняет.
  assert.equal(tts.voices({ voice: 'female', language: 'ru', prefer: tts.voiceTag(old) })[0].id, `openrouter:elevenlabs/eleven-v3-conversational:${ID}`);
});

test('OpenRouter: первая модель упала — отвечает следующая (запасной голос); голос помощника вернулся — фраза звучит им', async () => {
  calls.length = 0;
  script = (call) => (call.body.model.startsWith('elevenlabs/') ? jsonError(503, 'provider down') : audio(MP3(1)));
  const input = tts.normalize({ text: 'Готово, убрала ковёр!', voice: 'female', emotion: 'excited', speed: 1.1, language: 'ru' });
  let counted = 0;
  const first = await tts.speak(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(first.provider, 'openrouter');
  assert.equal(first.cached, false);
  assert.equal(first.fallback, true, 'запасной голос');
  assert.equal(first.voice, 'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(first.type, 'audio/mpeg');
  assert.deepEqual(first.audio, MP3(1));
  assert.equal(counted, 1);
  // Быстрая осечка голоса помощника — ещё одна попытка им же, потом запасной.
  assert.equal(calls.length, 3);
  assert.deepEqual(calls.map((c) => c.body.model), ['elevenlabs/eleven-v3-conversational', 'elevenlabs/eleven-v3-conversational', 'microsoft/mai-voice-2.1-flash']);
  const [eleven, , mai] = calls;
  assert.equal(eleven.url, 'https://openrouter.ai/api/v1/audio/speech');
  assert.equal(eleven.headers.Authorization, 'Bearer sk-or-test');
  assert.equal(eleven.body.voice, 'QtY3JBOUKEB5xzrRfOKc');
  assert.equal(eleven.body.input, '[excited] Готово, убрала ковёр!', 'интонация Eleven v3 — тегом');
  assert.equal(eleven.body.response_format, 'mp3');
  assert.equal(eleven.body.speed, 1.1);
  assert.deepEqual(eleven.body.provider, { options: { elevenlabs: { language_code: 'ru' } } });
  assert.equal(mai.body.model, 'microsoft/mai-voice-2.1-flash');
  assert.equal(mai.body.voice, 'ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(mai.body.input, 'Готово, убрала ковёр!');

  // Голос помощника снова отвечает: фраза звучит им, а не запасным голосом из кэша — голос не скачет.
  assert.equal(tts.cachedVoice(input), null, 'запасной голос в кэше — не голос помощника');
  calls.length = 0;
  script = () => audio(MP3(4));
  const back = await tts.speak(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(back.fallback, false);
  assert.equal(back.voice, 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc');
  assert.deepEqual(back.audio, MP3(4));
  assert.equal(calls.length, 1);
  assert.equal(counted, 2);
  // Повтор — из кэша голосом помощника: без сети и без лимита.
  const again = await tts.speak(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(again.cached, true);
  assert.equal(again.fallback, false);
  assert.equal(again.provider, 'openrouter');
  assert.deepEqual(again.audio, MP3(4));
  assert.equal(calls.length, 1, 'из кэша — без сети');
  assert.equal(counted, 2, 'из кэша — без лимита');
  assert.deepEqual(tts.cachedVoice(input).audio, MP3(4));
  // Голос помощника снова молчит (и сбоил только что — второй попытки нет): новую фразу говорит запасной голос, уже
  // сказанную им — берёт из его кэша.
  calls.length = 0;
  script = (call) => (call.body.model.startsWith('elevenlabs/') ? jsonError(503, 'provider down') : audio(MP3(5)));
  const late = tts.normalize({ text: 'Сейчас посмотрю.', voice: 'female' });
  assert.equal((await tts.speak(late)).fallback, true);
  assert.equal(calls.length, 2);
  calls.length = 0;
  const repeat = await tts.speak(late);
  assert.equal(repeat.fallback, true);
  assert.equal(repeat.cached, true);
  assert.deepEqual(repeat.audio, MP3(5));
  assert.equal(calls.length, 1, 'только попытка голосом помощника; запасной — из кэша');
  // Одинаковые фразы одновременно — одна озвучка.
  calls.length = 0;
  script = async () => { await new Promise((r) => setTimeout(r, 30)); return audio(MP3(2)); };
  const same = tts.normalize({ text: 'Секунду', voice: 'male' });
  const [x, y] = await Promise.all([tts.speak(same), tts.speak(same)]);
  assert.deepEqual(x.audio, y.audio);
  assert.equal(calls.length, 1);
});

test('одна осечка голоса помощника — вторая попытка им же, голос не меняется', async () => {
  calls.length = 0;
  let failed = 0;
  script = () => (failed++ === 0 ? jsonError(503, 'blip') : audio(MP3(8)));
  const result = await tts.speak(tts.normalize({ text: 'Минутку, считаю.', voice: 'male' }));
  assert.equal(result.voice, 'openrouter:elevenlabs/eleven-v3-conversational:l7kNoIfnJKPg7779LI2t');
  assert.equal(result.fallback, false);
  assert.deepEqual(calls.map((c) => c.body.model), ['elevenlabs/eleven-v3-conversational', 'elevenlabs/eleven-v3-conversational']);
  // Голос сбоит прямо сейчас — без второй попытки, сразу следующий: ответ не задерживается.
  calls.length = 0;
  script = (call) => (call.body.model.startsWith('elevenlabs/') ? jsonError(503, 'down') : audio(MP3(9)));
  const next = await tts.speak(tts.normalize({ text: 'Ещё минутку.', voice: 'male' }));
  assert.equal(next.fallback, true);
  assert.deepEqual(calls.map((c) => c.body.model), ['elevenlabs/eleven-v3-conversational', 'microsoft/mai-voice-2.1-flash']);
});

test('голос разговора (prefer) — первый: разговор, начатый запасным голосом, им и продолжается', async () => {
  calls.length = 0;
  const said = MP3(6);
  script = (call) => (call.url.includes('openrouter.ai') ? audio(MP3(7))
    : new Response(`${JSON.stringify({ result: { audioChunk: { data: said.toString('base64') } } })}\n`, { status: 200, headers: { 'content-type': 'application/json' } }));
  const prefer = tts.voiceTag('yandex:alena');
  const input = tts.normalize({ text: 'Секунду, открываю смету.', voice: 'female', prefer });
  const result = await tts.speak(input);
  assert.equal(result.voice, 'yandex:alena');
  assert.equal(result.fallback, true, 'не голос помощника — приложение его не кэширует');
  assert.deepEqual(result.audio, said);
  assert.equal(calls.length, 1);
  assert.ok(calls[0].url.includes('yandex'), 'голос помощника не звали: он работает, но разговор идёт другим');
  // Повтор в том же разговоре — из кэша этим же голосом; без метки — голос помощника, его в кэше нет.
  assert.deepEqual(tts.cachedVoice(input).audio, said);
  assert.equal(tts.cachedVoice(input).fallback, true);
  const { prefer: _, ...plain } = input;
  assert.equal(tts.cachedVoice(plain), null);
  // Метка голоса, которого больше нет (сменили модели), — не мешает: говорит голос помощника.
  calls.length = 0;
  const gone = await tts.speak({ ...plain, text: 'Готово, смета открыта.', prefer: tts.voiceTag('openrouter:old/model:x') });
  assert.equal(gone.voice, 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc');
  assert.equal(gone.fallback, false);
});

test('OpenRouter: первая модель молчит — вторая запускается рядом и отвечает; быстрая первая — вторую не трогаем', async () => {
  const hedge = config.tts.hedgeMs;
  config.tts.hedgeMs = 40;
  // Первая отвечает через 400 мс, вторая сразу: звучит вторая, не дожидаясь первой.
  calls.length = 0;
  script = async (call) => { if (call.body.model.startsWith('elevenlabs/')) { await new Promise((r) => setTimeout(r, 400)); return audio(MP3(3)); } return audio(MP3(4)); };
  const started = Date.now();
  const slow = await tts.speak(tts.normalize({ text: 'Сейчас посчитаю смету' }));
  assert.deepEqual(slow.audio, MP3(4));
  assert.ok(Date.now() - started < 350, `ждали ${Date.now() - started} мс`);
  assert.equal(calls.length, 2);
  // Ответила вторая модель — это её голос (приложение продолжит разговор им).
  assert.equal(slow.voice, 'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(slow.fallback, true);
  // Первая успела до страховки — второй запрос не уходит.
  calls.length = 0;
  script = async () => audio(MP3(5));
  const fast = await tts.speak(tts.normalize({ text: 'Сохранила замеры' }));
  assert.deepEqual(fast.audio, MP3(5));
  await new Promise((r) => setTimeout(r, 80));
  assert.equal(calls.length, 1);
  // Первая медленная, вторая упала: дожидаемся первой.
  calls.length = 0;
  script = async (call) => { if (call.body.model.startsWith('elevenlabs/')) { await new Promise((r) => setTimeout(r, 120)); return audio(MP3(6)); } return jsonError(503, 'provider down'); };
  const patient = await tts.speak(tts.normalize({ text: 'Открываю чертёж' }));
  assert.deepEqual(patient.audio, MP3(6));
  assert.equal(calls.length, 2);
  // TTS_HEDGE_MS=0 — строго по очереди.
  config.tts.hedgeMs = 0;
  calls.length = 0;
  script = async (call) => { if (call.body.model.startsWith('elevenlabs/')) { await new Promise((r) => setTimeout(r, 120)); return audio(MP3(7)); } return audio(MP3(8)); };
  const serial = await tts.speak(tts.normalize({ text: 'Добавила окно' }));
  assert.deepEqual(serial.audio, MP3(7));
  assert.equal(calls.length, 1);
  config.tts.hedgeMs = hedge;
  // Опоздавшая первая модель тоже оплачена — её фраза в кэше голосом помощника: в следующий раз звучит сразу им.
  const late = tts.normalize({ text: 'Сейчас посчитаю смету' });
  for (let i = 0; i < 50 && !tts.cachedVoice(late); i += 1) await new Promise((r) => setTimeout(r, 20));
  assert.deepEqual(tts.cachedVoice(late)?.audio, MP3(3));
  assert.equal(tts.cachedVoice(late).fallback, false);
});

test('ключ OpenRouter не подошёл — остальные модели не пробуем, отвечает Yandex SpeechKit', async () => {
  calls.length = 0;
  const chunks = [MP3(3).subarray(0, 300), MP3(3).subarray(300)];
  script = (call) => {
    if (call.url.includes('openrouter.ai')) return jsonError(401, 'bad key');
    const lines = chunks.map((c, i) => JSON.stringify({ result: { audioChunk: { data: c.toString('base64') }, startMs: String(i * 100) } })).join('\n');
    return new Response(`${lines}\n`, { status: 200, headers: { 'content-type': 'application/json' } });
  };
  const result = await tts.speak(tts.normalize({ text: 'Сделала, смотрите.', emotion: 'good', speed: 1.2 }));
  assert.equal(result.provider, 'yandex');
  assert.equal(result.fallback, true);
  assert.equal(result.voice, 'yandex:alena');
  assert.deepEqual(result.audio, MP3(3));
  assert.equal(calls.length, 2, 'одна попытка OpenRouter и SpeechKit');
  const ya = calls[1];
  assert.equal(ya.url, 'https://tts.api.cloud.yandex.net/tts/v3/utteranceSynthesis');
  assert.equal(ya.headers.Authorization, 'Api-Key ya-key');
  assert.deepEqual(ya.body.hints, [{ voice: 'alena' }, { role: 'good' }, { speed: 1.2 }]);
  assert.deepEqual(ya.body.outputAudioSpec, { containerAudio: { containerAudioType: 'MP3' } });
  assert.equal(ya.body.text, 'Сделала, смотрите.');
  // Мужской голос SpeechKit без роли; извинение — нейтрально.
  calls.length = 0;
  await tts.speak(tts.normalize({ text: 'Простите, не вышло.', voice: 'male', emotion: 'sorry' }));
  assert.deepEqual(calls[1].body.hints, [{ voice: 'filipp' }, { speed: 1 }]);
});

test('все провайдеры упали или нет голоса для языка — ошибка (приложение покажет ответ текстом)', async () => {
  calls.length = 0;
  script = (call) => (call.url.includes('openrouter.ai') ? jsonError(500, 'down') : jsonError(500, 'down'));
  await assert.rejects(tts.speak(tts.normalize({ text: 'Hola, listo', language: 'es' })), (e) => e.status >= 500);
  assert.ok(calls.every((c) => c.url.includes('openrouter.ai')), 'для испанского у SpeechKit голоса нет — его не зовём');
  assert.ok(calls.length >= 2 && calls.length <= 3, 'обе модели OpenRouter; первая — не больше двух раз');
  // Пустой звук — тоже сбой.
  script = () => audio(Buffer.alloc(10));
  config.tts.providers = ['openrouter'];
  try { await assert.rejects(tts.speak(tts.normalize({ text: 'Пусто' })), (e) => e.status === 502); } finally { config.tts.providers = ['openrouter', 'yandex']; }
});

test('один голос (lock): только голос помощника — ни запасной модели, ни SpeechKit, ни голоса разговора', async () => {
  const input = tts.normalize({ text: 'Голос не меняется никогда.', voice: 'female', lock: true, prefer: tts.voiceTag('yandex:alena') });
  assert.equal(input.lock, true);
  assert.equal(tts.normalize({ text: 'Без замка.', lock: 'yes' }).lock, undefined, 'только true');
  assert.deepEqual(tts.voices(input).map((v) => v.id), ['openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc']);
  // Голос помощника отвечает медленно — рядом никого не запускаем, ждём его.
  calls.length = 0;
  script = () => new Promise((resolve) => setTimeout(() => resolve(audio(MP3(11))), config.tts.hedgeMs + 200));
  const slow = await tts.speak(input);
  assert.equal(slow.fallback, false);
  assert.equal(slow.voice, 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc');
  assert.deepEqual(calls.map((c) => c.body.model), ['elevenlabs/eleven-v3-conversational']);
  // Голос помощника упал — ещё попытка им же (даже если сбоил только что), запасных нет: ошибка.
  calls.length = 0;
  script = () => jsonError(503, 'down');
  await assert.rejects(tts.speak({ ...input, text: 'Совсем новая фраза без запасных.' }), (e) => e.status >= 500);
  assert.deepEqual(calls.map((c) => c.body.model), ['elevenlabs/eleven-v3-conversational', 'elevenlabs/eleven-v3-conversational']);
  assert.ok(calls.every((c) => c.url.includes('openrouter.ai')), 'SpeechKit не зовём');
  // Готовая фраза голоса помощника — из кэша, как обычно.
  assert.deepEqual(tts.cachedVoice(input).audio, MP3(11));
});

test('одна фраза сразу от новой (lock) и старой сборки: у старой — запасной голос, у новой — отказ, друг другу не мешают', async () => {
  const main = (call) => (call.body.model?.startsWith('elevenlabs/') ? jsonError(503, 'down') : audio(MP3(12)));
  for (const [text, lockFirst] of [['Одна фраза, новая сборка первой.', true], ['Одна фраза, старая сборка первой.', false]]) {
    script = main;
    const old = tts.normalize({ text }), locked = tts.normalize({ text, lock: true });
    const ask = (input) => tts.speak(input).then((r) => r, (error) => ({ error }));
    const jobs = lockFirst ? [ask(locked), ask(old)] : [ask(old), ask(locked)];
    const [a, b] = await Promise.all(jobs);
    const [forLocked, forOld] = lockFirst ? [a, b] : [b, a];
    assert.equal(forOld.error, undefined, 'старая сборка слышит запасной голос');
    assert.equal(forOld.fallback, true);
    assert.deepEqual(forOld.audio, MP3(12));
    assert.ok(forLocked.error?.status >= 500, 'новой запасной голос не отдаём — она покажет текст');
  }
});

test('поток SpeechKit: строки, склеенные объекты, переносы внутри, ошибка посреди потока', () => {
  const a = Buffer.from('первый кусок'), b = Buffer.from(' и второй');
  const chunk = (buf) => ({ result: { audioChunk: { data: buf.toString('base64') }, textChunk: { text: 'ok } {' } } });
  assert.deepEqual(parseSpeechChunks(`${JSON.stringify(chunk(a))}\n${JSON.stringify(chunk(b))}\n`), Buffer.concat([a, b]));
  assert.deepEqual(parseSpeechChunks(`${JSON.stringify(chunk(a))}${JSON.stringify(chunk(b))}`), Buffer.concat([a, b]));
  assert.deepEqual(parseSpeechChunks(`[${JSON.stringify(chunk(a), null, 2)},\r\n${JSON.stringify(chunk(b), null, 2)}]`), Buffer.concat([a, b]));
  assert.deepEqual(parseSpeechChunks(JSON.stringify({ audioChunk: { data: a.toString('base64') } })), a);
  assert.deepEqual(parseSpeechChunks('{"result":{"audioChunk":{"data":"'), Buffer.alloc(0), 'оборванный кусок пропускается');
  assert.throws(() => parseSpeechChunks(`${JSON.stringify(chunk(a))}\n{"error":{"grpcCode":3,"httpCode":400,"message":"bad text"}}\n`), /bad text/);
});

test('кэш прежних версий (ключ без голоса) и чужого голоса не звучит вместо голоса помощника', () => {
  const dir = path.join(config.dataDir, 'tts-cache');
  fs.mkdirSync(dir, { recursive: true });
  const input = tts.normalize({ text: 'Минутку.', voice: 'female' });
  const legacy = crypto.createHash('sha256').update(JSON.stringify([input.text, input.voice, input.emotion, input.speed, input.language])).digest('hex');
  const put = (key) => fs.writeFileSync(path.join(dir, `${key}.tts`), Buffer.concat([Buffer.from('{"type":"audio/mpeg","provider":"openrouter"}\n'), MP3(6)]));
  put(legacy);
  put(tts.cacheKey(input, 'yandex:alena'));
  assert.equal(tts.cachedVoice(input), null);
  put(tts.cacheKey(input));
  const hit = tts.cachedVoice(input);
  assert.equal(hit.voice, 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc');
  assert.equal(hit.fallback, false);
});

test('кэш: старше срока и сверх размера — давно не звучавшие удаляются первыми', () => {
  const dir = path.join(config.dataDir, 'tts-cache');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  const now = Date.now() / 1000;
  const put = (name, kb, ageSec) => {
    const file = path.join(dir, name);
    fs.writeFileSync(file, Buffer.alloc(kb * 1024));
    fs.utimesSync(file, now - ageSec, now - ageSec);
  };
  put('old.tts', 10, 40 * 86_400);
  put('a.tts', 100, 5_000);
  put('b.tts', 100, 4_000);
  put('c.tts', 100, 3_000);
  put('d.tts', 100, 10);
  put('broken.tts.tmp', 5, 3_600);
  const result = tts.pruneCache({ maxBytes: 300 * 1024, maxAgeMs: 30 * 86_400_000 });
  const left = fs.readdirSync(dir).sort();
  // 400 КБ при пределе 300 → до 80 % (240 КБ): уходят a и b, остаются c и d.
  assert.deepEqual(left, ['c.tts', 'd.tts']);
  assert.equal(result.files, 2);
  assert.equal(result.removed, 4);
  // Испорченный файл кэша не отдаётся.
  fs.writeFileSync(path.join(dir, `${'0'.repeat(64)}.tts`), 'мусор без заголовка');
  assert.equal(tts.cached('0'.repeat(64)), null);
});

test('голос по умолчанию — как у первой Ники: ElevenLabs v3 Conversational, запасной — быстрый MAI-Voice 2.1 Flash', async () => {
  const saved = process.env.OPENROUTER_TTS_MODELS;
  delete process.env.OPENROUTER_TTS_MODELS;
  try {
    const { config: fresh } = await import('../src/config.js?tts-default');
    assert.deepEqual(fresh.openrouter.ttsModels, ['elevenlabs/eleven-v3-conversational', 'microsoft/mai-voice-2.1-flash']);
    assert.ok(!fresh.openrouter.ttsModels.includes('microsoft/mai-voice-2.1'), 'медленная полная MAI-Voice 2.1 (≈1 с на фразу) — не по умолчанию');
  } finally {
    if (saved !== undefined) process.env.OPENROUTER_TTS_MODELS = saved;
  }
});

test('голос ElevenLabs сняли (403 модели или голоса) — сразу запасной MAI-Voice Flash, а не тишина', async () => {
  calls.length = 0;
  script = (call) => (call.body.model.startsWith('elevenlabs/') ? jsonError(403, 'voice is no longer available') : audio(MP3(11)));
  const result = await tts.speak(tts.normalize({ text: 'Открываю смету кухни.', voice: 'female' }));
  assert.equal(result.provider, 'openrouter');
  assert.equal(result.fallback, true);
  assert.equal(result.voice, 'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.ok(calls.some((c) => c.body?.model === 'microsoft/mai-voice-2.1-flash'), 'другая модель OpenRouter пробуется');
  assert.ok(calls.every((c) => c.url.includes('openrouter.ai')), 'до SpeechKit дело не дошло');
});
