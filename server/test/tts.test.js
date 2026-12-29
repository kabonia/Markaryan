// Озвучка помощника: проверка запроса, один голос на всех (ни запасной модели, ни другого провайдера — в том числе старым
// сборкам), ровный голос (устойчивость, без пометок настроения), новая метка голоса при смене настроек, звук по мере
// готовности, повтор и близнец тем же голосом, общий звук у одинаковых фраз, кэш на диске. Сеть подменена.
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
config.tts.twinMs = 0;
const tts = await import('../src/tts.js');
const { parseSpeechChunks } = await import('../src/providers/yandex.js');
const { speechVoice } = await import('../src/providers/openrouter.js');

const FEMALE = 'openrouter:elevenlabs/eleven-v3-conversational:QtY3JBOUKEB5xzrRfOKc:s1';
const MALE = 'openrouter:elevenlabs/eleven-v3-conversational:l7kNoIfnJKPg7779LI2t:s1';
const MP3 = (tag, size = 600) => Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0x64]), Buffer.alloc(size, tag)]);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const calls = [];
let script = () => { throw new Error('нет ответа'); };
globalThis.fetch = async (url, options = {}) => {
  const call = { url: String(url), headers: options.headers || {}, body: options.body ? JSON.parse(options.body) : null, signal: options.signal };
  calls.push(call);
  // Как настоящий fetch: отмена до ответа — исключение.
  return Promise.race([Promise.resolve().then(() => script(call)), new Promise((_, no) => options.signal?.addEventListener('abort', () => no(options.signal.reason ?? new Error('aborted'))))]);
};
/** Целая фраза: звук и метка конца. */
const whole = (bytes) => Buffer.concat([bytes, tts.END]);
const audio = (bytes, type = 'audio/mpeg') => new Response(bytes, { status: 200, headers: { 'content-type': type } });
/** Звук кусками: [мс паузы, байты], …; `Error` — обрыв; отмена запроса обрывает и звук. */
const flow = (call, ...parts) => new Response(new ReadableStream({
  async start(out) {
    call.signal?.addEventListener('abort', () => { try { out.error(new Error('aborted')); } catch { /* уже кончился */ } });
    try {
      for (const [ms, part] of parts) { await wait(ms); if (part instanceof Error) { out.error(part); return; } out.enqueue(part); }
      out.close();
    } catch { /* отменили */ }
  },
}), { status: 200, headers: { 'content-type': 'audio/mpeg' } });
const jsonError = (status, message) => new Response(JSON.stringify({ error: { code: status, message } }), { status, headers: { 'content-type': 'application/json' } });
const ask = (text, more = {}) => tts.normalize({ text, ...more });

test('запрос: текст, голос, скорость, язык; настроение и прежние поля голоса ничего не меняют', () => {
  assert.throws(() => tts.normalize({}), (e) => e.status === 400);
  assert.throws(() => tts.normalize({ text: '😊 **' }), (e) => e.status === 400);
  assert.deepEqual(tts.normalize({ text: '  **Готово!** Убрала ковёр 😊  ', voice: 'robot', emotion: 'excited', speed: 3, language: 'ru-RU', lock: true, prefer: '0123456789ab' }),
    { text: 'Готово! Убрала ковёр', voice: 'female', speed: 1.3, language: 'ru' });
  assert.equal(ask('ok', { speed: 0.2, language: 'de' }).speed, 0.8);
  assert.equal(ask('ok', { language: 'de' }).language, 'ru');
  const long = ask('Это фраза про ремонт. '.repeat(60));
  assert.ok(long.text.length <= 700);
  assert.match(long.text, /\.$/);
  // «Готово» с радостью, с извинением и просто — один и тот же звук.
  const key = tts.cacheKey(ask('Готово.'));
  for (const emotion of ['neutral', 'good', 'sorry', 'excited']) assert.equal(tts.cacheKey(ask('Готово.', { emotion })), key);
  assert.notEqual(tts.cacheKey(ask('Готово.', { voice: 'male' })), key);
  assert.notEqual(tts.cacheKey(ask('Готово.', { speed: 1.1 })), key);
});

test('голос один: первый в настройке, для любой сборки', () => {
  assert.equal(tts.speaker({ voice: 'female', language: 'ru' }).id, FEMALE);
  assert.equal(tts.speaker({ voice: 'male', language: 'ru' }).id, MALE);
  assert.equal(tts.speaker(ask('Привет', { prefer: tts.voiceTag('yandex:alena:good') })).id, FEMALE, 'метка другого голоса не в счёт');
  const models = config.openrouter.ttsModels;
  config.openrouter.ttsModels = ['microsoft/mai-voice-2.1-flash'];
  assert.equal(tts.speaker({ voice: 'female', language: 'ru' }).id, 'openrouter:microsoft/mai-voice-2.1-flash:ru-RU-Masha:MAI-Voice-2.1-Flash');
  config.openrouter.ttsModels = [];
  assert.equal(tts.speaker({ voice: 'female', language: 'ru' }).id, 'yandex:alena:good');
  assert.equal(tts.speaker({ voice: 'female', language: 'en' }), null, 'женский английский — не мужским john');
  config.openrouter.ttsModels = models;
});

test('метка голоса меняется вместе с голосом, моделью и устойчивостью — прежние фразы не звучат', async () => {
  const input = ask('Проверка метки.');
  script = () => audio(MP3(1));
  await tts.speak(input);
  assert.ok(tts.cachedVoice(input));
  const before = tts.labels('ru');
  assert.match(before.female, /^[0-9a-f]{12}$/);
  assert.notEqual(before.female, before.male);
  assert.deepEqual(tts.labels('en'), before, 'голос ElevenLabs один на все языки');
  assert.deepEqual(tts.labels(null), before);
  for (const [name, value] of [['TTS_STABILITY', '0.5'], ['OPENROUTER_TTS_VOICE_FEMALE', 'elevenlabs=another']]) {
    process.env[name] = value;
    try {
      assert.notEqual(tts.labels('ru').female, before.female, name);
      assert.equal(tts.cachedVoice(input), null, `${name}: прежний звук не берём`);
    } finally { delete process.env[name]; }
  }
  assert.deepEqual(tts.labels('ru'), before);
  assert.ok(tts.cachedVoice(input));
});

test('голоса моделей: по умолчанию, по языку и из .env', () => {
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'female'), 'QtY3JBOUKEB5xzrRfOKc');
  assert.equal(speechVoice('elevenlabs/eleven-v3-conversational', 'male'), 'l7kNoIfnJKPg7779LI2t');
  assert.equal(speechVoice('microsoft/mai-voice-2.1', 'male', 'es'), 'es-MX-Alejo:MAI-Voice-2.1');
  assert.equal(speechVoice('unknown/voice-model', 'female'), null);
  process.env.OPENROUTER_TTS_VOICE_FEMALE = 'elevenlabs=matilda, microsoft/mai-voice-2.1-flash=ru-RU-Harper:MAI-Voice-2.1-Flash';
  try {
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'female'), 'matilda');
    assert.equal(speechVoice('elevenlabs/eleven-flash-v2.5', 'male'), 'l7kNoIfnJKPg7779LI2t');
  } finally { delete process.env.OPENROUTER_TTS_VOICE_FEMALE; }
});

test('запрос к модели: устойчивость 1, язык, ни пометок настроения, ни лишних настроек', async () => {
  calls.length = 0;
  script = () => audio(MP3(2));
  const said = await tts.speak(ask('Готово, убрала ковёр!', { emotion: 'excited', speed: 1.1 }));
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://openrouter.ai/api/v1/audio/speech');
  assert.deepEqual(calls[0].body, { model: 'elevenlabs/eleven-v3-conversational', input: 'Готово, убрала ковёр!', voice: 'QtY3JBOUKEB5xzrRfOKc', response_format: 'mp3', speed: 1.1,
    provider: { options: { elevenlabs: { language_code: 'ru', voice_settings: { stability: 1 } } } } });
  assert.equal(said.voice, FEMALE);
  assert.equal(said.cached, false);
  // Повтор — из кэша: без сети и без лимита.
  let counted = 0;
  const again = await tts.speak(ask('Готово, убрала ковёр!', { speed: 1.1 }), { beforeSynthesis: () => { counted += 1; } });
  assert.deepEqual(again.audio, whole(MP3(2)));
  assert.equal(again.cached, true);
  assert.equal(counted, 0);
  assert.equal(calls.length, 1);
});

test('запасного голоса нет: осечка — ещё раз тем же голосом, не вышло — ошибка (и новой, и старой сборке)', async () => {
  calls.length = 0;
  let failed = 0;
  script = () => (failed++ === 0 ? jsonError(503, 'blip') : audio(MP3(3)));
  assert.deepEqual((await tts.speak(ask('Минутку, считаю.'))).audio, whole(MP3(3)));
  assert.equal(calls.length, 2);
  for (const [status, times] of [[503, 3], [403, 1], [404, 1]]) {
    calls.length = 0;
    script = () => jsonError(status, 'voice is no longer available');
    await assert.rejects(tts.speak(ask(`Новая фраза ${status}.`)), (e) => e.status >= 500);
    assert.equal(calls.length, times, `${status}: ${times} запрос(а)`);
    assert.ok(calls.every((c) => c.body.voice === 'QtY3JBOUKEB5xzrRfOKc'), 'других голосов не зовём');
  }
});

test('настройки голоса отвергнуты: тем же голосом без них, в кэш — нет; через 10 минут — снова с ними', async () => {
  calls.length = 0;
  script = (call) => (call.body.provider.options.elevenlabs.voice_settings ? jsonError(400, 'invalid stability') : audio(MP3(4)));
  const first = await tts.open(ask('Фраза без настроек.'));
  assert.equal(first.exact, false);
  assert.deepEqual(await first.whole, whole(MP3(4)));
  assert.equal(calls.length, 2);
  assert.equal(tts.cachedVoice(ask('Фраза без настроек.')), null);
  await tts.speak(ask('Следующая фраза.'));
  assert.equal(calls.length, 3, 'пока отвергает — сразу без настроек');
  const now = Date.now;
  Date.now = () => now() + 11 * 60_000;
  try {
    script = () => audio(MP3(5));
    await tts.speak(ask('Фраза через десять минут.'));
    assert.deepEqual(calls.at(-1).body.provider.options.elevenlabs.voice_settings, { stability: 1 });
  } finally { Date.now = now; }
  // TTS_STABILITY=off — настройку не шлём: другая метка, фраза обычная, в кэш идёт.
  const steady = tts.labels('ru').female;
  process.env.TTS_STABILITY = 'off';
  try {
    const plain = await tts.open(ask('Фраза без ровной манеры.'));
    assert.deepEqual([plain.exact, calls.at(-1).body.provider.options.elevenlabs], [true, { language_code: 'ru' }]);
    await plain.whole;
    assert.ok(tts.cachedVoice(ask('Фраза без ровной манеры.')));
    assert.notEqual(tts.labels('ru').female, steady);
  } finally { delete process.env.TTS_STABILITY; }
  // Плохой запрос сам по себе (без настроек — то же самое): ошибка, настройки остаются.
  script = () => jsonError(400, 'bad input');
  await assert.rejects(tts.speak(ask('Совсем плохая фраза.')));
  script = () => audio(MP3(5));
  await tts.speak(ask('А эта хорошая.'));
  assert.ok(calls.at(-1).body.provider.options.elevenlabs.voice_settings);
});

test('звук по мере готовности: первый кусок — сразу, все слышат с начала, лимит — один раз', async () => {
  calls.length = 0;
  const parts = [MP3(6, 300), MP3(7, 300), MP3(8, 300)];
  script = (call) => flow(call, [20, parts[0]], [1_000, parts[1]], [1_000, parts[2]]);
  const input = ask('Ответ по кускам, чтобы послушать.');
  let counted = 0;
  const at = Date.now();
  const speech = await tts.open(input, { beforeSynthesis: () => { counted += 1; } });
  assert.ok(Date.now() - at < 950, `первый звук через ${Date.now() - at} мс`);
  assert.equal(speech.cached, false);
  // Тот же текст, пока готовится (связь оборвалась, повтор): тот же звук с начала, второй раз не платим.
  await wait(400);
  const again = await tts.open(input, { beforeSynthesis: () => { counted += 1; } });
  assert.equal(again.cached, true);
  const collect = async (live) => { const all = []; for await (const chunk of live) all.push(chunk); return Buffer.concat(all); };
  const [a, b] = await Promise.all([collect(speech.live), collect(again.live)]);
  assert.deepEqual(a, whole(Buffer.concat(parts)));
  assert.deepEqual(b, a);
  assert.deepEqual(await speech.whole, a);
  assert.equal(calls.length, 1);
  assert.equal(counted, 1);
  // Готовая — целиком из кэша.
  const ready = await tts.open(input);
  assert.equal(ready.live, null);
  assert.deepEqual(await ready.whole, a);
});

test('обрыв посреди фразы: ошибка у всех, не в кэш, другим дублем не продолжаем', async () => {
  calls.length = 0;
  script = (call) => flow(call, [5, MP3(9, 300)], [20, new Error('reset')]);
  const input = ask('Фраза, которая оборвётся на полуслове.');
  const speech = await tts.open(input);
  const heard = [];
  await assert.rejects((async () => { for await (const chunk of speech.live) heard.push(chunk); })());
  assert.equal(heard.length, 1);
  await assert.rejects(speech.whole, (e) => e.status === 502);
  assert.equal(calls.length, 1);
  assert.equal(tts.cachedVoice(input), null);
  // Обрубок (модель «договорила» втрое быстрее человека) отдаём, но не храним.
  script = () => audio(MP3(9, 3_000));
  const cut = ask('Очень длинная фраза, на которую нужно не меньше десяти секунд обычной спокойной речи, а пришла пятая часть секунды звука.');
  const stub = await tts.speak(cut);
  assert.ok(stub.audio.length > 3_000);
  assert.equal(tts.complete(stub), false, 'метки конца у обрубка нет');
  assert.equal(tts.cachedVoice(cut), null);
});

test('близнец: первого звука долго нет — тот же запрос тем же голосом рядом, второй прерывается', async () => {
  // Сроки — с запасом: на занятой машине таймеры опаздывают, а третьего запроса здесь быть не должно.
  config.tts.twinMs = 300;
  try {
    calls.length = 0;
    let n = 0;
    script = (call) => (n++ === 0 ? flow(call, [2_000, MP3(1)]) : flow(call, [10, MP3(2)], [30, MP3(3)]));
    const at = Date.now();
    const speech = await tts.open(ask('Сейчас посчитаю смету.'));
    assert.ok(Date.now() - at < 1_800, `ждали ${Date.now() - at} мс`);
    assert.deepEqual(await speech.whole, whole(Buffer.concat([MP3(2), MP3(3)])), 'звук только одного из близнецов');
    assert.equal(calls.length, 2);
    assert.deepEqual(calls[0].body, calls[1].body, 'тот же голос, тот же текст');
    assert.ok(calls[0].signal.aborted, 'опоздавший прерван');
    // Быстрый ответ — без близнеца.
    calls.length = 0;
    script = (call) => flow(call, [5, MP3(4)], [80, MP3(5)]);
    await tts.speak(ask('Сохранила замеры.'));
    assert.equal(calls.length, 1);
    // Все молчат — не больше трёх запросов, потом ошибка.
    config.tts.twinMs = 40;
    calls.length = 0;
    const first = config.tts.firstMs;
    config.tts.firstMs = 150;
    script = () => new Promise(() => {});
    await assert.rejects(tts.speak(ask('Тишина в ответ.')), (e) => e.status === 502);
    assert.equal(calls.length, 3);
    config.tts.firstMs = first;
  } finally { config.tts.twinMs = 0; }
});

test('пришёл один заголовок mp3 — это ещё не звук: близнец не прерывается, пустышка — осечка, а не обрыв', async () => {
  const header = Buffer.concat([Buffer.from('ID3'), Buffer.alloc(42)]);
  config.tts.twinMs = 300;
  try {
    // Первый прислал заголовок и замолчал — говорит близнец, и сразу со звуком.
    calls.length = 0;
    let n = 0;
    script = (call) => (n++ === 0 ? flow(call, [5, header], [2_000, MP3(1)]) : flow(call, [10, header], [10, MP3(2)]));
    const at = Date.now();
    const speech = await tts.open(ask('Заголовок ещё не звук.'));
    assert.ok(Date.now() - at < 1_800, `ждали ${Date.now() - at} мс`);
    assert.deepEqual(await speech.whole, whole(Buffer.concat([header, MP3(2)])), 'звук целиком и только одного');
    assert.equal(calls.length, 2);
  } finally { config.tts.twinMs = 0; }
  // Заголовок и сразу конец — осечка до первого звука: ещё раз тем же голосом, человек её не слышит.
  calls.length = 0;
  let n = 0;
  script = () => (n++ === 0 ? audio(header) : audio(MP3(3)));
  assert.deepEqual((await tts.speak(ask('Пустышка, потом звук.'))).audio, whole(MP3(3)));
  assert.equal(calls.length, 2);
});

test('SpeechKit отдаёт только целиком: длинная фраза — один запрос, без близнеца', async () => {
  config.tts.providers = ['yandex'];
  config.tts.twinMs = 30;
  try {
    calls.length = 0;
    script = async () => { await wait(200); return new Response(`${JSON.stringify({ result: { audioChunk: { data: MP3(4).toString('base64') } } })}\n`, { status: 200 }); };
    await tts.speak(ask('Долгая фраза другим поставщиком.'));
    assert.equal(calls.length, 1);
  } finally { config.tts.providers = ['openrouter', 'yandex']; config.tts.twinMs = 0; }
});

test('SpeechKit первым в настройке — он и есть голос помощника', async () => {
  config.tts.providers = ['yandex'];
  try {
    calls.length = 0;
    script = () => new Response(`${JSON.stringify({ result: { audioChunk: { data: MP3(3).toString('base64') } } })}\n`, { status: 200, headers: { 'content-type': 'application/json' } });
    const result = await tts.speak(ask('Сделала, смотрите.', { emotion: 'sorry', speed: 1.2 }));
    assert.equal(result.provider, 'yandex');
    assert.equal(result.voice, 'yandex:alena:good');
    assert.deepEqual(calls[0].body.hints, [{ voice: 'alena' }, { role: 'good' }, { speed: 1.2 }], 'извинение — той же манерой');
    await assert.rejects(tts.speak(ask('Hola, listo', { language: 'es' })), (e) => e.status === 503);
  } finally { config.tts.providers = ['openrouter', 'yandex']; }
});

test('поток SpeechKit: строки, склеенные объекты, переносы внутри, ошибка посреди потока', () => {
  const a = Buffer.from('первый кусок'), b = Buffer.from(' и второй');
  const chunk = (buf) => ({ result: { audioChunk: { data: buf.toString('base64') }, textChunk: { text: 'ok } {' } } });
  assert.deepEqual(parseSpeechChunks(`${JSON.stringify(chunk(a))}\n${JSON.stringify(chunk(b))}\n`), Buffer.concat([a, b]));
  assert.deepEqual(parseSpeechChunks(`${JSON.stringify(chunk(a))}${JSON.stringify(chunk(b))}`), Buffer.concat([a, b]));
  assert.deepEqual(parseSpeechChunks(`[${JSON.stringify(chunk(a), null, 2)},\r\n${JSON.stringify(chunk(b), null, 2)}]`), Buffer.concat([a, b]));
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
  assert.deepEqual(fs.readdirSync(dir).sort(), ['c.tts', 'd.tts']);
  assert.equal(result.files, 2);
  assert.equal(result.removed, 4);
  fs.writeFileSync(path.join(dir, `${'0'.repeat(64)}.tts`), 'мусор без заголовка');
  assert.equal(tts.cached('0'.repeat(64)), null);
});

test('голос по умолчанию — ElevenLabs v3 Conversational', async () => {
  const saved = process.env.OPENROUTER_TTS_MODELS;
  delete process.env.OPENROUTER_TTS_MODELS;
  try {
    const { config: fresh } = await import('../src/config.js?tts-default');
    assert.equal(fresh.openrouter.ttsModels[0], 'elevenlabs/eleven-v3-conversational');
  } finally {
    if (saved !== undefined) process.env.OPENROUTER_TTS_MODELS = saved;
  }
});
