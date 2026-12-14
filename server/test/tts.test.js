// Озвучка помощника: проверка запроса, кэш на диске (ключ не зависит от провайдера, уборка давних фраз), порядок
// провайдеров (модели OpenRouter по очереди → Yandex SpeechKit), разбор потока SpeechKit. Сеть подменена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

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
  const long = tts.normalize({ text: 'Это фраза про ремонт. '.repeat(60) });
  assert.ok(long.text.length <= 700);
  assert.match(long.text, /\.$/);
  // Ключ кэша — от того, что и как сказать.
  const a = tts.normalize({ text: 'Секунду', voice: 'female' });
  assert.equal(tts.cacheKey(a), tts.cacheKey({ ...a }));
  assert.notEqual(tts.cacheKey(a), tts.cacheKey({ ...a, voice: 'male' }));
  assert.notEqual(tts.cacheKey(a), tts.cacheKey({ ...a, emotion: 'good' }));
});

test('голоса моделей: по умолчанию, по языку и из .env', () => {
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'female'), 'jessica');
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'male'), 'eric');
  assert.equal(speechVoice('microsoft/mai-voice-2.1-flash', 'female', 'ru'), 'ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(speechVoice('microsoft/mai-voice-2.1', 'male', 'es'), 'es-MX-Alejo:MAI-Voice-2.1');
  assert.equal(speechVoice('unknown/voice-model', 'female'), null);
  process.env.OPENROUTER_TTS_VOICE_FEMALE = 'elevenlabs=matilda, microsoft/mai-voice-2.1-flash=ru-RU-Harper:MAI-Voice-2.1-Flash';
  try {
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'female'), 'matilda');
    assert.equal(speechVoice('microsoft/mai-voice-2.1-flash', 'female', 'en'), 'ru-RU-Harper:MAI-Voice-2.1-Flash');
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'male'), 'eric');
  } finally { delete process.env.OPENROUTER_TTS_VOICE_FEMALE; }
});

test('OpenRouter: первая модель упала — отвечает следующая; повтор — из кэша без сети и без лимита', async () => {
  calls.length = 0;
  script = (call) => (call.body.model.startsWith('elevenlabs/') ? jsonError(503, 'provider down') : audio(MP3(1)));
  const input = tts.normalize({ text: 'Готово, убрала ковёр!', voice: 'female', emotion: 'excited', speed: 1.1, language: 'ru' });
  let counted = 0;
  const first = await tts.speak(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(first.provider, 'openrouter');
  assert.equal(first.cached, false);
  assert.equal(first.type, 'audio/mpeg');
  assert.deepEqual(first.audio, MP3(1));
  assert.equal(counted, 1);
  assert.equal(calls.length, 2);
  const [eleven, mai] = calls;
  assert.equal(eleven.url, 'https://openrouter.ai/api/v1/audio/speech');
  assert.equal(eleven.headers.Authorization, 'Bearer sk-or-test');
  assert.equal(eleven.body.voice, 'jessica');
  assert.equal(eleven.body.input, '[excited] Готово, убрала ковёр!', 'интонация Eleven v3 — тегом');
  assert.equal(eleven.body.response_format, 'mp3');
  assert.equal(eleven.body.speed, 1.1);
  assert.deepEqual(eleven.body.provider, { options: { elevenlabs: { language_code: 'ru' } } });
  assert.equal(mai.body.model, 'microsoft/mai-voice-2.1-flash');
  assert.equal(mai.body.voice, 'ru-RU-Masha:MAI-Voice-2.1-Flash');
  assert.equal(mai.body.input, 'Готово, убрала ковёр!');

  const again = await tts.speak(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(again.cached, true);
  assert.equal(again.provider, 'openrouter');
  assert.deepEqual(again.audio, MP3(1));
  assert.equal(calls.length, 2, 'из кэша — без сети');
  assert.equal(counted, 1, 'из кэша — без лимита');
  // Одинаковые фразы одновременно — одна озвучка.
  calls.length = 0;
  script = async () => { await new Promise((r) => setTimeout(r, 30)); return audio(MP3(2)); };
  const same = tts.normalize({ text: 'Секунду', voice: 'male' });
  const [x, y] = await Promise.all([tts.speak(same), tts.speak(same)]);
  assert.deepEqual(x.audio, y.audio);
  assert.equal(calls.length, 1);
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

test('все провайдеры упали или нет голоса для языка — ошибка (приложение говорит голосом iPhone)', async () => {
  calls.length = 0;
  script = (call) => (call.url.includes('openrouter.ai') ? jsonError(500, 'down') : jsonError(500, 'down'));
  await assert.rejects(tts.speak(tts.normalize({ text: 'Hola, listo', language: 'es' })), (e) => e.status >= 500);
  assert.ok(calls.every((c) => c.url.includes('openrouter.ai')), 'для испанского у SpeechKit голоса нет — его не зовём');
  assert.equal(calls.length, 2);
  // Пустой звук — тоже сбой.
  script = () => audio(Buffer.alloc(10));
  config.tts.providers = ['openrouter'];
  try { await assert.rejects(tts.speak(tts.normalize({ text: 'Пусто' })), (e) => e.status === 502); } finally { config.tts.providers = ['openrouter', 'yandex']; }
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
