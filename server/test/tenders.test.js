// Тендер по точной смете: цены по строкам после отбора строк, один подрядчик — один номер телефона,
// каталог «Проверено замерами» только с согласия, публикация вакансий только владельцем.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';

const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tenders-test-'));
process.env.DATA_DIR = dataDir;
const tenders = await import('../src/tenders.js');
test.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));

const OWNER = 'install-0123456789abcd';
const form = (fields) => {
  const f = new URLSearchParams();
  for (const [k, v] of Object.entries(fields)) for (const one of [].concat(v)) f.append(k, String(one));
  return f;
};

test('строка без объёма отброшена — номера строк и цены совпадают с позицией', () => {
  const created = tenders.create(OWNER, {
    title: 'Ванная', city: 'Сочи',
    lines: [
      { name: 'Плитка пол', unit: 'м²', quantity: 4 },
      { name: '   ', unit: 'шт', quantity: 2 },
      { name: 'Грунтовка', unit: 'м²', quantity: 0 },
      { name: 'Плитка стены', unit: 'м²', quantity: 20, market: 1800 },
    ],
  });
  assert.equal(created.lines, 2);
  assert.equal(created.received, 2);
  const t = tenders.get(OWNER, created.id);
  assert.deepEqual(t.lines.map((l) => l.i), [0, 1]);
  assert.deepEqual(t.lines.map((l) => l.name), ['Плитка пол', 'Плитка стены']);
  // Страница подрядчика — поля цен p0, p1 по номерам строк.
  const page = tenders.page(created.id);
  assert.match(page, /name="p0"/);
  assert.match(page, /name="p1"/);
  assert.doesNotMatch(page, /name="p3"/);
  const result = tenders.bid(created.id, form({ name: 'Бригада Юг', phone: '8 918 123-45-67', p0: '1500', p1: '1700' }), '10.0.0.1');
  assert.equal(result.total, 1500 * 4 + 1700 * 20);
  const bid = tenders.get(OWNER, created.id).bids[0];
  assert.deepEqual(bid.prices, [1500, 1700]);
  assert.equal(bid.phone, '+79181234567');
});

test('больше 80 строк — уходят первые 80 с объёмом, сервер говорит сколько получил', () => {
  const lines = Array.from({ length: 95 }, (_, k) => ({ name: `Работа ${k}`, unit: 'м²', quantity: k === 0 ? 0 : 1 }));
  const created = tenders.create(OWNER, { title: 'Большая смета', lines });
  assert.equal(created.lines, 80);
  assert.equal(created.received, 94);
  const t = tenders.get(OWNER, created.id);
  assert.equal(t.lines[0].name, 'Работа 1');
  assert.equal(t.lines[79].i, 79);
});

test('телефон: 8…, +7…, 9… без кода — один подрядчик; короткий номер не принимается', () => {
  assert.equal(tenders.phoneDigits('918 123-45-67'), '79181234567');
  assert.equal(tenders.phoneDigits('+7 (918) 123-45-67'), '79181234567');
  assert.equal(tenders.phoneDigits('89181234567'), '79181234567');
  const id = tenders.contractorId('9181234567');
  assert.equal(tenders.contractorId('+7 918 123 45 67'), id);
  assert.equal(tenders.contractorId('8-918-123-45-67'), id);
  const created = tenders.create(OWNER, { title: 'Покраска', lines: [{ name: 'Покраска стен', unit: 'м²', quantity: 30 }] });
  assert.throws(() => tenders.bid(created.id, form({ name: 'Иван', phone: '12345', p0: '300' }), '10.0.0.2'), /телефон/i);
  tenders.bid(created.id, form({ name: 'Иван', phone: '918 123-45-67', p0: '300' }), '10.0.0.2');
  tenders.bid(created.id, form({ name: 'Иван', phone: '+7 918 123-45-67', p0: '280' }), '10.0.0.2');
  const bids = tenders.get(OWNER, created.id).bids;
  assert.equal(bids.length, 1, 'тот же номер обновляет предложение, а не добавляет второе');
  assert.equal(bids[0].phone, '+79181234567');
  assert.equal(bids[0].prices[0], 280);
  // Иностранный номер с «+» принимается как есть.
  tenders.bid(created.id, form({ name: 'Алесь', phone: '+375 29 123-45-67', p0: '310' }), '10.0.0.2');
  assert.equal(tenders.get(OWNER, created.id).bids.find((b) => b.name === 'Алесь').phone, '+375291234567');
});

test('каталог «Проверено замерами»: только с галочкой, после приёмки, по городу и специальности; без галочки — уходит', () => {
  const created = tenders.create(OWNER, { title: 'Электрика', city: 'Сочи', lines: [{ name: 'Розетки', unit: 'шт', quantity: 10 }] });
  const page = tenders.page(created.id);
  assert.match(page, /name="listed"/);
  assert.match(page, /Показывать моё имя, телефон и рейтинг по замерам/);
  assert.match(page, /value="electrician"/);
  tenders.bid(created.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '500', listed: '1', trade: ['electrician', 'plumber', 'hacker'] }), '10.0.0.3');
  tenders.bid(created.id, form({ name: 'Пётр', phone: '+7 900 444-55-66', p0: '450' }), '10.0.0.3');
  // До приёмки каталог пуст: рейтинга по замерам ещё нет.
  assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors, []);
  const t = tenders.get(OWNER, created.id);
  const sergey = t.bids.find((b) => b.name === 'Сергей');
  assert.deepEqual(sergey.trades, ['electrician', 'plumber']);
  tenders.choose(OWNER, created.id, sergey.id);
  tenders.review(OWNER, created.id, { checks: 10, ok: 9, defects: 1 });
  // Одна приёмка (один заказчик) — ещё не каталог: чужой номер в предложении или свои тендеры туда не приводят.
  assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors, []);
  // Второй тендер того же заказчика рейтинг не удваивает.
  const again = tenders.create(OWNER, { title: 'Ещё розетки', city: 'Сочи', lines: [{ name: 'Розетки', unit: 'шт', quantity: 4 }] });
  tenders.bid(again.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '500', listed: '1', trade: ['electrician'] }), '10.0.0.3');
  tenders.choose(OWNER, again.id, tenders.get(OWNER, again.id).bids[0].id);
  tenders.review(OWNER, again.id, { checks: 10, ok: 10, defects: 0 });
  assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors, []);
  // Приёмка у другого заказчика — подрядчик в каталоге.
  const OTHER = 'tender-owner-second-0001';
  const second = tenders.create(OTHER, { title: 'Щиток', city: 'Сочи', lines: [{ name: 'Щиток', unit: 'шт', quantity: 1 }] });
  tenders.bid(second.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '5000', listed: '1', trade: ['electrician', 'plumber'] }), '10.0.0.5');
  tenders.choose(OTHER, second.id, tenders.get(OTHER, second.id).bids[0].id);
  tenders.review(OTHER, second.id, { checks: 10, ok: 8, defects: 2 });
  const list = tenders.directory({ city: 'г. Сочи', trade: 'electrician' }).contractors;
  assert.equal(list.length, 1);
  assert.equal(list[0].name, 'Сергей');
  assert.equal(list[0].phone, '+79001112233');
  assert.equal(list[0].rating.checks, 20);
  assert.equal(list[0].rating.objects, 2);
  assert.ok(Math.abs(list[0].rating.share - 0.9) < 1e-9);
  assert.match(tenders.contractorPage(list[0].id), /В каталоге «Проверено замерами»/);
  assert.equal(tenders.directory({ city: 'Сочи', trade: 'tiler' }).contractors.length, 0);
  assert.equal(tenders.directory({ city: 'Краснодар' }).contractors.length, 0);
  // Пётр не давал согласия — его нет, даже с приёмкой.
  assert.ok(!tenders.directory({ city: 'Сочи' }).contractors.some((c) => c.name === 'Пётр'));
  // Новое предложение без галочки — подрядчик уходит из каталога.
  const other = tenders.create(OWNER, { title: 'Ещё', city: 'Сочи', lines: [{ name: 'Свет', unit: 'шт', quantity: 2 }] });
  tenders.bid(other.id, form({ name: 'Сергей', phone: '89001112233', p0: '600' }), '10.0.0.4');
  assert.equal(tenders.directory({ city: 'Сочи' }).contractors.length, 0);
});

test('сервер: каталог по ключу установки, публикация вакансий только владельцу, шаблоны магазинов', async (t) => {
  const PORT = 18_871;
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'tenders-srv-'));
  const prices = fs.mkdtempSync(path.join(os.tmpdir(), 'tenders-prices-'));
  fs.writeFileSync(path.join(prices, 'stores.json'), JSON.stringify({ stores: [
    { id: 'baucenter', title: 'Бауцентр', template: 'https://baucenter.ru/search/?query={q}', cities: ['Краснодар', 'Сочи'] },
    { id: 'maxidom', title: 'Максидом', template: 'https://www.maxidom.ru/search/?q={q}', cities: ['Санкт-Петербург'] },
    { id: 'bad', title: 'Без плейсхолдера', template: 'https://example.ru/search' },
    { id: 'insecure', title: 'HTTP', template: 'http://example.ru/?q={q}' },
    { id: 'petrovich', disabled: true },
  ] }));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(PORT), DATA_DIR: data, MARKET_DIR: prices,
    APP_TOKEN: 'app-token-1234567890', HH_ADMIN_KEY: 'admin-key-123', VACANCY_PUBLISH: '', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '' }, stdio: 'pipe' });
  t.after(() => { child.kill(); fs.rmSync(data, { recursive: true, force: true }); fs.rmSync(prices, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;
  const H = { 'X-Install-ID': 'install-0123456789abcd', 'X-App-Token': 'app-token-1234567890', 'Content-Type': 'application/json' };

  assert.equal((await fetch(`${base}/v1/contractors?city=Сочи`)).status, 401);
  const dir = await fetch(`${base}/v1/contractors?city=${encodeURIComponent('Сочи')}&trade=tiler`, { headers: H });
  assert.equal(dir.status, 200);
  assert.deepEqual((await dir.json()).contractors, []);

  // Приложение с токеном не публикует вакансии с аккаунта владельца; владелец — с ключом.
  const body = JSON.stringify({ orderId: 'o-1', category: 'Ремонт', city: 'Сочи', details: 'Плитка', budget: '1' });
  assert.equal((await fetch(`${base}/v1/hh/vacancies`, { method: 'POST', headers: H, body })).status, 403);
  assert.equal((await fetch(`${base}/v1/avito/vacancies`, { method: 'POST', headers: H, body })).status, 403);
  const owner = await fetch(`${base}/v1/hh/vacancies`, { method: 'POST', headers: { ...H, 'X-Admin-Key': 'admin-key-123' }, body });
  assert.notEqual(owner.status, 403, 'с ключом владельца проходит дальше (hh здесь не настроен)');

  const sochi = await (await fetch(`${base}/v1/market/stores?city=${encodeURIComponent('Сочи')}`)).json();
  assert.deepEqual(sochi.stores.map((s) => s.id), ['baucenter', 'petrovich']);
  assert.equal(sochi.stores[0].domain, 'baucenter.ru');
  assert.equal(sochi.stores[1].disabled, true);
  const spb = await (await fetch(`${base}/v1/market/stores?city=${encodeURIComponent('Санкт-Петербург')}`)).json();
  assert.deepEqual(spb.stores.map((s) => s.id), ['maxidom', 'petrovich']);
});
