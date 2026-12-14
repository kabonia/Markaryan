// Голосовой помощник, озвучка и детали скана через сервер — против поддельных OpenRouter и Yandex SpeechKit.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';

const FAKE = 18_961, PORT = 18_962;
const headers = { 'X-Install-ID': 'a1b2c3d4e5f60718293a', 'Content-Type': 'application/json' };
const seen = [];
const MP3 = Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0x64]), Buffer.alloc(900, 5)]);
const jpeg = () => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(4_000, 9)]).toString('base64');

function fake() {
  return http.createServer(async (req, res) => {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    const body = raw ? JSON.parse(raw) : {};
    seen.push({ url: req.url, headers: req.headers, body });
    if (req.url === '/or/chat/completions') {
      const name = body.response_format?.json_schema?.name;
      const content = name === 'assistant_reply'
        ? { say: 'Ага, секунду… Открыла студию и убрала ковёр из гостиной.', actions: [
          { name: 'global.openStudio', args: [{ name: 'room', value: 'гостиная' }] },
          { name: 'studio.removeItem', args: [{ name: 'name', value: 'ковёр' }, { name: 'hack', value: 'x' }] },
          { name: 'system.format', args: [] },
        ], remember: ['Зовут Сергей'], forget: [], expectReply: false, emotion: 'good' }
        : { items: [
          { frame: 'k1', kind: 'beam', title: 'Балка поперёк потолка', note: '', count: 1, lengthM: 3.2, widthM: 0.3, heightM: 0.25, depthM: 0, box: [0.05, 0.02, 0.95, 0.12], confidence: 0.9 },
          { frame: 'k2', kind: 'socket', title: 'Двойная розетка у пола', note: '', count: 2, lengthM: 0, widthM: 0, heightM: 0, depthM: 0, box: [], confidence: 0.8 },
        ] };
      res.end(JSON.stringify({ model: body.model, choices: [{ finish_reason: 'stop', message: { content: JSON.stringify(content) } }] }));
      return;
    }
    if (req.url === '/or/audio/speech') {
      if (body.input.includes('СБОЙ')) { res.writeHead(500, { 'Content-Type': 'application/json' }); res.end('{"error":{"message":"down"}}'); return; }
      res.writeHead(200, { 'Content-Type': 'audio/mpeg' });
      res.end(MP3);
      return;
    }
    if (req.url === '/ya/tts/v3/utteranceSynthesis') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(`${JSON.stringify({ result: { audioChunk: { data: MP3.subarray(0, 400).toString('base64') } } })}\n${JSON.stringify({ result: { audioChunk: { data: MP3.subarray(400).toString('base64') } } })}\n`);
      return;
    }
    res.writeHead(404); res.end('{}');
  }).listen(FAKE);
}

test('голосовой помощник, озвучка и детали скана через сервер', async (t) => {
  const server = fake();
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'voice-'));
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dataDir, AI_PROVIDERS: 'openrouter', GIGACHAT_AUTH_KEY: '', HERMES_API_KEY: '',
      OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, OPENROUTER_ASSISTANT_MODELS: 'anthropic/claude-haiku-5.5',
      YANDEX_API_KEY: 'ya', YANDEX_FOLDER_ID: 'b1folder', YANDEX_TTS_BASE: `http://127.0.0.1:${FAKE}/ya`, LIMIT_TTS: '2', BILLING_ENABLED: '' },
    stdio: 'pipe',
  });
  t.after(() => { child.kill(); server.close(); fs.rmSync(dataDir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;
  const post = (p, body, extra = {}) => fetch(`${base}${p}`, { method: 'POST', headers: { ...headers, ...extra }, body: JSON.stringify(body) });

  const caps = await (await fetch(`${base}/v1/ai/capabilities`, { headers })).json();
  assert.equal(caps.assistant, true);
  assert.equal(caps.tts, true);
  assert.equal(caps.scanDetails, true);
  assert.ok('assistant' in caps.remaining && 'tts' in caps.remaining && 'scanDetails' in caps.remaining);

  // Помощник: несуществующий инструмент и лишний аргумент отброшены, факт о человеке — в remember.
  let r = await post('/v1/ai/assistant', {
    text: 'открой гостиную и убери ковёр', history: [], memory: [], screen: { id: 'home', title: 'Главная', details: '' },
    tools: [{ name: 'global.openStudio', description: 'Открыть студию', args: { room: 'string — комната' } },
      { name: 'studio.removeItem', description: 'Убрать предмет', args: { name: 'string — предмет', room: 'string — комната' } }],
    persona: { voice: 'female', name: 'Аня', address: null }, language: 'ru',
  });
  assert.equal(r.status, 200);
  const reply = await r.json();
  assert.deepEqual(reply.actions, [{ name: 'global.openStudio', args: { room: 'гостиная' } }, { name: 'studio.removeItem', args: { name: 'ковёр' } }]);
  assert.match(reply.say, /Открыла студию/);
  assert.deepEqual(reply.remember, ['Зовут Сергей']);
  assert.equal(reply.emotion, 'good');
  assert.equal(reply.expectReply, false);
  const call = seen.find((s) => s.url === '/or/chat/completions');
  assert.equal(call.body.model, 'anthropic/claude-haiku-5.5');
  assert.equal(call.body.response_format.json_schema.name, 'assistant_reply');
  // Пустой запрос — 400 с понятным текстом.
  r = await post('/v1/ai/assistant', { text: '' });
  assert.equal(r.status, 400);
  assert.match((await r.json()).error, /Нет текста/);

  // Озвучка: звук mp3 и кто озвучил; повтор — из кэша и без лимита (лимит 2 в день).
  r = await post('/v1/ai/tts', { text: 'Готово! Убрала ковёр.', voice: 'female', emotion: 'good', speed: 1, language: 'ru' });
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('content-type'), 'audio/mpeg');
  assert.equal(r.headers.get('x-tts-provider'), 'openrouter');
  assert.equal(r.headers.get('x-tts-cache'), 'miss');
  // Чей голос — метка (без имён моделей); голос помощника — не запасной.
  const voiceTag = r.headers.get('x-tts-voice');
  assert.match(voiceTag, /^[0-9a-f]{12}$/);
  assert.equal(r.headers.get('x-tts-fallback'), '0');
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), MP3);
  for (let i = 0; i < 3; i += 1) {
    r = await post('/v1/ai/tts', { text: 'Готово! Убрала ковёр.', voice: 'female', emotion: 'good', speed: 1, language: 'ru' });
    assert.equal(r.headers.get('x-tts-cache'), 'hit');
    assert.equal(r.headers.get('x-tts-provider'), 'openrouter');
    assert.equal(r.headers.get('x-tts-voice'), voiceTag);
    assert.equal(r.headers.get('x-tts-fallback'), '0');
  }
  // OpenRouter не смог — SpeechKit.
  r = await post('/v1/ai/tts', { text: 'СБОЙ, но я скажу', voice: 'male' });
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('x-tts-provider'), 'yandex');
  assert.equal(r.headers.get('x-tts-fallback'), '1', 'запасной голос — приложение его не кэширует');
  const fallbackTag = r.headers.get('x-tts-voice');
  assert.notEqual(fallbackTag, voiceTag);
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), MP3);
  assert.equal(seen.filter((s) => s.url === '/ya/tts/v3/utteranceSynthesis').at(-1).headers.authorization, 'Api-Key ya');
  // Разговор идёт этим голосом (prefer — его метка): повтор звучит им же — из кэша, без лимита (он уже исчерпан).
  r = await post('/v1/ai/tts', { text: 'СБОЙ, но я скажу', voice: 'male', prefer: fallbackTag });
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('x-tts-cache'), 'hit');
  assert.equal(r.headers.get('x-tts-voice'), fallbackTag);
  assert.equal(r.headers.get('x-tts-fallback'), '1');
  // Дневной лимит новых фраз (2) исчерпан — JSON‑ошибка 429.
  r = await post('/v1/ai/tts', { text: 'Третья новая фраза' });
  assert.equal(r.status, 429);
  assert.match(r.headers.get('content-type'), /application\/json/);
  assert.match((await r.json()).error, /озвучек/);
  r = await post('/v1/ai/tts', { text: '' });
  assert.equal(r.status, 400);

  // Детали скана: кадры уходят ИИ‑зрению, ответ — по договору.
  r = await post('/v1/ai/scan-details', { frames: [{ id: 'k1', image: jpeg(), hint: 'потолок' }, { id: 'k2', image: jpeg() }], room: { name: 'Гостиная', ceilingHeight: 2.7, walls: 4 }, language: 'ru' });
  assert.equal(r.status, 200);
  const details = await r.json();
  assert.deepEqual(details.items[0], { frame: 'k1', kind: 'beam', title: 'Балка поперёк потолка', count: 1, lengthM: 3.2, widthM: 0.3, heightM: 0.25, box: [0.05, 0.02, 0.95, 0.12], confidence: 0.9 });
  assert.deepEqual(details.items[1], { frame: 'k2', kind: 'socket', title: 'Двойная розетка у пола', count: 2, confidence: 0.8 });
  const vision = seen.filter((s) => s.url === '/or/chat/completions').at(-1);
  assert.equal(vision.body.response_format.json_schema.name, 'scan_details');
  assert.equal(vision.body.messages.filter((m) => Array.isArray(m.content) && m.content.some((part) => part.type === 'image_url')).length, 2);
  r = await post('/v1/ai/scan-details', { frames: [{ id: 'k1', image: 'не картинка' }] });
  assert.equal(r.status, 400);
});
