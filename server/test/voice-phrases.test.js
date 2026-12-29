// Маршрут озвучки целиком: что в счёт, а что нет. Частые фразы самого приложения (оно скачивает их заранее) и повтор уже
// озвученного — вне счёта; голос ответа — из запаса этого ответа; остальное — в дневном лимите озвучки. Кредиты и вопросы
// дня голос не тратит никогда, не озвучилось — возвращается всё взятое. Поток и целиком — один звук, голос один у всех сборок.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import { startServer, install, until } from './with-server.js';
import { asPhone } from '../src/voice-ahead.js';

const ME = install(51), BROKE = install(52);
/** Что приложение скачивает при первом открытии помощника: прежние сборки — по предложению, новые — фразами целиком. */
const WARM_UP = [['Секунду…'], ['Так, сейчас посмотрю.'], ['Минутку.'], ['Пожалуйста!', 'good'], ['Если что — я рядом.', 'good'], ['Хорошо.', 'good'],
  ['Я рядом, если понадоблюсь.', 'good'], ['Всегда рада помочь!', 'good'], ['Готово.', 'good'],
  ['Пожалуйста! Если что — я рядом.'], ['Хорошо. Я рядом, если понадоблюсь.'], ['Спасибо! Теперь я понимаю любые просьбы.']];

const ANSWER = { say: 'Стены займут двадцать квадратных метров.', actions: [], remember: [], forget: [], expectReply: false, emotion: 'neutral', addressed: true };

/**
 * Поддельный поставщик: модель `down` не отвечает; каждая фраза — новый звук, кусками; «ОБРЫВ» в тексте — рвётся на середине.
 * Ника отвечает фразой `say`; `hold` — потоком, и дописывает ответ, только когда её фразу уже попросили озвучить.
 */
async function voices(t) {
  const state = { calls: [], down: '', say: ANSWER.say, hold: false };
  const fake = http.createServer(async (req, res) => {
    let raw = ''; for await (const chunk of req) raw += chunk;
    const json = (status, body) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
    if (req.method !== 'POST') return json(200, { data: [] });
    const body = JSON.parse(raw);
    if (!req.url.endsWith('/audio/speech')) {
      const { say, ...rest } = ANSWER, answer = JSON.stringify({ say: state.say, ...rest }), usage = { cost: 0.0004 };
      if (!state.hold) return json(200, { choices: [{ finish_reason: 'stop', message: { content: answer } }], usage });
      const cut = answer.indexOf('"actions"'), calls = state.calls.length;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write(`data: ${JSON.stringify({ choices: [{ delta: { content: answer.slice(0, cut) } }] })}\n\n`);
      state.held = await until(() => state.calls.length > calls);
      return res.end(`data: ${JSON.stringify({ choices: [{ delta: { content: answer.slice(cut) }, finish_reason: 'stop' }], usage })}\n\ndata: [DONE]\n\n`);
    }
    state.calls.push({ model: body.model, text: body.input, speed: body.speed, options: body.provider?.options?.elevenlabs });
    if (state.down && body.model.includes(state.down)) return json(500, { error: { message: 'down' } });
    res.writeHead(200, { 'Content-Type': 'audio/mpeg' });
    const sound = state.calls.length;
    for (let i = 0; i < 4; i += 1) {
      if (i === 2 && body.input.includes('ОБРЫВ')) return res.destroy();
      res.write(Buffer.alloc(300, sound * 10 + i));
      await new Promise((go) => { setTimeout(go, 30); });
    }
    return res.end();
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  state.base = `http://127.0.0.1:${fake.address().port}/or`;
  return state;
}
const account = (extra) => ({ credits: 30, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0, ...extra });
async function start(t, env = {}) {
  const fake = await voices(t);
  const today = new Date().toISOString().slice(0, 10);
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: fake.base, TTS_PROVIDERS: 'openrouter', LIMIT_TTS: '20',
      OPENROUTER_TTS_MODELS: 'elevenlabs/eleven-v3-conversational,microsoft/mai-voice-2.1-flash', ...env },
    files: { 'billing.json': { accounts: { [ME]: account({ code: 'SP-51' }), [BROKE]: account({ code: 'SP-52', freeDay: today, freeUsed: { helper: 20 } }) }, refs: {}, welcome: {} },
      'model-prices.json': { prices: { 'anthropic/claude-haiku-5.5': { prompt: 1e-7, completion: 5e-7, request: 0 } } } },
  });
  const say = async (id, text, extra = {}) => server.api(id, 'POST', '/v1/ai/tts', { text, voice: 'female', speed: 1, language: 'ru', lock: true, ...extra });
  /** Кредиты, вопросы дня и сколько новых фраз без вопроса осталось на сегодня. */
  const state = async (id) => {
    const { body } = await server.api(id, 'GET', '/v1/billing/me');
    const caps = await server.api(id, 'GET', '/v1/ai/capabilities');
    return { credits: body.credits, free: body.freeUsed.helper || 0, left: caps.body.remaining.tts };
  };
  const label = async (voice = 'female') => (await server.api(ME, 'GET', '/v1/ai/capabilities')).body.voice[voice];
  const ask = (id, key) => server.api(id, 'POST', '/v1/ai/assistant', { text: 'сколько плитки', history: [], memory: [], tools: [], screen: { id: 'home', title: 'Дом' }, language: 'ru', requestKey: key });
  return { server, fake, say, state, ask, label };
}
const forget = (server) => fs.rmSync(`${server.dir}/tts-cache`, { recursive: true, force: true });

test('частые фразы приложения — вне счёта: ни вопросов дня, ни кредитов, ни дневного лимита озвучки', async (t) => {
  const { fake, say, state } = await start(t);
  for (const [id, voice] of [[ME, 'female'], [BROKE, 'male']]) {
    const before = await state(id);
    for (const [text, emotion] of WARM_UP) assert.equal((await say(id, text, { voice, ...(emotion ? { emotion } : {}) })).status, 200, text);
    assert.deepEqual(await state(id), before);
  }
  assert.equal(fake.calls.length, 2 * WARM_UP.length, 'каждая озвучена по разу');
  // Новая фраза без вопроса — в дневном лимите озвучки; кредиты и вопросы дня голос не тратит.
  const before = await state(BROKE);
  await say(BROKE, 'Стены займут двадцать квадратных метров.');
  assert.deepEqual(await state(BROKE), { ...before, left: before.left - 1 });
});

test('дневной лимит кончился: новой фразе без вопроса — отказ, частые и повтор звучат дальше; кредиты и вопросы дня целы', async (t) => {
  const { server, fake, say, state } = await start(t, { LIMIT_TTS: '1' });
  const before = await state(BROKE);
  const text = 'Плитки понадобится сорок две штуки.';
  assert.equal((await say(BROKE, text)).status, 200);
  assert.deepEqual(await state(BROKE), { ...before, left: 0 }, 'вопросы дня кончились — кредит за голос всё равно не берём');
  assert.equal((await say(BROKE, 'Другая фраза.')).status, 429, 'лимит — на новые');
  // Готовая пропала (уборка), телефон до неё не дождался: та же фраза ещё раз — без второго счёта.
  forget(server);
  assert.equal((await say(BROKE, text)).status, 200);
  assert.equal((await say(BROKE, 'Секунду…')).status, 200);
  assert.equal(fake.calls.length, 3);
  assert.deepEqual(await state(BROKE), { ...before, left: 0 });
});

test('голос ответа — из запаса этого ответа; повтор уже озвученной ничего не берёт', async (t) => {
  // Запас — ровно на один такой ответ с хвостиком: вторая новая фраза в него уже не помещается.
  const { server, fake, say, state, ask } = await start(t, { ANSWER_VOICE_CHARS: '700' });
  const long = 'Плитка на пол и на стены в ванную. '.repeat(15).trim();
  for (const [id, key] of [[ME, 'k1'], [BROKE, 'k2']]) {
    assert.equal((await ask(id, key)).status, 200);
    const before = await state(id);
    const text = `${long} ${key}`;
    const r = await say(id, text, { stream: true });
    assert.deepEqual([r.status, r.headers.get('x-tts-cache')], [200, 'live']);
    assert.deepEqual(await state(id), before, 'голос ответа входит в вопрос');
    // Готовая пропала (уборка), телефон переспросил: озвучена заново, но вне счёта — запаса на неё уже нет, лимит цел.
    forget(server);
    const calls = fake.calls.length;
    assert.equal((await say(id, text, { stream: true })).status, 200);
    assert.equal(fake.calls.length, calls + 1);
    assert.deepEqual(await state(id), before);
    // Запас кончился — следующая новая фраза в дневном лимите.
    await say(id, `${long} и ещё ${key}`);
    assert.deepEqual(await state(id), { ...before, left: before.left - 1 });
  }
});

test('не озвучилось или оборвалось на полуслове — возвращается всё взятое: запас ответа, дневной лимит, счёт на всех', async (t) => {
  const { fake, say, state, ask } = await start(t, { ANSWER_VOICE_CHARS: '700', LIMIT_TTS_GLOBAL: '3' });
  assert.equal((await ask(ME, 'k1')).status, 200);
  const text = 'ОБРЫВ. ' + 'Плитка на пол и на стены в ванную. '.repeat(18).trim();
  const before = { me: await state(ME), broke: await state(BROKE) };
  // Голос ответа (весь запас), фраза без вопроса, частая фраза: по пять неудач — в счёте на всех не осталось ни одной.
  fake.down = 'elevenlabs';
  assert.equal((await say(ME, 'Готово.')).status, 502);
  assert.equal((await say(BROKE, 'Обычная новая фраза.')).status, 502);
  fake.down = '';
  for (let i = 0; i < 3; i += 1) {
    await assert.rejects(say(ME, text, { stream: true }), 'обрывок не выглядит целой фразой');
    assert.equal((await say(BROKE, 'ОБРЫВ и старая сборка.')).status, 502, 'целиком — понятная ошибка');
  }
  assert.deepEqual({ me: await state(ME), broke: await state(BROKE) }, before);
  // Запас ответа на месте: такая же длинная фраза звучит из него. И на всех сегодня ещё три новые фразы.
  assert.equal((await say(ME, text.replace('ОБРЫВ', 'Итак'))).status, 200);
  assert.deepEqual(await state(ME), before.me);
  assert.equal((await say(BROKE, 'Секунду…')).status, 200);
  assert.equal((await say(BROKE, 'Ещё одна новая фраза.')).status, 200);
  assert.equal((await say(BROKE, 'Четвёртая новая фраза.')).status, 429);
});

test('поток и целиком — один звук; сборки 283–284 получают прежний формат и один голос', async (t) => {
  const { fake, say, state, label } = await start(t);
  const text = 'Стены займут двадцать квадратных метров.';
  const live = await say(ME, text, { stream: true });
  assert.deepEqual([live.headers.get('x-tts-cache'), live.headers.get('content-length')], ['live', null]);
  assert.equal(live.body.length, 1200 + 128);
  assert.deepEqual([live.headers.get('x-tts-end'), live.body.subarray(-128, -125).toString()], ['TAG', 'TAG'], 'целая фраза кончается меткой');
  const once = [await state(ME), await state(BROKE)];
  // Сборка 283 (без lock, с настроением и прежним голосом разговора), сборка 284 (lock) и новая: те же байты, та же метка.
  for (const [id, extra] of [[ME, { stream: true }], [ME, { emotion: 'sorry' }], [BROKE, { lock: false, emotion: 'good', prefer: '0123456789ab' }]]) {
    const r = await say(id, text, extra);
    assert.deepEqual([r.status, r.headers.get('content-type'), r.headers.get('content-length')], [200, 'audio/mpeg', '1328']);
    assert.deepEqual([r.headers.get('x-tts-cache'), r.headers.get('x-tts-fallback'), r.headers.get('x-tts-voice')], ['hit', '0', await label()]);
    assert.deepEqual(r.body, live.body);
  }
  assert.equal(fake.calls.length, 1, 'озвучена один раз');
  assert.deepEqual([await state(ME), await state(BROKE)], once);
  // Новая фраза старой сборке — целиком, без пометок настроения в тексте.
  const old = await say(BROKE, 'Готово, трата записана.', { lock: false, emotion: 'good' });
  assert.deepEqual([old.headers.get('x-tts-cache'), old.headers.get('content-length')], ['miss', '1328']);
  assert.deepEqual([fake.calls.at(-1).text, fake.calls.at(-1).options.voice_settings], ['Готово, трата записана.', { stability: 1 }]);
  // Голос помощника замолчал: другая модель не говорит ни новой, ни старой сборке.
  fake.down = 'elevenlabs';
  for (const extra of [{ stream: true }, {}, { lock: false }]) assert.equal((await say(ME, 'Новая фраза ответа.', extra)).status, 502);
  assert.ok(fake.calls.every((c) => c.model.startsWith('elevenlabs')), 'чужих голосов нет');
});

test('откат без выпуска: TTS_STREAM=0 — всем целиком; TTS_STABILITY — другая метка, прежний звук не звучит', async (t) => {
  const { server, fake, say, label } = await start(t);
  const text = 'Плитки понадобится сорок две штуки.';
  const [female, male] = [await label(), await label('male')];
  assert.notEqual(female, male);
  const first = await say(ME, text, { stream: true });
  await server.restart({ TTS_STREAM: '0' });
  assert.equal(await label(), female, 'поток на голос не влияет');
  const whole = await say(ME, 'Новая фраза без потока.', { stream: true });
  assert.deepEqual([whole.headers.get('x-tts-cache'), whole.headers.get('content-length')], ['miss', '1328']);
  await server.restart({ TTS_STABILITY: '0.5' });
  const [calmer, other] = [await label(), await label('male')];
  assert.equal(new Set([female, male, calmer, other]).size, 4, 'метка зависит от настроек голоса');
  const again = await say(ME, text, { stream: true });
  assert.deepEqual([again.headers.get('x-tts-cache'), again.headers.get('x-tts-voice')], ['live', calmer]);
  assert.notDeepEqual(again.body, first.body);
  assert.deepEqual(fake.calls.at(-1).options.voice_settings, { stability: 0.5 });
});

test('голос ответа готовится, пока модель дописывает ответ: одна озвучка, один счёт; не говорит вслух — заранее не готовим', async (t) => {
  const { server, fake, say, state, ask } = await start(t, { ANSWER_VOICE_CHARS: '700' });
  // Говорит ли телефон вслух, ещё неизвестно; попросил озвучить ответ слово в слово — говорит.
  fake.say = 'Первая фраза.';
  await ask(BROKE, 'a1');
  assert.equal(fake.calls.length, 0);
  await say(BROKE, fake.say, { speed: 1.1, stream: true });
  fake.hold = true;
  fake.say = `${'Плитка на пол и на стены в ванную. '.repeat(17)}Вот так...`;
  await ask(BROKE, 'a2');
  assert.ok(fake.held, 'озвучка началась раньше, чем ответ дописан');
  const phrase = fake.say.replace('...', '…');
  assert.deepEqual([fake.calls.length, fake.calls[1].text, fake.calls[1].speed], [2, phrase, 1.1], 'как попросит телефон');
  assert.equal((await say(BROKE, phrase, { speed: 1.1, stream: true })).status, 200);
  assert.equal(fake.calls.length, 2, 'телефон слышит уже готовящуюся');
  // Из запаса двух ответов (по 700 знаков) она взята: длинных фраз туда поместится ещё одна, следующая — в дневном лимите.
  const before = await state(BROKE), long = 'Обои на стены и плинтус по всему полу. '.repeat(17).trim();
  await say(BROKE, `${long} раз`);
  assert.deepEqual(await state(BROKE), before);
  await say(BROKE, `${long} два`);
  assert.deepEqual(await state(BROKE), { ...before, left: before.left - 1 });
  // За вопрос платили — и расход на его голос записан к нему.
  const paid = () => fs.readFileSync(`${server.dir}/costs.log`, 'utf8').trim().split('\n').map((line) => JSON.parse(line)).filter((r) => r.kind === 'tts' && r.usd > 0 && r.paidBy === 'credits').length;
  assert.ok(await until(() => paid() === 3));

  // Приготовленную не попросили (Нику выключили) — следующую заранее не готовим; снова заговорила — готовим.
  fake.say = 'Вторая фраза.';
  await ask(BROKE, 'a3');
  fake.hold = false;
  const calls = fake.calls.length;
  for (const [key, text] of [['a4', 'Третья фраза.'], ['a5', 'Четвёртая фраза.']]) { fake.say = text; await ask(BROKE, key); }
  assert.equal(fake.calls.length, calls);
  await say(BROKE, fake.say, { stream: true });
  fake.say = 'Пятая фраза.';
  await ask(BROKE, 'a6');
  assert.ok(await until(() => fake.calls.at(-1).text === 'Пятая фраза.'));
});

test('фраза для телефона: точки и многоточия — как в приложении; что он переписывает словами, заранее не готовим', () => {
  assert.equal(asPhone('Так... Готово!. Дальше?', 'ru'), 'Так… Готово! Дальше?');
  assert.equal(asPhone('Записала: двенадцать тысяч, «плитка» — 40 %.', 'ru'), 'Записала: двенадцать тысяч, «плитка» — 40 %.');
  assert.equal(asPhone('¿Abro el presupuesto? «Cocina», 2,5 metros.', 'es'), '¿Abro el presupuesto? «Cocina», 2,5 metros.');
  for (const say of ['Площадь 20 м².', 'Это 4 500 ₽.', 'Плитка 60 x 60.', 'Плитка 60х60.', '— Готово.', '1. Обои', 'Смотрите www.site.ru', '…', '', 'я'.repeat(700)]) assert.equal(asPhone(say, 'ru'), null, say);
  for (const say of ['The room is 2,5 m wide.', 'I opened «Budget».']) assert.equal(asPhone(say, 'en'), null, say);
});
