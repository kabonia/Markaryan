import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { freePort } from './with-server.js';

test('aggregate drops outliers and returns quartiles', async () => {
  const { aggregate } = await import('../src/market.js');
  const r = aggregate([7600, 7800, 7900, 8000, 8100, 7700, 1, 95000, 0, -5]);
  assert.equal(r.typical, 7850);
  assert.equal(r.sources, 6);
  assert.equal(r.dropped, 2);
  assert.ok(r.low < r.typical && r.typical < r.high);
});

test('normalizePlace', async () => {
  const { normalizePlace } = await import('../src/market.js');
  assert.equal(normalizePlace('г. Сочи'), 'сочи');
  assert.equal(normalizePlace('Краснодарский край'), 'краснодарский');
  assert.equal(normalizePlace('Орёл'), 'орел');
  assert.equal(normalizePlace('Республика Татарстан'), 'татарстан');
});

test('price book by city / nearby, partners', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'market-'));
  const prices = path.join(dir, 'prices'), data = path.join(dir, 'data');
  fs.mkdirSync(prices);
  fs.writeFileSync(path.join(prices, 'sochi.json'), JSON.stringify({ city: 'Сочи', region: 'Краснодарский край', lat: 43.585, lon: 39.723, updatedAt: '2026-11-19T00:00:00Z', lines: [{ code: 'concrete', materialRate: 7850 }] }));
  const PORT = await freePort();
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(PORT), DATA_DIR: data, MARKET_DIR: prices, PARTNERS_ADMIN_KEY: 'secret-key', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '' }, stdio: 'pipe' });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;

  const byCity = await (await fetch(`${base}/v1/market/price-book?city=${encodeURIComponent('г. Сочи')}`)).json();
  assert.equal(byCity.coverage, 'city');
  const near = await (await fetch(`${base}/v1/market/price-book?city=Адлер&lat=43.43&lon=39.92`)).json();
  assert.equal(near.coverage, 'nearby');
  assert.equal((await fetch(`${base}/v1/market/price-book?city=Мурманск&lat=68.97&lon=33.07`)).status, 404);

  assert.equal((await fetch(`${base}/v1/admin/partners`)).status, 401);
  const bad = await fetch(`${base}/v1/admin/partners`, { method: 'PUT', headers: { 'x-admin-key': 'secret-key' }, body: JSON.stringify({ partners: [{ id: 'p1', name: 'Без города' }] }) });
  assert.equal(bad.status, 400);
  const ok = await fetch(`${base}/v1/admin/partners`, { method: 'PUT', headers: { 'x-admin-key': 'secret-key' }, body: JSON.stringify({ partners: [
    { id: 'beton-sochi', name: 'Бетон-Юг', advertiser: 'ООО «Бетон-Юг»', erid: '2VtzqvXXXXX', cities: ['Сочи'], categories: ['house'], phone: '+7 900 000-00-00', inn: '2300000000' },
    { id: 'krovlya-kuban', name: 'Кровля Кубани', advertiser: 'ИП Петров', erid: '2VtzqwYYYYY', regions: ['Краснодарский край'], categories: ['all'] },
  ] }) });
  assert.equal(ok.status, 200);

  const sochi = await (await fetch(`${base}/v1/partners?city=Сочи&region=Краснодарский край&category=house`)).json();
  assert.deepEqual(sochi.partners.map((p) => p.id), ['beton-sochi']);
  assert.equal(sochi.partners[0].inn, '2300000000'); // the advertiser's ИНН is part of the ad marking
  assert.equal(sochi.partners[0].cities, undefined); // internal fields are not public
  assert.equal(sochi.partners[0].priority, undefined);
  const anapa = await (await fetch(`${base}/v1/partners?city=Анапа&region=${encodeURIComponent('Краснодарский край')}&category=metal`)).json();
  assert.deepEqual(anapa.partners.map((p) => p.id), ['krovlya-kuban']);
  const moscow = await (await fetch(`${base}/v1/partners?city=Москва&region=Москва`)).json();
  assert.equal(moscow.partners.length, 0);

  assert.equal((await fetch(`${base}/v1/partners/beton-sochi/events`, { method: 'POST', body: JSON.stringify({ type: 'click_phone' }) })).status, 200);
  const admin = await (await fetch(`${base}/v1/admin/partners`, { headers: { 'x-admin-key': 'secret-key' } })).json();
  assert.equal(Object.values(admin.stats['beton-sochi'])[0].click_phone, 1);
});

test('partners: ad marking, trades, SMS and Telegram clicks', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'partners-'));
  const market = await import('../src/market.js');
  // A paid placement is advertising: advertiser and erid are required; a free listing (paid: false) needs neither.
  assert.throws(() => market.savePartners([{ id: 'no-erid', name: 'Без erid', cities: ['Сочи'], advertiser: 'ООО «Тест»' }]), /erid/);
  assert.throws(() => market.savePartners([{ id: 'no-advertiser', name: 'Без рекламодателя', cities: ['Сочи'], erid: '2VtzqvAAAAA' }]), /advertiser/);
  assert.throws(() => market.savePartners([{ id: 'bad-paid', name: 'X', cities: ['Сочи'], paid: 'yes' }]), /paid/);
  assert.throws(() => market.savePartners([{ id: 'bad-trades', name: 'X', cities: ['Сочи'], paid: false, trades: 'tiler' }]), /trades/);
  market.savePartners([
    { id: 'plitka', name: 'Плиточник', cities: ['Сочи'], paid: false, trades: ['tiler'], telegram: 'plitka_sochi', phone: '+7 900 000-00-01', priority: 3 },
    { id: 'elektrik', name: 'Электрик', cities: ['Сочи'], advertiser: 'ИП Иванов', erid: '2VtzqvZZZZZ', inn: '230000000001', trades: ['electrician'], rating: 4.9, ratingSource: '2ГИС', priority: 2 },
    { id: 'brigada', name: 'Бригада', cities: ['Сочи'], paid: false, priority: 1 },
  ]);
  const ids = (q) => market.partnersFor({ city: 'Сочи', ...q }).map((p) => p.id).sort();
  assert.deepEqual(ids({}), ['brigada', 'elektrik', 'plitka']);
  assert.deepEqual(ids({ trade: 'tiler' }), ['brigada', 'plitka']); // no trades listed — any trade
  assert.deepEqual(ids({ trade: 'plumber' }), ['brigada']);
  const elektrik = market.partnersFor({ city: 'Сочи', trade: 'electrician' }).find((p) => p.id === 'elektrik');
  assert.equal(elektrik.inn, '230000000001');
  assert.equal(elektrik.erid, '2VtzqvZZZZZ');
  assert.equal(elektrik.ratingSource, '2ГИС');
  assert.deepEqual(elektrik.trades, ['electrician']);
  assert.equal(elektrik.priority, undefined); // internal fields stay private
  const plitka = market.partnersFor({ city: 'Сочи', trade: 'tiler' }).find((p) => p.id === 'plitka');
  assert.equal(plitka.paid, false);
  assert.equal(plitka.telegram, 'plitka_sochi');
  // A list saved before the check (a paid partner without erid) is never shown unmarked.
  fs.writeFileSync(path.join(config.dataDir, 'partners.json'), JSON.stringify([
    { id: 'old-ad', name: 'Старая реклама', cities: ['Сочи'] },
    { id: 'free', name: 'Бесплатный', cities: ['Сочи'], paid: false },
  ]));
  assert.deepEqual(ids({}), ['free']);
  // SMS and Telegram clicks are counted like calls.
  assert.deepEqual(market.recordEvent('free', 'click_sms'), { ok: true });
  assert.deepEqual(market.recordEvent('free', 'click_telegram'), { ok: true });
  const day = Object.values(market.partnerStats().free)[0];
  assert.equal(day.click_sms, 1);
  assert.equal(day.click_telegram, 1);
  assert.throws(() => market.recordEvent('free', 'click_fax'), /Неизвестное событие/);
});

test('build-price-book: median, outliers, duplicates, old offers', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'obs-'));
  const csv = path.join(dir, 'test-city.csv');
  const today = new Date().toISOString().slice(0, 10);
  fs.writeFileSync(csv, [
    '# city=Тестград', '# region=Тестовая область', '# lat=50', '# lon=40',
    'code,kind,price,source,url,date',
    ...[7600, 7700, 7800, 7900, 8000].map((p, i) => `concrete,material,${p},Завод ${i},https://x/${i},${today}`),
    `concrete,material,99000,Фейк,https://x/fake,${today}`,
    `concrete,material,7800,Завод 0,https://x/0,${today}`,
    'concrete,material,5000,Старое,https://x/old,2020-01-01',
    `concrete,labor,1500,Avito Услуги,https://a/1,${today}`,
    `nonsense,material,1,?,,${today}`,
  ].join('\n'));
  const out = path.resolve('market-prices/test-city.json');
  try {
    execFileSync(process.execPath, ['scripts/build-price-book.js', csv]);
    const book = JSON.parse(fs.readFileSync(out, 'utf8'));
    assert.equal(book.lines.length, 1);
    const c = book.lines[0];
    assert.equal(c.materialRate, 7800);
    assert.equal(c.materialSources, 5);
    assert.equal(c.laborRate, 1500);
    assert.equal(c.lowData, true); // one labor offer only
    assert.equal(c.unit, 'м³');
  } finally { fs.rmSync(out, { force: true }); fs.rmSync(dir, { recursive: true, force: true }); }
});

test('error reports are accepted and logged without Telegram', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reports-'));
  const PORT = await freePort();
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, TELEGRAM_BOT_TOKEN: '', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '' }, stdio: 'pipe' });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;
  const ok = await fetch(`${base}/v1/report`, { method: 'POST', body: JSON.stringify({ screen: 'Дизайн по фото', error: 'timeout', appVersion: '1.3 (5)' }) });
  assert.deepEqual(await ok.json(), { ok: true, telegram: false });
  assert.equal((await fetch(`${base}/v1/report`, { method: 'POST', body: '{}' })).status, 400);
  assert.match(fs.readFileSync(path.join(dir, 'reports.log'), 'utf8'), /Дизайн по фото/);
});

test('estimate rows keep sane numbers and real links only', async () => {
  const { sanitize } = await import('../src/estimate.js');
  const row = sanitize({ name: 'Ламинат 33 класс', unit: 'м²', quantity: '18', low: 900, typical: '1 250', high: 800,
    sources: [{ title: 'Лемана', url: 'https://lemanapro.ru/x', price: 1200 }, { title: 'fake', url: 'javascript:alert(1)' }] });
  assert.equal(row.typical, 1250);
  assert.equal(row.high, 1250); // high below typical is raised
  assert.equal(row.quantity, 18);
  assert.equal(row.sources.length, 1);
  assert.equal(sanitize({ name: 'x', typical: 0 }), null);
});

test('estimate searches in batches and keeps the lines of a failed batch without a price', async () => {
  const fs = await import('node:fs'); const os = await import('node:os'); const path = await import('node:path');
  const { config } = await import('../src/config.js');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'est-')); const saved = config.dataDir; config.dataDir = dir;
  const { priceEstimate, setAsk } = await import('../src/estimate.js');
  const calls = [];
  setAsk(async (city, batch) => {
    calls.push(batch.length);
    if (batch.length > 1 && batch[0].name === 'Позиция 6') throw new Error('prose instead of JSON');
    if (batch[0].name === 'Позиция 7') throw new Error('nothing found');
    return batch.map(() => ({ typical: 100, low: 80, high: 150, sources: [] }));
  });
  try {
    const items = Array.from({ length: 12 }, (_, i) => ({ name: `Позиция ${i + 1}`, kind: 'material', unit: 'шт', quantity: 2 }));
    const result = await priceEstimate({ city: 'Сочи', items });
    assert.equal(result.items.length, 12);
    assert.deepEqual(result.items.filter((r) => r.missing).map((r) => r.name), ['Позиция 7']);
    assert.equal(result.items[5].typical, 100);
    assert.deepEqual(calls.sort(), [1, 1, 1, 1, 1, 2, 5, 5]);
  } finally { setAsk(null); config.dataDir = saved; }
});
