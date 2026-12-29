// «Разбор фото» стоит столько, сколько показано на кнопке (`pricing.vision`), — сколько бы листов выписки или кадров скана ни ушло.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { startServer, install } from './with-server.js';

const schema = { type: 'object', properties: { found: { type: 'boolean' }, number: { type: 'string' }, area: { type: 'number' } } };
const plot = { found: true, number: '50:20:0010203:45', area: 1200, category: 'Земли населённых пунктов', use: 'ИЖС', points: [] };
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(60_000, 65)]).toString('base64');
const v2 = { 'X-App-Pricing': '2' };

/** Модель: на выписку — участок, на кадры скана — ни одной детали; каждый ответ стоит 9 центов. */
async function model(t) {
  const fake = http.createServer(async (req, res) => {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (req.method !== 'POST') return res.end('{"data":[]}');
    const sent = JSON.parse(raw), scan = JSON.stringify(sent.messages).includes('k1');
    res.end(JSON.stringify({ model: sent.model, choices: [{ message: { content: JSON.stringify(scan ? { items: [], rejected: [] } : plot) }, finish_reason: 'stop' }], usage: { cost: 0.09 } }));
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  return `http://127.0.0.1:${fake.address().port}/or`;
}

test('выписка до четырёх листов и скан до двенадцати кадров проходят по цене с кнопки; с пакетом кредиты не трогаются', async (t) => {
  const base = await model(t), [ME, PACK] = [install(71), install(72)];
  const account = (extra) => ({ credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0, ...extra });
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: base },
    files: {
      'model-prices.json': { prices: { 'anthropic/claude-opus-5.5': { prompt: 4e-6, completion: 20e-6, request: 0 } } },
      'billing.json': { accounts: { [ME]: account({ code: 'SP-71' }), [PACK]: account({ code: 'SP-72', credits: 0, packs: { vision: 5 } }) }, refs: {}, welcome: {} },
    },
  });
  const me = async (id) => (await server.api(id, 'GET', '/v1/billing/me', undefined, v2)).body;
  const shown = (await me(ME)).pricing.vision;
  assert.equal(shown, 3);

  const read = (id, sheets, maxCredits) => server.api(id, 'POST', '/v1/ai/json', {
    name: 'land_plot', schema, system: 'Сведения об участке из выписки.', maxTokens: 6000, requestKey: `parcel:${sheets}`, maxCredits,
    messages: [...Array.from({ length: sheets }, () => ({ role: 'user', text: 'Лист выписки', image: jpeg })), { role: 'user', text: 'Прочитай сведения об участке.' }],
  }, v2);
  for (const sheets of [1, 2, 3, 4]) {
    const before = (await me(ME)).credits, answer = await read(ME, sheets, shown);
    assert.equal(answer.status, 200, `листов ${sheets}: ${JSON.stringify(answer.body)}`);
    const spent = before - (await me(ME)).credits;
    assert.ok(spent > 0 && spent <= shown, `листов ${sheets}: списано ${spent}, на кнопке ${shown}`);
  }
  assert.equal((await read(PACK, 4, 0)).status, 200);
  const pack = await me(PACK);
  assert.deepEqual([pack.credits, pack.packs.vision], [0, 4]);

  for (const count of [2, 6, 12]) {
    const before = (await me(ME)).credits;
    const frames = Array.from({ length: count }, (_, i) => ({ id: `k${i + 1}`, image: jpeg, hint: 'угол у окна' }));
    const answer = await server.api(ME, 'POST', '/v1/ai/scan-details', { frames, room: { name: 'Кухня', ceilingHeight: 2.7, walls: 6 }, language: 'ru', requestKey: `scan:${count}`, maxCredits: shown }, v2);
    assert.equal(answer.status, 200, `кадров ${count}: ${JSON.stringify(answer.body)}`);
    assert.ok(before - (await me(ME)).credits <= shown, `кадров ${count}`);
  }
});
