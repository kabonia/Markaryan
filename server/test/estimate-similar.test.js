// «Найти такую же» (price-estimate с similar: true): карточки похожих товаров с размерами, без выдумок, свой кэш, возврат кредитов,
// когда ничего не нашлось; обычный поиск не меняется. Сеть подменена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.NODE_ENV = 'test';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'est-similar-'));
process.env.MARKET_DIR = dir;
const { config } = await import('../src/config.js');
config.dataDir = dir;
config.openrouter.apiKey = 'sk-or-test';
config.openrouter.base = 'https://openrouter.ai/api/v1';
config.openrouter.helperModels = ['anthropic/claude-haiku-5.5'];
const estimate = await import('../src/estimate.js');
const { similarKey } = await import('../src/similar.js');

const calls = [];
let script = () => { throw new Error('нет ответа'); };
globalThis.fetch = async (url, options = {}) => {
  const body = options.body ? JSON.parse(options.body) : null;
  calls.push({ url: String(url), text: body?.messages?.[1]?.content || '', system: body?.messages?.[0]?.content || '' });
  return script(calls[calls.length - 1]);
};
const reply = (offers) => new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify({ items: [{ n: 1, offers }] }) }, finish_reason: 'stop' }], usage: { cost: 0.01 } }),
  { status: 200, headers: { 'content-type': 'application/json' } });
const fresh = () => { estimate.resetCache(); calls.length = 0; try { fs.rmSync(path.join(dir, 'estimate-cache.json')); } catch { /* ещё не писали */ } };
const chair = { name: 'Кресло мягкое, серый велюр', amount: '82 × 78 × 74 см', unit: 'шт', quantity: 1, kind: 'material' };
const ask = (extra = {}) => estimate.priceEstimate({ city: 'Краснодар', similar: true, items: [chair], ...extra });

test('похожие товары — с ценой, магазином и размером; без ссылки, цены и с чужими числами — нет', async () => {
  fresh();
  script = () => reply([
    { shop: 'Hoff', title: 'Кресло Норд', url: 'https://hoff.ru/catalog/kreslo-nord', price: '14 900 ₽', width: 80, depth: '76', height: 82 },
    { shop: 'Ozon', title: 'Кресло Осло', url: 'https://www.ozon.ru/product/1', price: 19400, width: 0, depth: 0, height: 0 },
    { shop: 'Hoff', title: 'Кресло Норд ещё раз', url: 'https://hoff.ru/catalog/kreslo-nord', price: 14900 },
    { shop: 'Поиск', title: 'Кресла', url: 'https://yandex.ru/search?text=кресло', price: 9000 },
    { shop: 'Без цены', title: 'Кресло', url: 'https://divan.ru/kreslo', price: 0 },
    { shop: 'Великан', title: 'Кресло', url: 'https://divan.ru/kreslo-2', price: 21000, width: 8000 },
  ]);
  const { items: [row] } = await ask();
  assert.deepEqual(row.sources.map((s) => [s.shop, s.price, s.width, s.depth, s.height]), [
    ['Hoff', 14900, 80, 76, 82], ['Ozon', 19400, undefined, undefined, undefined], ['Великан', 21000, undefined, undefined, undefined]]);
  assert.deepEqual([row.low, row.typical, row.high, row.unit], [14900, 19400, 21000, 'шт']);
  assert.equal(calls.length, 1);
  assert.match(calls[0].text, /Краснодар/);
  assert.match(calls[0].text, /82 × 78 × 74 см/);
});

test('та же вещь в том же городе — из памяти: бесплатно и без поиска', async () => {
  assert.equal(estimate.missingCount({ city: 'Краснодар', similar: true, items: [chair] }), 0);
  calls.length = 0;
  assert.equal((await ask()).items[0].sources.length, 3);
  assert.equal(calls.length, 0);
  assert.equal(estimate.missingCount({ city: 'Сочи', similar: true, items: [chair] }), 1);
  // Обычный поиск цены той же вещи — отдельная работа: похожие товары ему не ответ.
  assert.equal(estimate.missingCount({ city: 'Краснодар', items: [chair] }), 1);
});

test('«Поискать ещё раз» — новый поиск за полную цену, а не прежний список', async () => {
  assert.equal(estimate.missingCount({ city: 'Краснодар', similar: true, again: true, items: [chair] }), 1);
  calls.length = 0;
  script = () => reply([{ shop: 'Divan', title: 'Кресло Берг', url: 'https://divan.ru/berg', price: 17500 }]);
  assert.deepEqual((await ask({ again: true })).items[0].sources.map((s) => s.title), ['Кресло Берг']);
  assert.equal(calls.length, 1);
  assert.equal((await ask()).items[0].sources[0].title, 'Кресло Берг');
  assert.equal(calls.length, 1);
});

test('с размерами пусто — второй поиск без них; пусто совсем — честный отказ с возвратом', async () => {
  fresh();
  script = (call) => reply(/размер/.test(call.text.split('\n').pop()) && /82/.test(call.text) ? [] : [{ shop: 'Hoff', title: 'Кресло', url: 'https://hoff.ru/k', price: 9900 }]);
  assert.equal((await ask()).items[0].sources[0].price, 9900);
  assert.equal(calls.length, 2);
  fresh();
  script = () => reply([]);
  await assert.rejects(ask(), (error) => error.status === 404 && error.empty === true && error.code === 'no_prices');
  assert.equal(calls.length, 2);
});

test('из памяти — с датой того поиска, а не сегодняшней', async () => {
  fresh();
  const at = Date.now() - 3 * 86_400_000;
  fs.writeFileSync(path.join(dir, 'estimate-cache.json'), JSON.stringify({ [similarKey('Краснодар', chair)]: { at, row: { name: chair.name, sources: [] } } }));
  const { updatedAt } = await ask();
  assert.equal(calls.length, 0);
  assert.equal(Date.parse(updatedAt), Math.floor(at / 1000) * 1000);
});
