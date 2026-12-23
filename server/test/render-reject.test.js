// Рендер, за который вернули кредиты: готовая картинка больше не отдаётся, повтор — новый рендер по цене. Идущий рендер
// вернуть нельзя: его цена ещё сверяется.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { startServer, install } from './with-server.js';

const ME = install(41), PACK = install(42);
const IMAGE = 'R'.repeat(2000);
const recipe = { v: 1, feature: 'room', view: 'interior', roles: ['lines'] };
const NEW_APP = { 'X-App-Pricing': '2', 'User-Agent': 'App/400 CFNetwork/1568 Darwin/24' };

/** Движок картинок: каждый раз новая картинка; `hold` — подождать, прежде чем ответить. */
async function painter(t) {
  const state = { calls: 0, hold: null };
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    if (req.method !== 'POST') { res.writeHead(200, { 'Content-Type': 'application/json' }); return res.end('{"data":[]}'); }
    state.calls += 1;
    const n = state.calls;
    if (state.hold) await state.hold;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ created: 1, data: [{ b64_json: Buffer.from(`картинка ${n}`).toString('base64'), media_type: 'image/png' }], usage: { cost: 0.06 } }));
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  state.base = `http://127.0.0.1:${fake.address().port}/or`;
  return state;
}
const account = (extra) => ({ credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0, ...extra });
async function studio(t, env = {}) {
  const paint = await painter(t);
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: paint.base, OPENROUTER_IMAGE_MODELS: 'google/gemini-3-pro-image', IMAGE_ENGINES: 'openrouter', ...env },
    files: { 'billing.json': { accounts: { [ME]: account({ code: 'SP-41' }), [PACK]: account({ code: 'SP-42', packs: { imageEdit: 3 } }) }, refs: {}, welcome: {} } },
  });
  const render = async (id, requestKey, body = {}) => (await server.api(id, 'POST', '/v1/ai/image-edit', { image: IMAGE, prompt: 'фото', recipe, facts: 'f', requestKey, ...body }, NEW_APP));
  const reject = async (id, requestKey) => (await server.api(id, 'POST', '/v1/ai/render/reject', { requestKey, reason: 'geometry' }, NEW_APP)).body;
  const credits = async (id) => (await server.api(id, 'GET', '/v1/billing/me')).body.credits;
  return { server, paint, render, reject, credits };
}

test('кредиты вернулись — прежняя картинка по тому же ключу не отдаётся, повтор рисуется и оплачивается заново', async (t) => {
  const { paint, render, reject, credits } = await studio(t);
  const before = await credits(ME);
  const first = await render(ME, 'frame:a1');
  assert.equal(first.status, 200);
  const price = before - await credits(ME);
  assert.ok(price > 0);
  assert.equal((await render(ME, 'frame:a1')).body.cached, true, 'пока не вернули — повтор бесплатный');

  const back = await reject(ME, 'frame:a1');
  assert.equal(back.refundedCredits, price);
  assert.equal(await credits(ME), before);
  const again = await render(ME, 'frame:a1');
  assert.notEqual(again.body.image, first.body.image);
  assert.equal(again.body.cached, undefined);
  assert.equal(await credits(ME), before - price, 'новый рендер — по цене');
  assert.equal(paint.calls, 2);
  // Перерисовки за счёт сервера — только у оплаченного рендера.
  await reject(ME, 'frame:a1');
  const redraw = await render(ME, 'frame:a2');
  assert.equal(redraw.status, 200);
  assert.ok(redraw.body.chargedCredits > 0, 'попытка возвращённого рендера — не бесплатная');
  assert.equal((await render(ME, 'frame:r1:a1')).status, 409, 'и «перерисовать бесплатно» — тоже');
});

test('попытки и перерисовки возвращённого рендера не остаются в готовых; из пакета — то же', async (t) => {
  const { server, render, reject } = await studio(t);
  await render(PACK, 'pack:a1');
  assert.equal((await render(PACK, 'pack:a2')).body.chargedCredits, 0);
  assert.equal((await render(PACK, 'pack:r1:a1')).body.chargedCredits, 0);
  const packs = async () => (await server.api(PACK, 'GET', '/v1/billing/me')).body.packs.imageEdit;
  assert.equal(await packs(), 2);
  await reject(PACK, 'pack:a3'); // приложение прислало ключ последней попытки
  assert.equal(await packs(), 3);
  for (const key of ['pack:a1', 'pack:a2']) assert.equal((await render(PACK, key)).body.cached, undefined, key);
  const redraw = (await render(PACK, 'pack:r1:a1')).body;
  assert.deepEqual([redraw.cached, redraw.chargedCredits], [undefined, 0], 'новый оплаченный рендер снова можно перерисовать');
});

test('бесплатные перерисовки на сегодня кончились: возврат — за все оплаченные попытки кадра, а не только за первую', async (t) => {
  const { render, reject, credits } = await studio(t, { FREE_REDRAWS_PER_DAY: '1' });
  const before = await credits(ME);
  await render(ME, 'three:a1');
  assert.equal((await render(ME, 'three:a2')).body.chargedCredits, 0);
  assert.ok((await render(ME, 'three:a3')).body.chargedCredits > 0);
  const spent = before - await credits(ME);
  assert.equal((await reject(ME, 'three:a1')).refundedCredits, spent);
  assert.equal(await credits(ME), before);
  assert.equal((await reject(ME, 'three:a1')).reason, 'already');
  assert.equal((await reject(ME, 'three:a3')).refundedCredits, 0);
});

test('возврат пришёл, пока рисовалась ещё одна попытка: её картинка не отдаётся и не запоминается', async (t) => {
  const { paint, render, reject, credits } = await studio(t);
  const before = await credits(ME);
  await render(ME, 'late:a1');
  let go;
  paint.hold = new Promise((resolve) => { go = resolve; });
  const second = render(ME, 'late:a2');
  while (paint.calls < 2) await new Promise((r) => setTimeout(r, 20));
  assert.ok((await reject(ME, 'late:a1')).refundedCredits > 0);
  go(); paint.hold = null;
  assert.equal((await second).status, 409);
  assert.equal(await credits(ME), before, 'картинку не отдали — и за эту попытку не платят');
  assert.ok((await render(ME, 'late:a2')).body.chargedCredits > 0);
});

test('рендер ещё идёт — вернуть за него нельзя: ни второго возврата, ни потерянных кредитов', async (t) => {
  const { paint, render, reject, credits } = await studio(t);
  const before = await credits(ME);
  let go;
  paint.hold = new Promise((resolve) => { go = resolve; });
  const running = render(ME, 'busy:a1');
  while (!paint.calls) await new Promise((r) => setTimeout(r, 20));
  const early = await reject(ME, 'busy:a1');
  assert.equal(early.refundedCredits, 0);
  assert.equal(early.reason, 'running');
  go();
  const done = await running;
  assert.equal(await credits(ME), before - done.body.chargedCredits);
  assert.ok(done.body.chargedCredits > 0);
  assert.equal((await reject(ME, 'busy:a1')).refundedCredits, done.body.chargedCredits);
  assert.equal(await credits(ME), before);
});
