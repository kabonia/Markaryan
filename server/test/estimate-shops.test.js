// «Сравнить магазины» (price-estimate с shops: true): два прохода — по одним и тем же сетям и без фильтра, число поисков в
// пределах цены задачи, фасовки и магазины в ответе, свой кэш, отказ поиска по сайту. Обычный поиск цен не меняется.
// Сеть подменена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.NODE_ENV = 'test';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'est-shops-'));
process.env.MARKET_DIR = dir;
const { config } = await import('../src/config.js');
config.dataDir = dir;
config.openrouter.apiKey = 'sk-or-test';
config.openrouter.base = 'https://openrouter.ai/api/v1';
config.openrouter.helperModels = ['anthropic/claude-haiku-5.5'];
const estimate = await import('../src/estimate.js');
const shops = await import('../src/shop-prices.js');
const pricing = await import('../src/pricing.js');
const { newMeter, withCost } = await import('../src/util.js');

const calls = [];
let script = () => { throw new Error('нет ответа'); };
globalThis.fetch = async (url, options = {}) => {
  const call = { url: String(url), body: options.body ? JSON.parse(options.body) : null };
  call.names = (call.body?.messages?.[1]?.content || '').split('\n').slice(1).map((l) => /^\d+\. \[материал\] (.*?)(?: — | \(ед|,|$)/.exec(l)?.[1]);
  call.sites = call.body?.plugins?.[0]?.include_domains || [];
  calls.push(call);
  return script(call);
};
const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const reply = (items) => json({ choices: [{ message: { content: JSON.stringify({ items }) }, finish_reason: 'stop' }], usage: { cost: 0.01 } });
const offer = (site, price, extra = {}) => ({ shop: site.split('.')[0], title: 'Товар', url: `https://${site}/p/1`, price, size: 1, ...extra });
const item = (name, extra = {}) => ({ name, kind: 'material', unit: 'шт', quantity: 2, ...extra });
const fresh = () => { estimate.resetCache(); calls.length = 0; try { fs.rmSync(path.join(dir, 'estimate-cache.json')); } catch { /* ещё не писали */ } };

test('первый проход — по одним и тем же сетям, второй — без фильтра и только там, где магазинов меньше двух', async () => {
  fresh();
  script = (call) => reply(call.names.map((name, i) => ({ n: i + 1, offers: call.sites.length
    ? (name === 'Плинтус' ? [offer('petrovich.ru', 300)] : [offer('lemanapro.ru', 100), offer('petrovich.ru', 120), offer('saturn.net', 110)])
    : [offer('ugstroys.ru', 250), offer('petrovich.ru', 999)] })));
  const names = ['Клей', 'Затирка', 'Розетка', 'Кабель', 'Краска', 'Плинтус'];
  const result = await estimate.priceEstimate({ city: 'Краснодар', shops: true, items: names.map((n) => item(n)) });
  assert.deepEqual(result.items.map((r) => r.name), names);
  assert.deepEqual(calls.map((c) => c.names.length), [4, 2, 1]);
  assert.ok(calls[0].sites.includes('lemanapro.ru') && !calls[0].sites.some((s) => /ozon|wildberries|yandex/.test(s)));
  assert.deepEqual(calls[2].names, ['Плинтус']);
  assert.deepEqual(calls[2].sites, []);
  assert.match(calls[2].body.messages[0].content, /уже нашлись другие позиции: petrovich/);
  const glue = result.items[0], plinth = result.items[5];
  assert.deepEqual(glue.sources.map((s) => [s.shop, s.price]), [['lemanapro', 100], ['saturn', 110], ['petrovich', 120]]);
  assert.deepEqual([glue.low, glue.typical, glue.high], [100, 110, 120]);
  assert.match(glue.at, /^\d{4}-\d\d-\d\dT[\d:]+Z$/);
  // Предложения двух проходов — вместе, магазин один раз.
  assert.deepEqual(plinth.sources.map((s) => [s.shop, s.price]), [['ugstroys', 250], ['petrovich', 300]]);
  // Запрос модели: город в сообщении, поиск включён, страницы без цены не нужны.
  const body = calls[0].body;
  assert.equal(body.model, 'anthropic/claude-haiku-5.5:online');
  assert.match(body.messages[1].content, /Город: Краснодар/);
  assert.match(body.messages[0].content, /из разных магазинов/);
  assert.match(body.messages[0].content, /Не видел цену/);
});

test('поисков не больше, чем заложено в цену задачи, — на любой длине списка', async () => {
  for (const n of [1, 2, 4, 5, 9, 17, 40]) {
    fresh();
    script = (call) => reply(call.names.map((_, i) => ({ n: i + 1, offers: [] }))); // худший случай: ничего не нашлось
    await assert.rejects(estimate.priceEstimate({ city: 'Омск', shops: true, items: Array.from({ length: n }, (_, i) => item(`Товар ${i}`)) }), (e) => e.status === 404 && e.code === 'no_prices' && e.empty === true);
    const searches = calls.reduce((sum, c) => sum + c.names.length, 0);
    assert.equal(searches, 2 * n);
    assert.ok((searches / 5) * pricing.PRICE_SEARCH_USD <= pricing.priceSearchUsd(n) + 1e-9, `${n}: ${searches}`);
    for (const call of calls) assert.match(call.body.messages[0].content, new RegExp(`не больше ${call.names.length}\\.`));
  }
});

test('оплаченного не хватает на следующий поиск — найденное остаётся, остальное помечено «не успели»', async () => {
  fresh();
  script = (call) => reply(call.names.map((_, i) => ({ n: i + 1, offers: [offer('lemanapro.ru', 100), offer('petrovich.ru', 120)] })));
  const items = Array.from({ length: 40 }, (_, i) => item(`Товар ${i}`));
  const meter = newMeter(0.085); // каждый ответ «стоит» 0,01
  const result = await withCost(meter, () => estimate.priceEstimate({ city: 'Омск', shops: true, items }));
  const found = result.items.filter((r) => r.sources), failed = result.items.filter((r) => r.failed);
  assert.ok(found.length >= 4 && failed.length > 0 && found.length + failed.length === 40);
  assert.ok(failed.every((r) => r.missing === true));
});

test('свой кэш: повтор бесплатный, а обычный поиск ту же позицию ищет по‑своему', async () => {
  fresh();
  script = (call) => reply(call.names.map((_, i) => ({ n: i + 1, name: 'x', typical: 77, low: 70, high: 90, offers: [offer('lemanapro.ru', 100), offer('petrovich.ru', 120)], sources: [{ title: 's', url: 'https://s.example/p', price: 77 }] })));
  const body = { city: 'г. Краснодар', shops: true, items: [item('Клей', { amount: 'мешок 25 кг', unit: 'кг' }), item('Клей', { amount: 'мешок 25 кг', unit: 'кг', quantity: 9 })] };
  assert.equal(estimate.missingCount(body), 1); // одинаковые позиции ищем один раз
  const first = await estimate.priceEstimate(body);
  assert.equal(calls.length, 1);
  assert.deepEqual(first.items.map((r) => r.quantity), [2, 9]);
  assert.equal(estimate.missingCount({ ...body, city: 'Краснодар' }), 0);
  await estimate.priceEstimate(body);
  assert.equal(calls.length, 1);
  // Другая фасовка — другой поиск.
  assert.equal(estimate.missingCount({ ...body, items: [item('Клей', { amount: 'мешок 5 кг', unit: 'кг' })] }), 1);
  // Обычный поиск (без shops) — прежний запрос, прежний ответ, свой кэш.
  const plain = { city: 'Краснодар', items: [item('Клей', { amount: 'мешок 25 кг', unit: 'кг' })] };
  assert.equal(estimate.missingCount(plain), 1);
  const usual = await estimate.priceEstimate(plain, { webOnly: true });
  assert.equal(calls.length, 2);
  assert.equal(usual.items[0].typical, 77);
  assert.equal(usual.items[0].at, undefined);
  assert.deepEqual(calls[1].body.plugins, [{ id: 'web', max_results: 5 }]);
  assert.equal(calls[1].body.max_tokens, 10_000);
  assert.match(calls[1].body.messages[0].content, /^Ты сметчик/);
});

test('поиск отказался от сайта — убираем его из фильтра и запоминаем; причина не названа — этот запрос без фильтра', async () => {
  fresh();
  const good = (call) => reply(call.names.map((_, i) => ({ n: i + 1, offers: [offer('petrovich.ru', 100), offer('saturn.net', 120)] })));
  script = (call) => (call.sites.includes('lemanapro.ru')
    ? json({ error: { code: 400, message: 'Provider returned error', metadata: { raw: "The following domains are not accessible to our user agent: ['lemanapro.ru']" } } }, 400) : good(call));
  await estimate.priceEstimate({ city: 'Омск', shops: true, items: [item('Клей')] });
  assert.equal(calls.length, 2);
  assert.ok(!calls[1].sites.includes('lemanapro.ru') && calls[1].sites.includes('petrovich.ru'));
  await estimate.priceEstimate({ city: 'Омск', shops: true, items: [item('Затирка')] });
  assert.equal(calls.length, 3); // второй раз на тот же отказ не наступаем
  assert.ok(!calls[2].sites.includes('lemanapro.ru'));

  fresh();
  script = (call) => (call.sites.length ? json({ error: { code: 400, message: 'bad request' } }, 400) : good(call));
  const result = await estimate.priceEstimate({ city: 'Омск', shops: true, items: [item('Клей')] });
  assert.equal(result.items[0].sources.length, 2);
  assert.deepEqual(calls.map((c) => c.sites.length > 0), [true, false]);
  script = good;
  await estimate.priceEstimate({ city: 'Омск', shops: true, items: [item('Затирка')] });
  assert.ok(calls[2].sites.length > 5); // сами сайты не виноваты — фильтр на месте
});

test('предложения: фасовка из названия, один магазин — одна цена, чужая единица и плохие ссылки не проходят', () => {
  const glue = { name: 'Плиточный клей', unit: 'кг', quantity: 118 };
  const row = shops.shopRow(glue, [
    { shop: 'Лемана ПРО', title: 'Ceresit CM 11, 25 кг', url: 'https://krasnodar.lemanapro.ru/p/1', price: '489 ₽', size: 25 },
    { shop: 'Леруа', title: 'Старатели Стандарт 30 кг', url: 'https://spb.lemanapro.ru/p/2', price: 420, size: 30, analog: true },
    { shop: 'Сатурн', title: 'Клей Волма, 25 кг', url: 'https://krd.saturn.net/p/3', price: 450, size: 1 }, // забыли фасовку
    { shop: 'Бауцентр', title: 'Клей, поддон 48 мешков', url: 'https://baucenter.ru/p/4', price: 24_000, size: 1 }, // цена поддона
    { shop: 'Поиск', title: 'Клей', url: 'https://yandex.ru/search/?text=1', price: 400, size: 25 },
    { shop: 'Без цены', title: 'Клей', url: 'https://sdvor.com/p', price: 'по запросу', size: 25 },
    { shop: 'Не ссылка', title: 'Клей', url: 'смотрите на сайте', price: 400, size: 25 },
  ]);
  assert.deepEqual(row.sources.map((s) => [s.shop, s.pagePrice, s.size, s.price]), [['Сатурн', 450, 25, 18], ['Лемана ПРО', 489, 25, 19.56]]);
  assert.equal(row.sources[0].analog, undefined);
  assert.equal(shops.shopRow(glue, [{ shop: 'x', url: 'https://x.ru/', price: 0 }]), null);
  assert.equal(shops.shopRow(glue, undefined), null);

  // Кабель: «100 м» в названии и цена за метр — решают остальные цены, а без них — то, что сказала модель.
  const cable = { name: 'Кабель 3×2,5', unit: 'м', quantity: 45 };
  const metre = shops.shopRow(cable, [offer('lemanapro.ru', 98), offer('petrovich.ru', 104, { title: 'Кабель ВВГнг 3х2,5, 100 м' }), offer('saturn.net', 8900, { title: 'Кабель ВВГнг 3х2,5 бухта 100 м' })]);
  assert.deepEqual(metre.sources.map((s) => [s.shop, s.size, s.price]), [['saturn', 100, 89], ['lemanapro', 1, 98], ['petrovich', 1, 104]]);
  assert.equal(shops.shopRow(cable, [offer('petrovich.ru', 104, { title: 'Кабель, 100 м' })]).sources[0].size, 1);
  assert.equal(shops.shopRow(cable, [offer('petrovich.ru', 8900, { title: 'Кабель, 100 м', size: undefined })]).sources[0].size, 100);
  assert.equal(shops.sizeInTitle('Плитка 600х600 мм, 1,44 м2', 'м'), 0);
  assert.equal(shops.sizeInTitle('Грунтовка Бетоконтакт, 5 л', 'л'), 5);
});

test('какие сайты спрашивать: известные приложению — первыми, магазины города из каталога, мусор не проходит', () => {
  assert.deepEqual(shops.preferredSites(['Ugstroys.ru', 'ozon.ru', 'yandex.ru', 'https://x.ru/', '"; drop', 'a b.ru', 'tesser.ru', 'tesser.ru', 7]), ['ugstroys.ru', 'tesser.ru']);
  assert.equal(shops.preferredSites(Array.from({ length: 30 }, (_, i) => `m${i}.ru`)).length, 8);
  assert.deepEqual(shops.preferredSites('lemanapro.ru'), []);
  fs.writeFileSync(path.join(dir, 'stores.json'), JSON.stringify({ stores: [
    { id: 'tesser', title: 'Тессер', template: 'https://krd.tesser.ru/search/?q={q}', cities: ['Краснодар'] },
    { id: 'off', title: 'Закрыт', template: 'https://closed.ru/?q={q}', disabled: true },
    { id: 'spb', title: 'Питерский', template: 'https://piter.ru/?q={q}', cities: ['Санкт-Петербург'] },
  ] }));
  const sites = shops.sitesFor('Краснодар', ['petrovich.ru', 'ugstroys.ru']).map(([, site]) => site);
  assert.deepEqual(sites.slice(0, 3), ['petrovich.ru', 'ugstroys.ru', 'tesser.ru']);
  assert.ok(!sites.includes('closed.ru') && !sites.includes('piter.ru'));
  assert.equal(new Set(sites).size, sites.length);
  assert.equal(shops.sitesFor('Краснодар', ['petrovich.ru'])[0][0], 'Петрович');
  fs.rmSync(path.join(dir, 'stores.json'));
  assert.equal(shops.sitesFor('Краснодар')[0][1], 'lemanapro.ru');
  assert.equal(shops.shopSite('https://krasnodar.lemanapro.ru/x'), 'lemanapro.ru');
  assert.equal(shops.shopSite('https://market.yandex.ru/product/1'), 'market.yandex.ru');
  assert.equal(shops.shopSite('https://ya.ru/x'), '');
});
