// Оплаченные кредитами вызовы — без дневных лимитов (каждый раз списываются кредиты); лимиты — только на бесплатное.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const FAKE = await freePort(), PORT = await freePort();
const PNG = Buffer.from('fake-image').toString('base64');
const PAID = '0aa1bb2cc3dd4ee5ff60', EMPTY = '0aa1bb2cc3dd4ee5ff61';

test('paid visualisations ignore the daily limit, credits are charged every time', async (t) => {
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ created: 1, data: [{ b64_json: PNG, media_type: 'image/png' }], usage: { cost: 0.01 } }));
  }).listen(FAKE);
  const dir = './data-test-paid-limits';
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  const acc = (credits) => ({ code: 'SP-TEST', credits, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0 });
  fs.writeFileSync(`${dir}/billing.json`, JSON.stringify({ accounts: { [PAID]: acc(100), [EMPTY]: acc(0) }, refs: {}, welcome: {} }));
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, BILLING_ENABLED: '1', LIMIT_IMAGE_EDIT: '1', LIMIT_IP_MULTIPLIER: '1',
      GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENAI_API_KEY: '', BFL_API_KEY: '',
      OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, OPENROUTER_IMAGE_MODELS: 'google/gemini-3-pro-image', IMAGE_ENGINES: 'openrouter' },
    stdio: 'pipe',
  });
  t.after(() => { child.kill('SIGKILL'); fake.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const post = (install, body) => fetch(`http://127.0.0.1:${PORT}/v1/ai/image-edit`, {
    method: 'POST', headers: { 'X-Install-ID': install, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const me = async (install) => (await (await fetch(`http://127.0.0.1:${PORT}/v1/billing/me`, { headers: { 'X-Install-ID': install } })).json());

  // Дневной лимит визуализаций — 1, а оплаченных кредитами можно сколько угодно: каждый раз минус цена.
  const before = (await me(PAID)).credits;
  for (let i = 0; i < 4; i++) {
    const r = await post(PAID, { image: 'R'.repeat(2000), prompt: 'фотореализм', engine: 'auto' });
    assert.equal(r.status, 200, `visualisation ${i + 1}: ${await r.clone().text()}`);
  }
  const after = (await me(PAID)).credits;
  const { PRICES } = await import('../src/billing.js');
  assert.equal(before - after, 4 * PRICES.imageEdit, 'each visualisation costs its price');

  // Кредитов нет — «не хватает кредитов» (402), а не «дневной лимит исчерпан».
  const empty = await post(EMPTY, { image: 'R'.repeat(2000), prompt: 'фотореализм', engine: 'auto' });
  assert.equal(empty.status, 402);
  assert.doesNotMatch((await empty.json()).error, /лимит/i);
});
