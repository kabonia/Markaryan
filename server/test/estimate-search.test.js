// Поиск цен (estimate.js): запрос с городом и номерами позиций, разбор ответа по номерам, цена источника,
// запасная модель при сбое основной. Сеть подменена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.NODE_ENV = 'test';
const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'est-search-'));
config.openrouter.apiKey = 'sk-or-test';
config.openrouter.base = 'https://openrouter.ai/api/v1';
config.openrouter.helperModels = ['anthropic/claude-haiku-5.5'];
const estimate = await import('../src/estimate.js');

const calls = [];
let script = () => { throw new Error('нет ответа'); };
globalThis.fetch = async (url, options = {}) => {
  const call = { url: String(url), body: options.body ? JSON.parse(options.body) : null };
  calls.push(call);
  return script(call);
};
const reply = (items, extra = {}) => new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify({ items }) }, finish_reason: 'stop', ...extra }], usage: { cost: 0.01 } }), { status: 200, headers: { 'content-type': 'application/json' } });
const down = (status = 503) => new Response(JSON.stringify({ error: { code: status, message: 'provider down' } }), { status, headers: { 'content-type': 'application/json' } });

test('цена источника: число из строки, согласованное с вилкой; иначе — нет', () => {
  const { sourcePrice } = estimate;
  assert.equal(sourcePrice(650, 600, 640, 700), 650);
  assert.equal(sourcePrice('от 1 250 ₽/м²', 1100, 1200, 1400), 1250);
  assert.equal(sourcePrice('587,50 руб. за мешок 30 кг', 550, 600, 690), 587.5);
  assert.equal(sourcePrice('11 25', 20, 25, 30), 25); // не склеивает «11 25» в 1125
  assert.equal(sourcePrice('по прайсу', 600, 640, 700), undefined);
  assert.equal(sourcePrice(15, 600, 640, 700), undefined); // цена за другую единицу — не подтверждение
  assert.equal(sourcePrice(undefined, 600, 640, 700), undefined);
});

test('строгий разбор: остаются только источники с названной ценой', () => {
  const row = { name: 'Ротбанд 30 кг', unit: 'шт', typical: 640, low: 590, high: 690, sources: [
    { title: 'Магазин', url: 'https://shop.example/rotband', price: '649 ₽' },
    { title: 'Справочник', url: 'https://spravka.example/', price: 'по прайсу' },
    { title: 'Без цены', url: 'https://other.example/' },
  ] };
  assert.equal(estimate.sanitize(row).sources.length, 3);
  const strict = estimate.sanitize(row, { strict: true });
  assert.deepEqual(strict.sources.map((s) => s.url), ['https://shop.example/rotband']);
  assert.equal(strict.sources[0].price, 649);
});

test('строки ответа — по номеру позиции, потом по названию; лишнее и повторы не сдвигают соседей', () => {
  const items = [{ name: 'Штукатурка' }, { name: 'Грунтовка' }, { name: 'Плитка' }];
  // Модель пропустила вторую позицию и вернула строки в другом порядке.
  assert.deepEqual(estimate.alignRows(items, [{ n: 3, name: 'Плитка', typical: 3 }, { n: 1, name: 'Штукатурка', typical: 1 }]).map((r) => r?.typical), [1, undefined, 3]);
  // Без номеров и не все строки — по названию.
  assert.deepEqual(estimate.alignRows(items, [{ name: 'Плитка керамогранит', typical: 3 }, { name: 'грунтовка', typical: 2 }]).map((r) => r?.typical), [undefined, 2, 3]);
  // Без номеров, строк ровно столько же — по месту (как раньше).
  assert.deepEqual(estimate.alignRows(items, [{ name: 'a', typical: 1 }, { name: 'b', typical: 2 }, { name: 'c', typical: 3 }]).map((r) => r?.typical), [1, 2, 3]);
  // Повтор номера — номерам не верим, сверяем по названию.
  assert.deepEqual(estimate.alignRows(items, [{ n: 1, name: 'Грунтовка', typical: 2 }, { n: 1, name: 'Штукатурка', typical: 1 }]).map((r) => r?.typical), [1, 2, undefined]);
  assert.deepEqual(estimate.alignRows(items, null), [undefined, undefined, undefined]);
});

test('запасная модель: другой поставщик; off — без запасной', () => {
  assert.equal(estimate.fallbackModel('anthropic/claude-haiku-5.5'), 'deepseek/deepseek-v4.1-flash-1017');
  assert.equal(estimate.fallbackModel('deepseek/deepseek-v4.1-flash-1017'), 'anthropic/claude-haiku-5.5');
  process.env.PRICE_FALLBACK_MODEL = 'off';
  assert.equal(estimate.fallbackModel('anthropic/claude-haiku-5.5'), '');
  process.env.PRICE_FALLBACK_MODEL = 'google/gemini-4-neon';
  assert.equal(estimate.fallbackModel('anthropic/claude-haiku-5.5'), 'google/gemini-4-neon');
  assert.equal(estimate.fallbackModel('google/gemini-4-neon'), '');
  delete process.env.PRICE_FALLBACK_MODEL;
});

test('запрос: город в сообщении, номера позиций, дешёвый из быстрых поставщиков — только не для Anthropic', async () => {
  calls.length = 0;
  script = (call) => reply(call.body.messages[1].content.split('\n').slice(1).map((_, i) => ({ n: i + 1, name: 'x', typical: 100 + i, low: 90, high: 120, sources: [{ title: 's', url: 'https://s.example/p', price: 100 + i }] })));
  const items = [{ name: 'Кладка газоблока', kind: 'work', unit: 'м³', quantity: 10 }, { name: 'Газоблок D500', kind: 'material', unit: 'м³', quantity: 10 }];
  const first = await estimate.priceEstimate({ city: 'Краснодар', items }, { model: 'deepseek/deepseek-v4.1-flash-1017', cacheTag: 't1:', strict: true });
  assert.deepEqual(first.items.map((r) => r.typical), [100, 101]);
  const body = calls[0].body;
  assert.equal(body.model, 'deepseek/deepseek-v4.1-flash-1017:online');
  assert.match(body.messages[1].content, /^Город: Краснодар\. Цены в магазинах и у мастеров города Краснодар\.\n1\. \[работа\] Кладка газоблока/);
  assert.match(body.messages[0].content, /"n"/);
  assert.deepEqual(body.provider, { sort: 'price', preferred_min_throughput: { p90: 40 }, preferred_max_latency: { p90: 3 } }); // дешёвый из быстрых
  // Модель со встроенным поиском: поставщика не переставляем.
  calls.length = 0;
  await estimate.priceEstimate({ city: 'Краснодар', items }, { model: 'anthropic/claude-haiku-5.5', cacheTag: 't2:' });
  assert.equal(calls[0].body.model, 'anthropic/claude-haiku-5.5:online');
  assert.equal(calls[0].body.provider?.sort, undefined);
});

test('основная модель не ответила — отвечает запасная; пропущенная позиция ищется отдельно, а не получает чужую цену', async () => {
  calls.length = 0;
  script = (call) => {
    if (call.body.model.startsWith('deepseek/')) return down(504);
    const lines = call.body.messages[1].content.split('\n').slice(1);
    // Запасная в пачке из трёх вернула первую и третью позиции; одиночные запросы находит.
    const rows = lines.map((line, i) => ({ n: i + 1, name: line, typical: line.includes('Грунтовка') ? 200 : line.includes('Плитка') ? 300 : 100, sources: [] }));
    return reply(lines.length === 3 ? [rows[2], rows[0]] : rows);
  };
  const items = ['Штукатурка', 'Грунтовка', 'Плитка'].map((name) => ({ name, kind: 'material', unit: 'шт', quantity: 1 }));
  const result = await estimate.priceEstimate({ city: 'Сочи', items }, { model: 'deepseek/deepseek-v4.1-flash-1017', cacheTag: 't3:' });
  assert.deepEqual(result.items.map((r) => r.typical), [100, 200, 300]);
  assert.deepEqual(calls.map((c) => c.body.model), ['deepseek/deepseek-v4.1-flash-1017:online', 'anthropic/claude-haiku-5.5:online', 'deepseek/deepseek-v4.1-flash-1017:online', 'anthropic/claude-haiku-5.5:online']);
  assert.match(calls[3].body.messages[1].content, /1\. \[материал\] Грунтовка/);
});

test('нет денег на OpenRouter — запасную модель не зовём', async () => {
  calls.length = 0;
  script = () => down(402);
  const items = [{ name: 'Ламинат', kind: 'material', unit: 'м²', quantity: 1 }];
  await assert.rejects(() => estimate.priceEstimate({ city: 'Сочи', items }, { model: 'deepseek/deepseek-v4.1-flash-1017', cacheTag: 't4:', webOnly: true }), (error) => Boolean(error.outOfFunds));
  assert.ok(calls.every((c) => c.body.model.startsWith('deepseek/')));
});
