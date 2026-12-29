// ИИ ответил, но ничего не нашёл: план без комнат, смета без строк, чек без итога, комната без размеров — отказ с понятной
// фразой и полным возвратом. Верные «ничего» (дефектов нет, предметов ноль) — обычный ответ.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';
import { requireContent } from '../src/empty-answers.js';

const square = [[0, 0], [4, 0], [4, 3], [0, 3]];
const EMPTY = {
  floor_plan: [{ rooms: [] }, {}, { rooms: [{ name: 'Кухня', polygon: [[0, 0], [1, 0]] }] }, { rooms: [{ name: 'Кухня', polygon: [[0, 0], [1, 1], [2, 2]] }] }, null],
  quote: [{ lines: [], possiblyMissing: ['Грунтовка'] }, { lines: [{ name: ' ' }] }, {}],
  receipt: [{ total: 0 }, { store: 'Магазин' }, { total: -5 }, { total: 1e13 }, { total: '500' }],
  room_size: [{ length: 0, width: 3, height: 2.7 }, { height: 2.7 }, {}],
  land_plot: [{ found: false, number: '50:20:0010203:45', area: 600, points: [] }, { found: true, number: 'нет', area: 0, category: 'Земли населённых пунктов', use: '', points: [{ x: 1, y: 2 }] }, {}],
  yard_model: [{ name: 'Баня', parts: [] }, { name: 'Баня', parts: [{ s: 'box', w: 2, h: 0 }, { s: 'box', w: 1, h: 1 }] }, {}],
};
const FULL = {
  floor_plan: { rooms: [{ name: 'Пустой', polygon: [] }, { name: 'Кухня', polygon: square }] }, quote: { lines: [{ name: 'Стяжка', price: 500 }] },
  receipt: { total: 1250.5 }, room_size: { length: 4, width: 3, height: 2.7 },
  land_plot: { found: true, number: '50:20:0010203:45', area: 0, category: '', use: '', points: [] },
  yard_model: { name: 'Баня', parts: [{ s: 'box', w: 2, h: 1 }, { s: 'box', w: 1, h: 1 }, { s: 'gable', w: 3, h: 1 }] },
};

test('пусто — по каждому виду; полный ответ и чужие инструменты проходят как есть', () => {
  for (const [name, answers] of Object.entries(EMPTY)) {
    for (const answer of answers) assert.throws(() => requireContent(name, answer, null), (e) => e.status === 422 && e.empty && /[а-я]/.test(e.message), `${name} ${JSON.stringify(answer)}`);
    assert.equal(requireContent(name, FULL[name], null), FULL[name]);
    for (const lang of ['en', 'es', 'zh', 'de']) assert.throws(() => requireContent(name, {}, lang), (e) => !/[а-яё]/i.test(e.message));
  }
  for (const [name, answer] of [['defects', { defects: [] }], ['count_result', { count: 0 }], ['design_proposal', {}], ['constructor', {}]]) assert.equal(requireContent(name, answer, null), answer);
});

/** Модель, которая отвечает тем, что велено; каждый ответ стоит `cost` долларов. */
async function model(t) {
  const state = { answer: {}, cost: 0.02, calls: 0, cut: false };
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (req.method !== 'POST') return res.end('{"data":[]}');
    state.calls += 1;
    res.end(JSON.stringify({ choices: [state.cut ? { message: { content: '' }, finish_reason: 'length' } : { message: { content: JSON.stringify(state.answer) }, finish_reason: 'stop' }], usage: { cost: state.cost } }));
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  state.base = `http://127.0.0.1:${fake.address().port}/or`;
  return state;
}

test('пустой ответ: кредиты и единицы пакета возвращаются целиком, расход — не против человека; повтор тем же ключом — новая попытка', async (t) => {
  const ai = await model(t);
  const [ME, PACK] = [install(61), install(62)];
  const account = (extra) => ({ credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0, ...extra });
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: ai.base, EMPTY_REFUNDS_PER_DAY: '3' },
    files: { 'billing.json': { accounts: { [ME]: account({ code: 'SP-61' }), [PACK]: account({ code: 'SP-62', packs: { vision: 2 } }) }, refs: {}, welcome: {} } },
  });
  const image = 'A'.repeat(500);
  const ask = (id, name, requestKey, headers = {}) => server.api(id, 'POST', '/v1/ai/json', { name, schema: { type: 'object' }, messages: [{ role: 'user', text: 'Прочитай', image }], requestKey }, { 'X-App-Pricing': '2', ...headers });
  const credits = async (id) => (await server.api(id, 'GET', '/v1/billing/me')).body.credits;

  ai.answer = { total: 0 };
  const no = await ask(ME, 'receipt', 'r1');
  assert.equal(no.status, 422);
  assert.deepEqual([no.body.error, no.body.refunded, no.body.code], ['Не нашли итог на чеке — снимите ровнее, чтобы была видна сумма.', true, 'empty']);
  assert.ok(no.body.refundedCredits > 0);
  assert.equal(await credits(ME), 100);
  assert.match((await ask(ME, 'receipt', 'r-en', { 'X-App-Language': 'en' })).body.error, /^Couldn't find the total/);

  // Пакет: возвращается единица пакета.
  ai.answer = { lines: [] };
  const pack = await ask(PACK, 'quote', 'q1');
  assert.deepEqual([pack.status, pack.body.refunded], [422, true]);
  assert.equal((await server.api(PACK, 'GET', '/v1/billing/me')).body.packs.vision, 2);

  // Тот же ключ — не прежний отказ из памяти: снова спрашиваем ИИ, удачный ответ оплачен.
  const before = ai.calls;
  ai.answer = { total: 990 };
  const yes = await ask(ME, 'receipt', 'r1');
  assert.deepEqual([yes.status, yes.body.json.total, ai.calls], [200, 990, before + 1]);
  const paid = 100 - await credits(ME);
  assert.ok(paid > 0);

  // Третий пустой за день — ещё целиком, четвёртый — как обычный сбой: за вычетом того, что взял ИИ.
  ai.answer = { rooms: [] };
  assert.equal((await ask(ME, 'floor_plan', 'p1')).body.refunded, true);
  assert.equal(await credits(ME), 100 - paid);
  const last = await ask(ME, 'floor_plan', 'p2');
  assert.deepEqual([last.status, last.body.refunded], [422, undefined]);
  assert.ok(last.body.refundedCredits < 100);
  assert.ok(await credits(ME) < 100 - paid);
  // Возвраты за рендер это не тронуло, а история показывает возвраты.
  const { operations } = (await server.api(ME, 'GET', '/v1/billing/history')).body;
  assert.equal(operations.filter((o) => o.status === 'failed').length, 3);
  await server.stop();
  const saved = JSON.parse(fs.readFileSync(path.join(server.dir, 'billing.json'), 'utf8')).accounts[ME];
  assert.equal(saved.rejectCount, undefined);
});

test('ИИ оборвал ответ: кредиты возвращаются целиком, хотя он успел потратить; сверх предела дня — сказано, сколько вернули', async (t) => {
  const ai = await model(t), ME = install(63);
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: ai.base, EMPTY_REFUNDS_PER_DAY: '1' },
    files: { 'billing.json': { accounts: { [ME]: { code: 'SP-63', credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0 } }, refs: {}, welcome: {} } },
  });
  const ask = (requestKey) => server.api(ME, 'POST', '/v1/ai/json', { name: 'design_proposal', schema: { type: 'object' }, messages: [{ role: 'user', text: 'Комната' }], requestKey }, { 'X-App-Pricing': '2' });
  const credits = async () => (await server.api(ME, 'GET', '/v1/billing/me')).body.credits;
  ai.cut = true;
  const whole = await ask('d1');
  assert.deepEqual([whole.status, whole.body.refunded, whole.body.refundedCredits === whole.body.paidCredits, await credits()], [502, true, true, 100]);
  const part = await ask('d2');
  assert.deepEqual([part.status, part.body.refunded, await credits()], [502, undefined, 100 - part.body.paidCredits + part.body.refundedCredits]);
  assert.ok(part.body.refundedCredits < part.body.paidCredits);
});
