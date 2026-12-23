// Озвучка по мере готовности через сервер — против поддельного OpenRouter, который отдаёт звук кусками: первый звук раньше
// всего, старая сборка получает то же целиком, обрыв источника — обрыв ответа (а не «короткий, но целый» звук) и возврат
// лимита, приложение бросило слушать — фраза всё равно в кэше, одна фраза сразу двоим — один вызов и одно списание.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const FAKE = await freePort(), PORT = await freePort();
const headers = { 'X-Install-ID': 'b1b2c3d4e5f60718293b', 'Content-Type': 'application/json' };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const part = (n) => Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0xc4]), Buffer.alloc(413, n)]);
const PARTS = [1, 2, 3, 4, 5].map(part), WHOLE = Buffer.concat([...PARTS, Buffer.from('TAG'), Buffer.alloc(124), Buffer.from([12])]); // в конце целой фразы — метка
const seen = [];
/** Продолжать «Открыла смету…» источник будет только после того, как первый кусок дошёл до приложения. */
let heard;
const firstHeard = new Promise((go) => { heard = go; });
/** Дождаться события (до 10 с), а не паузы на глаз. */
const until = async (check) => { for (let i = 0; i < 200 && !(await check()); i += 1) await wait(50); };

const fake = () => http.createServer(async (req, res) => {
  let raw = '';
  for await (const chunk of req) raw += chunk;
  const body = JSON.parse(raw || '{}');
  seen.push(body);
  res.writeHead(200, { 'Content-Type': 'audio/mpeg' });
  for (const [i, chunk] of PARTS.entries()) {
    if (i === 3 && body.input.includes('ОБРЫВ') && seen.filter((s) => s.input === body.input).length === 1) { res.destroy(); return; }
    res.write(chunk);
    if (body.input.startsWith('Открыла смету')) await firstHeard; else await wait(80);
  }
  res.end();
}).listen(FAKE);

test('озвучка по мере готовности через сервер', { timeout: 60_000 }, async (t) => {
  const upstream = fake();
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'voice-stream-'));
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dataDir, AI_PROVIDERS: 'openrouter', GIGACHAT_AUTH_KEY: '', HERMES_API_KEY: '', YANDEX_API_KEY: '',
      OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, LIMIT_TTS: '6', BILLING_ENABLED: '' }, stdio: 'pipe',
  });
  t.after(() => { child.kill('SIGKILL'); upstream.close(); fs.rmSync(dataDir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;
  const say = (body, options = {}) => fetch(`${base}/v1/ai/tts`, { method: 'POST', headers, body: JSON.stringify({ voice: 'female', language: 'ru', speed: 1, ...body }), ...options });
  const caps = async () => (await fetch(`${base}/v1/ai/capabilities`, { headers })).json();

  // Метка голоса известна до первой фразы.
  const before = await caps();
  assert.match(before.voice.female, /^[0-9a-f]{12}$/);
  assert.equal(before.remaining.tts, 6);

  // Новая сборка: первый кусок приходит, пока фраза ещё готовится (копил бы сервер звук — тест бы не кончился).
  let r = await say({ text: 'Открыла смету кухни.', stream: true, lock: true });
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('content-type'), 'audio/mpeg');
  assert.equal(r.headers.get('content-length'), null);
  assert.equal(r.headers.get('x-tts-cache'), 'live');
  assert.equal(r.headers.get('x-tts-voice'), before.voice.female);
  assert.equal(r.headers.get('x-tts-fallback'), '0');
  assert.equal(r.headers.get('x-tts-end'), 'TAG');
  const got = [];
  for await (const chunk of r.body) { got.push(Buffer.from(chunk)); heard(); }
  assert.deepEqual(Buffer.concat(got), WHOLE);
  assert.ok(got.length > 1);
  assert.deepEqual(seen.at(-1).provider.options.elevenlabs, { language_code: 'ru', voice_settings: { stability: 1 } });

  // Старая сборка: та же фраза — тот же звук, целиком; настроение и прежний голос разговора не в счёт.
  r = await say({ text: 'Открыла смету кухни.', emotion: 'good', prefer: '0123456789ab' });
  assert.equal(r.headers.get('x-tts-cache'), 'hit');
  assert.equal(Number(r.headers.get('content-length')), WHOLE.length);
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), WHOLE);
  r = await say({ text: 'Новая фраза старой сборке.' });
  assert.equal(r.headers.get('x-tts-cache'), 'miss');
  assert.equal(Number(r.headers.get('content-length')), WHOLE.length);
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), WHOLE);
  assert.equal((await caps()).remaining.tts, 4);

  // Источник оборвался посреди фразы: приложение видит обрыв, лимит вернулся; повтор — заново и целиком.
  r = await say({ text: 'ОБРЫВ посреди фразы.', stream: true });
  assert.equal(r.status, 200);
  await assert.rejects(r.arrayBuffer(), 'оборванный звук не выглядит целым');
  await until(async () => (await caps()).remaining.tts === 4);
  assert.equal((await caps()).remaining.tts, 4);
  r = await say({ text: 'ОБРЫВ посреди фразы.', stream: true });
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), WHOLE);
  assert.equal((await caps()).remaining.tts, 3);

  // Перебили после первого куска: фраза доделана и лежит готовой.
  const stop = new AbortController(), ready = fs.readdirSync(path.join(dataDir, 'tts-cache')).length;
  r = await say({ text: 'Перебили на полуслове.', stream: true }, { signal: stop.signal });
  await r.body.getReader().read();
  stop.abort();
  await until(() => fs.readdirSync(path.join(dataDir, 'tts-cache')).filter((name) => name.endsWith('.tts')).length >= ready + 1);
  const calls = seen.length;
  r = await say({ text: 'Перебили на полуслове.', stream: true });
  assert.equal(r.headers.get('x-tts-cache'), 'hit');
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), WHOLE);
  assert.equal(seen.length, calls);

  // Связь моргнула, приложение переспросило, пока фраза ещё готовится: тот же звук с начала, один вызов, одно списание.
  const left = (await caps()).remaining.tts;
  const one = say({ text: 'Одна фраза двоим.', stream: true });
  await wait(150);
  const two = say({ text: 'Одна фраза двоим.', stream: true });
  for (const answer of [await one, await two]) assert.deepEqual(Buffer.from(await answer.arrayBuffer()), WHOLE);
  assert.equal(seen.length, calls + 1);
  assert.equal((await caps()).remaining.tts, left - 1);
});
