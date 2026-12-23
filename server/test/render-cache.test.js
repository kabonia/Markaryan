// Кадр по ключу задачи: повтор (ответ потерялся, приложение свернули) — из кэша сразу и бесплатно; повтор, пока кадр
// рисуется, ждёт тот же рендер; разные кадры рисуются параллельно.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const FAKE = await freePort(), PORT = await freePort();
const headers = { 'X-Install-ID': 'c0ffee00c0ffee00c0ff', 'Content-Type': 'application/json' };
const image = 'I'.repeat(2000);

test('кадр по ключу задачи: один рендер на ключ, повтор — из кэша; разные кадры — параллельно', async (t) => {
  let calls = 0, drawing = 0, atOnce = 0;
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    calls += 1;
    drawing += 1; atOnce = Math.max(atOnce, drawing);
    await new Promise((resolve) => setTimeout(resolve, 400));
    drawing -= 1;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ data: [{ b64_json: Buffer.from(`frame-${calls}`).toString('base64') }], usage: { cost: 0.06 } }));
  }).listen(FAKE);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'render-cache-'));
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, NODE_ENV: 'test', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENAI_API_KEY: '', BFL_API_KEY: '',
      OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, OPENROUTER_IMAGE_MODELS: 'google/gemini-nano-banana-2.1', IMAGE_ENGINES: 'openrouter' },
    stdio: 'pipe',
  });
  t.after(() => { child.kill('SIGKILL'); fake.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const post = (requestKey) => fetch(`http://127.0.0.1:${PORT}/v1/ai/image-edit`, { method: 'POST', headers, body: JSON.stringify({ image, prompt: 'photoreal', requestKey }) }).then((r) => r.json());

  // Повтор того же кадра, пока он рисуется, — тот же рендер.
  const [a, b] = await Promise.all([post('walk:abc:0'), post('walk:abc:0')]);
  assert.equal(calls, 1);
  assert.equal(a.image, b.image);
  // Ответ потерялся — повтор из кэша, без нового рендера.
  const again = await post('walk:abc:0');
  assert.equal(again.cached, true);
  assert.equal(again.image, a.image);
  assert.equal(calls, 1);
  // Разные кадры — параллельно (4 кадра почти за время одного).
  atOnce = 0;
  await Promise.all([1, 2, 3, 4].map((i) => post(`walk:abc:${i}`)));
  assert.equal(calls, 5);
  assert.ok(atOnce > 1, 'кадры рисуются по одному');
  // Без ключа — каждый раз новый рендер (как раньше).
  await post(undefined);
  assert.equal(calls, 6);
});
