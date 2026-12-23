// Готовые ответы, которые сервер помнит для повтора того же запроса: картинки не копятся в памяти без конца.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { startServer, install } from './with-server.js';

const ME = install(670), IMAGE = 'R'.repeat(2000);
const NEW_APP = { 'X-App-Pricing': '2', 'User-Agent': 'App/400 CFNetwork/1568 Darwin/24' };

test('шестьдесят больших кадров подряд: память не растёт, повтор последнего кадра и давнего текста — без списания', async (t) => {
  const picture = Buffer.alloc(2_300_000, 7).toString('base64');
  let calls = 0, texts = 0;
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (req.method !== 'POST') return res.end('{"data":[]}');
    if (req.url.includes('/chat/')) { texts += 1; return res.end(JSON.stringify({ choices: [{ message: { content: JSON.stringify({ count: texts }) }, finish_reason: 'stop' }], usage: { cost: 0.02 } })); }
    calls += 1;
    return res.end(JSON.stringify({ created: 1, data: [{ b64_json: `${String(calls).padStart(8, '0')}${picture}`, media_type: 'image/png' }], usage: { cost: 0.06 } }));
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${fake.address().port}/or`, OPENROUTER_IMAGE_MODELS: 'google/gemini-3-pro-image',
      IMAGE_ENGINES: 'openrouter', LIMIT_PER_MINUTE_PAID: '1000', ANSWERS_MAX_MB: '40', NODE_OPTIONS: '--max-old-space-size=110' },
    files: { 'billing.json': { accounts: { [ME]: { code: 'SP-67', credits: 100_000, createdAt: new Date().toISOString(), welcomePending: false, netRub: 1_000_000, costRub: 0, freeRub: 0 } }, refs: {}, welcome: {} } },
  });
  const draw = (path, n) => server.api(ME, 'POST', path, { image: IMAGE, prompt: 'фото', requestKey: `k${n}` }, NEW_APP);
  // Разбор фото оплачен первым: картинки после него память займут, но его ответ не вытеснят.
  const count = () => server.api(ME, 'POST', '/v1/ai/json', { name: 'count_result', schema: { type: 'object' }, messages: [{ role: 'user', text: 'Посчитай', image: IMAGE }], requestKey: 'count' }, NEW_APP);
  const counted = await count();
  assert.equal(counted.status, 200, counted.body.error);
  for (let i = 0; i < 60; i += 1) assert.equal((await draw('/v1/ai/image', i)).status, 200, `кадр ${i}: ${server.log.slice(-300)}`);
  const balance = async () => (await server.api(ME, 'GET', '/v1/billing/me')).body.credits;
  const before = await balance(), made = calls;
  assert.equal((await draw('/v1/ai/image', 59)).body.image.slice(0, 8), String(made).padStart(8, '0'));
  assert.equal(await balance(), before);
  assert.equal(calls, made);
  assert.deepEqual((await count()).body.json, counted.body.json, 'ответ потерялся по дороге — повтор отдаёт его же');
  assert.equal(texts, 1);
  assert.equal(await balance(), before);
});
