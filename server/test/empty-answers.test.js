// ИИ ответил, но ничего не нашёл: план без комнат, смета без строк, чек без итога, комната без размеров — отказ с понятной
// фразой и полным возвратом. Верные «ничего» (дефектов нет, предметов ноль) — обычный ответ. Прочитал, но не сходится (повторные
// метки, строки против итога, контур против площади) — читает запасная модель (photo-tools.js).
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
    let raw = '';
    for await (const chunk of req) raw += chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (req.method !== 'POST') return res.end('{"data":[]}');
    state.sent = JSON.parse(raw);
    state.calls += 1;
    if (state.delay) await new Promise((resolve) => { setTimeout(resolve, state.delay); });
    const answer = typeof state.answer === 'function' ? state.answer(state.sent) : state.answer;
    const choice = state.cut ? { message: { content: '' }, finish_reason: 'length' } : { message: { content: state.text ?? JSON.stringify(answer) }, finish_reason: 'stop' };
    res.end(JSON.stringify({ model: state.sent.model, choices: [choice], usage: { cost: state.cost } }));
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

/** Прочитать снимок: `answers` — что ответят основная и запасная модели; возвращает ответ приложению и что ушло моделям. */
async function reading(name, answers, { schema = { type: 'object', properties: {} }, system = 'Прочитай.', lang = null } = {}) {
  const { config } = await import('../src/config.js');
  const { read } = await import('../src/photo-tools.js');
  const { fetch } = globalThis, before = { ...config.openrouter }, sent = [];
  Object.assign(config.openrouter, { base: 'https://openrouter.ai/api/v1', apiKey: 'sk' });
  globalThis.fetch = async (url, options) => {
    sent.push(JSON.parse(options.body));
    return new Response(JSON.stringify({ model: sent.at(-1).model, choices: [{ finish_reason: 'stop', message: { content: JSON.stringify(answers[sent.length - 1]) } }] }));
  };
  try {
    const answer = await read(name, { system, schema, messages: [{ role: 'user', text: 'x', image: 'A'.repeat(200) }], lang });
    const [first] = sent;
    return { answer, readers: sent.map((b) => b.model.split('/')[1]), system: first.messages[0].content, schema: first.response_format.json_schema.schema };
  } finally {
    globalThis.fetch = fetch;
    Object.assign(config.openrouter, before);
  }
}
const grid = (n, step = 40) => Array.from({ length: n }, (_, i) => [100 + (i % 10) * step, 100 + Math.floor(i / 10) * step]);

test('счёт: точки парами, приложению — в прежнем виде; метки вплотную — сомнительные, их много — считает и запасная модель', async () => {
  const pack = (points, doubts = []) => ({ kind: 'rebar', objectName: 'Арматура', points, doubts, note: 'Видно хорошо.' });
  const one = await reading('count_result', [pack(grid(50), [1])], { system: 'Считай. sure — false только там, где правда не видно, предмет это или тень, щель или край соседнего; у остальных true. В note — коротко.' });
  assert.deepEqual([one.answer.points.length, one.answer.points[0], one.answer.points[1].sure, one.answer.merged], [50, { x: 100, y: 100, sure: true }, false, undefined]);
  assert.match(one.system, /^Считай\. points — список пар .* В note — коротко\./s);
  assert.doesNotMatch(one.system, /sure — false/);
  assert.deepEqual(one.schema.required, ['kind', 'objectName', 'points', 'doubts', 'note']);
  // Совпавшая метка сливается, метка вплотную остаётся сомнительной; четыре из пятидесяти — модель сбилась.
  const near = await reading('count_result', [pack([...grid(200, 20), [101, 101], [124, 101]])]);
  assert.deepEqual([near.answer.points.length, near.answer.merged, near.readers.length], [201, 2, 1]);
  assert.deepEqual(near.answer.points.filter((p) => !p.sure), [{ x: 124, y: 101, sure: false }]);
  const lost = await reading('count_result', [pack([...grid(50), [103, 104], [143, 104], [183, 104], [223, 104]]), pack(grid(48))]);
  assert.deepEqual([lost.answer.points.length, lost.answer.second, lost.readers], [48, 54, ['gpt-6.2-sol', 'claude-sonnet-5.6']]);
  assert.equal(lost.answer.note, 'Видно хорошо. Два счёта разошлись: 48 и 54 — проверьте метки.');
  // Тонкие прутки среди толстых и россыпь: близкие соседи — разные предметы.
  const thin = [[300, 340], [315, 340], [307, 353]];
  assert.equal((await reading('count_result', [pack([...grid(60), ...thin])])).answer.points.length, 63);
  assert.equal((await reading('count_result', [{ ...pack([[100, 100], [130, 100], [600, 700], [800, 200], [300, 900]]), kind: 'other' }])).answer.points.length, 5);
});

test('снимки: сбой основной модели — запасная, а не другой поставщик; PHOTO_OPUS и PHOTO_READERS_OFF', async (t) => {
  const { config } = await import('../src/config.js');
  const before = { ...config.openrouter }, providers = config.providers, yandex = { ...config.yandex }, { fetch } = globalThis;
  t.after(() => { globalThis.fetch = fetch; Object.assign(config.openrouter, before); Object.assign(config.yandex, yandex); config.providers = providers; });
  Object.assign(config.openrouter, { base: 'https://openrouter.ai/api/v1', apiKey: 'sk' });
  Object.assign(config.yandex, { apiKey: 'k', folderId: 'f' });
  config.providers = ['openrouter', 'yandex'];
  const { read, readerOf } = await import('../src/photo-tools.js');
  const sent = [];
  let reply = () => ({ status: 503, body: { error: { message: 'busy' } } });
  globalThis.fetch = async (url, options) => {
    const body = JSON.parse(options.body), { status = 200, ...answer } = reply(body);
    sent.push(`${new URL(url).host} ${body.model.split('/')[1]} ${body.reasoning?.effort}`);
    return new Response(JSON.stringify(answer.body), { status });
  };
  const ask = (name) => read(name, { system: 'Считай', schema: { type: 'object', properties: {} }, messages: [{ role: 'user', text: 'x', image: 'A'.repeat(200) }] });
  await assert.rejects(ask('count_result'));
  assert.deepEqual(sent.splice(0), ['openrouter.ai gpt-6.2-sol medium', 'openrouter.ai claude-sonnet-5.6 medium']);

  const say = (content, finish = 'stop') => ({ body: { model: 'm', choices: [{ finish_reason: finish, message: { content: JSON.stringify(content) } }] } });
  const pack = { kind: 'rebar', objectName: '', points: grid(5), doubts: [], note: '' };
  reply = (body) => (/sol/.test(body.model) ? { status: 503, body: {} } : say(pack));
  assert.match((await ask('count_result')).note, /Счёт неточный/, 'a dense pack counted by the spare model is to be checked');
  // Длинная смета: обе модели упёрлись в предел — приложение получает прочитанное с пометкой, счёт — отказ.
  reply = () => say({ total: 0, lines: [{ quantity: 1, price: 2 }] }, 'length');
  const meta = {};
  assert.equal((await read('quote', { system: 's', schema: { type: 'object', properties: {} }, messages: [{ role: 'user', text: 'x', image: 'A'.repeat(200) }], meta })).lines.length, 1);
  assert.equal(meta.truncated, true);
  await assert.rejects(ask('count_result'), /не успел ответить полностью/);
  // Второе чтение сошлось, но оборвано: пометка — о нём, а не о первом.
  reply = (body) => (/sonnet/.test(body.model) ? say({ total: 10, lines: [{ name: 'Стяжка', quantity: 1, price: 2 }] }) : say({ total: 2, lines: [{ name: 'Стяжка', quantity: 1, price: 2 }] }, 'length'));
  const second = {};
  assert.equal((await read('quote', { system: 's', schema: { type: 'object', properties: {} }, messages: [{ role: 'user', text: 'x', image: 'A'.repeat(200) }], meta: second })).total, 2);
  assert.equal(second.truncated, true);

  config.openrouter.photoOpus = true;
  assert.deepEqual([readerOf('count_result').main, readerOf('defects').main[0], readerOf('quote').main[0]], [['anthropic/claude-opus-5.6', 'low'], 'anthropic/claude-opus-5.6', 'anthropic/claude-sonnet-5.6']);
  config.openrouter.photoReadersOff = ['count_result'];
  sent.length = 0;
  reply = () => say({ points: [{ x: 1, y: 2, sure: true }] });
  assert.deepEqual(await ask('count_result'), { points: [{ x: 1, y: 2, sure: true }] });
  assert.deepEqual([readerOf('count_result'), sent], [null, ['openrouter.ai claude-opus-5.5 high']]);
});

test('чек и смета: строки не дали итог — перечитывает запасная модель; скидка прежним сборкам — строкой чека', async () => {
  const item = (name, sum) => ({ name, sum, count: 1, unit: 'шт' });
  const shop = (total, discount, ...items) => ({ store: 'Магазин', date: null, total, discount, category: 'Отделка', items, more: [] });
  const old = await reading('receipt', [shop(1000, 50, item('Клей', 700), item('Затирка', 350))], { schema: {}, system: 'Чек: unit — «шт», как напечатано (не видно — не пиши). Чеков на фото несколько — первый верни.' });
  assert.deepEqual([old.readers.length, old.answer.items.at(-1), old.answer.mismatch, 'discount' in old.answer], [1, { name: 'Скидка', sum: -50, count: null, unit: null }, undefined, false]);
  assert.match(old.system, /^Чек: unit — «шт», как напечатано\. discount — .* не угадывай\. Чеков на фото несколько/);
  assert.deepEqual(old.schema.properties.discount, { type: ['number', 'null'] });
  const asks = { schema: { type: 'object', properties: { total: { type: 'number' }, discount: { type: ['number', 'null'] } } } };
  assert.equal((await reading('receipt', [shop(1000, -50, item('Клей', 1050))], asks)).answer.discount, -50);
  assert.equal((await reading('receipt', [shop(1000, -50, item('Клей', 1000))], asks)).answer.discount, null, 'the lines are already after the discount');
  // Запасная прочла верно; обе не сошлись — разница и строки, которые прочитаны по‑разному.
  const fixed = await reading('receipt', [shop(1000, null, item('Клей', 700), item('Затирка', 800)), shop(1000, null, item('Клей', 700), item('Затирка', 300))], asks);
  assert.deepEqual([fixed.answer.items[1].sum, fixed.answer.mismatch, fixed.readers], [300, undefined, ['claude-sonnet-5.6', 'gpt-6.2-sol']]);
  const line = (name, quantity, price) => ({ name, kind: 'work', unit: 'м²', quantity, price });
  const quote = (total, ...lines) => ({ contractor: '', total, lines, possiblyMissing: [], notes: '' });
  const apart = await reading('quote', [quote(10_000, line('Стяжка', 10, 500), line('Плитка', 2, 690)), quote(10_000, line('Плитка', 2, 890), line('Стяжка', 10, 500))]);
  assert.deepEqual([apart.answer.mismatch, apart.answer.differs], [3_620, [1]], 'a smaller gap is not a better reading');
  assert.equal((await reading('quote', [quote(1_000.4, line('Плинтус', 30, 33.33))])).readers.length, 1, 'rounding of a price per unit is not a mistake');
  assert.equal((await reading('quote', [quote(0, line('Плинтус', 30, 33))])).readers.length, 1, 'no total — nothing to compare');
});

test('план: неподписанное — null, контур сверяется с подписанной площадью', async () => {
  const schema = { type: 'object', properties: { ceilingHeight: { type: 'number' }, floor: { type: 'integer' }, rooms: { type: 'array', items: { type: 'object', properties: { name: { type: 'string' }, polygon: { type: 'array', items: { type: 'array', items: { type: 'number' } } } } } } } };
  const room = (name, area, polygon = square) => ({ name, area, polygon });
  const plan = (...rooms) => ({ ceilingHeight: null, floor: null, rooms });
  const long = [[0, 0], [4.4, 0], [4.4, 3], [0, 3]];
  const good = await reading('floor_plan', [plan(room('Кухня', 12), room('С/у', null))], { schema, system: 'Высота потолка — если указана, иначе не заполняй.' });
  assert.deepEqual([good.answer.ceilingHeight, good.answer.mismatch, good.readers.length], [null, undefined, 1]);
  assert.match(good.system, /^area — подписанная на плане площадь комнаты.*иначе null\./);
  assert.deepEqual([good.schema.properties.ceilingHeight.type, good.schema.properties.floor.type], [['number', 'null'], ['integer', 'null']]);
  assert.deepEqual(Object.keys(good.schema.properties.rooms.items.properties), ['name', 'area', 'polygon']);
  const fixed = await reading('floor_plan', [plan(room('Кухня', 12, long)), plan(room('Кухня', 12))], { schema });
  assert.deepEqual([fixed.answer.rooms[0].polygon, fixed.answer.mismatch], [square, undefined]);
  // Запасная комнату потеряла — остаётся первый ответ, а спорная комната названа.
  const kept = await reading('floor_plan', [plan(room('Кухня', 12), room('Зал', 12, long)), plan(room('Зал', null))], { schema });
  assert.deepEqual([kept.answer.rooms.length, kept.answer.mismatch], [2, [1]]);
});

test('снимок стоит по своей модели; вторая проверка — другой моделью, один раз и без списания', async (t) => {
  const ai = await model(t);
  const ME = install(63);
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: ai.base, OPENROUTER_MODELS: 'anthropic/claude-opus-5.5,anthropic/claude-opus-5.6,anthropic/claude-sonnet-5.6,openai/gpt-6.2-sol' },
    files: {
      'billing.json': { accounts: { [ME]: { code: 'SP-63', credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0 } }, refs: {}, welcome: {} },
      'model-prices.json': { prices: Object.fromEntries([['anthropic/claude-opus-5.5', 4, 20], ['anthropic/claude-opus-5.6', 4, 20], ['anthropic/claude-sonnet-5.6', 2, 10], ['openai/gpt-6.2-sol', 2, 10]].map(([id, a, b]) => [id, { prompt: a * 1e-6, completion: b * 1e-6 }])) },
    },
  });
  const ask = (body) => server.api(ME, 'POST', '/v1/ai/json', { name: 'defects', schema: { type: 'object', properties: { defects: { type: 'array', items: { type: 'object', properties: { norm: { type: 'string' } } } } } }, messages: [{ role: 'user', text: 'Найди', image: 'A'.repeat(500) }], maxTokens: 4000, ...body }, { 'X-App-Pricing': '2' });
  const me = async () => (await server.api(ME, 'GET', '/v1/billing/me', undefined, { 'X-App-Pricing': '2' })).body;
  const { pricing } = await me();
  assert.deepEqual([pricing.vision, pricing.photoTools.quote, pricing.photoTools.defects], [3, [1, 1, 1, 1], [1, 1, 1, 1]]);
  assert.equal((await server.api(ME, 'GET', '/v1/ai/capabilities')).body.secondLook, true);

  ai.answer = { defects: [{ norm: null }] };
  const first = await ask({ requestKey: 'd1', maxCredits: 3 });
  assert.deepEqual([first.status, first.body.model, first.body.json], [200, 'anthropic/claude-sonnet-5.6', { defects: [{ norm: null }] }]);
  assert.deepEqual(ai.sent.response_format.json_schema.schema.properties.defects.items.properties.norm, { type: ['string', 'null'] });
  assert.equal((await me()).credits, 99, 'one credit instead of the three shown by older builds');
  const second = await ask({ requestKey: 'd1:second', parentKey: 'd1', second: true });
  assert.deepEqual([second.status, second.body.model], [200, 'openai/gpt-6.2-sol']);
  assert.equal((await ask({ requestKey: 'd1:third', parentKey: 'd1', second: true })).status, 409);
  assert.equal((await ask({ requestKey: 'x', parentKey: 'чужой', second: true })).status, 409);
  assert.equal((await me()).credits, 99);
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

test('постройка словами — своей моделью и по её цене; молчащий переводчик пожеланий и пустой ответ в чате', async (t) => {
  const ai = await model(t), ME = install(64);
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: ai.base, OPENROUTER_MODELS: 'anthropic/claude-opus-5.5,anthropic/claude-sonnet-5.6', LIMIT_HELPER: '100' },
    files: {
      'billing.json': { accounts: { [ME]: { code: 'SP-64', credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0 } }, refs: {}, welcome: {} },
      'model-prices.json': { prices: { 'anthropic/claude-opus-5.5': { prompt: 4e-6, completion: 20e-6 }, 'anthropic/claude-sonnet-5.6': { prompt: 2e-6, completion: 10e-6 }, 'anthropic/claude-haiku-5.5': { prompt: 1e-7, completion: 5e-7 } } },
    },
  });
  const v2 = { 'X-App-Pricing': '2' };
  const me = async () => (await server.api(ME, 'GET', '/v1/billing/me', undefined, v2)).body;
  const price = (await me()).pricing.tools.yard_model;
  ai.cost = 0.07;
  ai.answer = { title: 'Баня', parts: Array.from({ length: 3 }, () => ({ w: 1, h: 1 })) };
  const built = await server.api(ME, 'POST', '/v1/ai/json', { name: 'yard_model', model: 'anthropic/claude-opus-5.5', schema: { type: 'object', properties: { parts: { type: 'array', items: { type: 'object' } } } }, messages: [{ role: 'user', text: 'Баня 6 на 4' }], maxTokens: 12_000, requestKey: 'y1', maxCredits: 3 }, v2);
  assert.deepEqual([built.status, built.body.model, price, (await me()).credits], [200, 'anthropic/claude-sonnet-5.6', 2, 98], JSON.stringify(built.body));

  // Переводчик молчит — через пять секунд уходят исходные слова.
  ai.delay = 8_000;
  const at = Date.now();
  const wish = await server.api(ME, 'POST', '/v1/ai/chat', { tier: 'helper', purpose: 'prompt', messages: [{ role: 'user', text: 'синие стены' }] }, v2);
  assert.deepEqual([wish.status, wish.body.text], [200, 'синие стены']);
  assert.ok(Date.now() - at < 7_000);
  ai.delay = 0;
  // Пустой ответ в чате — ошибка с возвратом, а не пустое сообщение.
  ai.text = '';
  const empty = await server.api(ME, 'POST', '/v1/ai/chat', { system: 'Помощник', messages: [{ role: 'user', text: 'Как?' }], requestKey: 'c1' }, v2);
  assert.deepEqual([empty.status, (await me()).credits], [502, 98]);
});
