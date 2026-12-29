// Тендер по точной смете: цены по строкам после отбора строк, один подрядчик — один номер телефона,
// каталог «Проверено замерами» только с согласия, публикация вакансий только владельцем.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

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

/** Короткий, но целый JPEG; с `place` — с блоком EXIF, где бывает место съёмки. */
function jpeg({ place = false } = {}) {
  const block = (marker, body) => { const head = Buffer.from([0xff, marker, 0, 0]); head.writeUInt16BE(body.length + 2, 2); return Buffer.concat([head, body]); };
  const frame = Buffer.from([8, 0x04, 0xb0, 0x06, 0x40, 1, 1, 0x11, 0]);
  return Buffer.concat([Buffer.from([0xff, 0xd8]), ...(place ? [block(0xe1, Buffer.from('Exif\0\0место съёмки'))] : []), block(0xc0, frame), block(0xda, Buffer.from([1, 1, 0, 0, 63, 0])), Buffer.alloc(400, 0x5a), Buffer.from([0xff, 0xd9])]);
}

test('план и фото к запросу: по номерам, без места съёмки, только свои и пока запрос открыт', () => {
  const { id } = tenders.create(OWNER, { title: 'Ванная', lines: [{ name: 'Плитка', unit: 'м²', quantity: 4 }] });
  assert.equal(tenders.get(OWNER, id).pictures, 0);
  assert.doesNotMatch(tenders.page(id), /План и фото/);
  assert.equal(tenders.addPicture(OWNER, id, 1, jpeg({ place: true })).pictures, 1);
  assert.equal(tenders.addPicture(OWNER, id, 1, jpeg()).pictures, 1); // повтор после обрыва — та же картинка
  assert.equal(tenders.addPicture(OWNER, id, 3, jpeg({ place: true })).pictures, 2);
  assert.equal(tenders.get(OWNER, id).pictures, 2);
  assert.ok(!tenders.picture(id, 3).includes('Exif'));
  const page = tenders.page(id);
  assert.match(page, /План и фото/);
  assert.match(page, new RegExp(`/t/${id}/p/3`));
  assert.throws(() => tenders.addPicture('install-stranger-0123456', id, 2, jpeg()), (e) => e.status === 404);
  assert.throws(() => tenders.addPicture(OWNER, id, 7, jpeg()), (e) => e.status === 400);
  assert.throws(() => tenders.addPicture(OWNER, id, 2, Buffer.from('не картинка')), (e) => e.status === 400);
  assert.throws(() => tenders.addPicture(OWNER, id, 2, Buffer.concat([jpeg(), Buffer.alloc(1_500_000)])), (e) => e.status === 400);
  assert.throws(() => tenders.picture(id, 2), (e) => e.status === 404);
  const files = path.join(dataDir, 'tenders', 'pictures', id);
  assert.ok(fs.existsSync(files));
  tenders.close(OWNER, id);
  assert.ok(!fs.existsSync(files));
  assert.equal(tenders.get(OWNER, id).pictures, 0);
  assert.throws(() => tenders.picture(id, 1), (e) => e.status === 410);
  assert.throws(() => tenders.addPicture(OWNER, id, 1, jpeg()), (e) => e.status === 409);
  // Удалили запрос — картинок тоже нет; папка с ними списку запросов не мешает.
  const other = tenders.create(OWNER, { title: 'Кухня', lines: [{ name: 'Пол', unit: 'м²', quantity: 9 }] }).id;
  tenders.addPicture(OWNER, other, 1, jpeg());
  tenders.remove(OWNER, other);
  assert.ok(!fs.existsSync(path.join(dataDir, 'tenders', 'pictures', other)));
  assert.ok(tenders.list(OWNER).tenders.every((t) => t.id !== other));
});

test('строка без объёма отброшена — номера строк и цены совпадают с позицией', async () => {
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
  const result = await tenders.bid(created.id, form({ name: 'Бригада Юг', phone: '8 918 123-45-67', p0: '1500', p1: '1700' }), '10.0.0.1');
  assert.equal(result.total, 1500 * 4 + 1700 * 20);
  const bid = tenders.get(OWNER, created.id).bids[0];
  assert.deepEqual(bid.prices, [1500, 1700]);
  assert.equal(bid.phone, '+79181234567');
});

test('объект запроса виден владельцу — в списке и отдельно; мастеру на странице не показывается', () => {
  const object = '3F2504E0-4F89-41D3-9A0C-0305E82C3301', lines = [{ name: 'Стяжка', unit: 'м²', quantity: 10 }];
  const { id } = tenders.create(OWNER, { title: 'Полы', lines }, { object });
  assert.equal(tenders.get(OWNER, id).object, object);
  assert.equal(tenders.list(OWNER).tenders.find((t) => t.id === id).object, object);
  assert.ok(!tenders.page(id).includes(object));
  const loose = tenders.create(OWNER, { title: 'Полы', lines });
  assert.equal(tenders.get(OWNER, loose.id).object, null);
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

test('телефон: 8…, +7…, 9… без кода — один подрядчик; короткий номер не принимается', async () => {
  assert.equal(tenders.phoneDigits('918 123-45-67'), '79181234567');
  assert.equal(tenders.phoneDigits('+7 (918) 123-45-67'), '79181234567');
  assert.equal(tenders.phoneDigits('89181234567'), '79181234567');
  const id = tenders.contractorId('9181234567');
  assert.equal(tenders.contractorId('+7 918 123 45 67'), id);
  assert.equal(tenders.contractorId('8-918-123-45-67'), id);
  const created = tenders.create(OWNER, { title: 'Покраска', lines: [{ name: 'Покраска стен', unit: 'м²', quantity: 30 }] });
  await assert.rejects(() => tenders.bid(created.id, form({ name: 'Иван', phone: '12345', p0: '300' }), '10.0.0.2'), /телефон/i);
  const { key } = await tenders.bid(created.id, form({ name: 'Иван', phone: '918 123-45-67', p0: '300' }), '10.0.0.2');
  await tenders.bid(created.id, form({ name: 'Иван', phone: '+7 918 123-45-67', p0: '280', key }), '10.0.0.2');
  const bids = tenders.get(OWNER, created.id).bids;
  assert.equal(bids.length, 1, 'тот же мастер обновляет предложение, а не добавляет второе');
  assert.equal(bids[0].phone, '+79181234567');
  assert.equal(bids[0].prices[0], 280);
  // Иностранный номер с «+» принимается как есть.
  await tenders.bid(created.id, form({ name: 'Алесь', phone: '+375 29 123-45-67', p0: '310' }), '10.0.0.2');
  assert.equal(tenders.get(OWNER, created.id).bids.find((b) => b.name === 'Алесь').phone, '+375291234567');
});

test('каталог «Проверено замерами»: галочка + код на номер; приёмки у двух заказчиков, пересчитанные сервером; чужой номер ничего не меняет', async () => {
  process.env.SMS_PROVIDER = 'log';
  process.env.TENDER_REVIEW_DAYS = '0';
  const phoneVerify = await import('../src/phone-verify.js');
  phoneVerify.reset();
  const codes = [];
  const log = console.log;
  console.log = (line, ...rest) => { const m = /^\[sms\] код для \+\d+: (\d{6})$/.exec(String(line)); if (m) codes.push(m[1]); else log(line, ...rest); };
  const items = (ok, bad) => [...Array(ok).fill({ kind: 'flatness_wall_tile', deviationMm: 2, toleranceMm: 3 }), ...Array(bad).fill({ kind: 'flatness_wall_tile', deviationMm: 6, toleranceMm: 3 })];
  try {
    const created = tenders.create(OWNER, { title: 'Электрика', city: 'Сочи', lines: [{ name: 'Розетки', unit: 'шт', quantity: 10 }] });
    const page = tenders.page(created.id);
    assert.match(page, /name="listed"/);
    assert.match(page, /value="electrician"/);
    assert.match(page, /name="free"/);
    const first = await tenders.bid(created.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '500', listed: '1', free: '2099-01-12', from: '1 400 ₽', per: 'точка', trade: ['electrician', 'plumber', 'hacker'] }), '10.0.0.3');
    assert.ok(first.verify?.id, 'галочка — код на номер');
    assert.match(tenders.thanks(created.id, first), /Код из SMS/);
    await tenders.bid(created.id, form({ name: 'Пётр', phone: '+7 900 444-55-66', p0: '450' }), '10.0.0.3');
    // Неверный код — нет; верный — запись с отметкой согласия.
    assert.throws(() => tenders.confirmListing(form({ request: first.verify.id, code: '000000' === codes[0] ? '111111' : '000000' })), /Неверный код/);
    const done = tenders.confirmListing(form({ request: first.verify.id, code: codes.shift() }));
    assert.equal(done.action, 'list');
    const sergey = tenders.get(OWNER, created.id).bids.find((b) => b.name === 'Сергей');
    assert.deepEqual(sergey.trades, ['electrician', 'plumber']);
    tenders.choose(OWNER, created.id, sergey.id);
    tenders.review(OWNER, created.id, { items: items(9, 1) });
    // Одна приёмка (один заказчик) — ещё не каталог.
    assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors, []);
    // Приёмка у другого заказчика, но только числами (без списка проверок) — сервер её не пересчитал: не каталог.
    const OTHER = 'tender-owner-second-0001';
    const second = tenders.create(OTHER, { title: 'Щиток', city: 'Сочи', lines: [{ name: 'Щиток', unit: 'шт', quantity: 1 }] });
    await tenders.bid(second.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '5000', listed: '1', free: '2099-01-12', from: '1400', per: 'точка', trade: ['electrician', 'plumber'] }), '10.0.0.5');
    tenders.choose(OTHER, second.id, tenders.get(OTHER, second.id).bids[0].id);
    tenders.review(OTHER, second.id, { checks: 10, ok: 10, defects: 0 });
    assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors, []);
    // Тот же заказчик присылает список проверок — теперь каталог; «в норме» сервер считает сам (присланный ok не нужен).
    tenders.review(OTHER, second.id, { items: items(8, 2), ok: 10 });
    const list = tenders.directory({ city: 'г. Сочи', trade: 'electrician' }).contractors;
    assert.equal(list.length, 1);
    assert.equal(list[0].name, 'Сергей');
    assert.equal(list[0].phone, '+79001112233');
    assert.deepEqual([list[0].freeFrom, list[0].priceFrom, list[0].priceUnit], ['2099-01-12', 1400, 'точка']);
    assert.equal(list[0].rating.checks, 20);
    assert.ok(Math.abs(list[0].rating.share - 0.85) < 1e-9);
    // «Его работы»: было и стало показывает заказчик, который работу принял, и только со своего согласия.
    const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xdb, 0, 67]), Buffer.alloc(65, 1), Buffer.from([0xff, 0xc0, 0, 11, 8, 0, 100, 0, 100, 1, 1, 0x11, 0, 0xff, 0xda, 0, 8, 1, 1, 0, 0, 63, 0]), Buffer.alloc(300, 0x5a), Buffer.from([0xff, 0xd9])]);
    assert.deepEqual(list[0].works, []);
    assert.throws(() => tenders.addWorkPhoto(OTHER, second.id, 'before', jpeg), /согласием/);
    tenders.review(OTHER, second.id, { items: items(8, 2), work: { title: 'Щиток' } });
    assert.deepEqual(tenders.directory({ city: 'Сочи' }).contractors[0].works, [], 'без согласия на показ — нет');
    tenders.review(OTHER, second.id, { items: items(8, 2), publish: true, work: { title: 'Щиток и проводка', days: 6, price: 48000 } });
    assert.throws(() => tenders.addWorkPhoto(OWNER, second.id, 'before', jpeg), /не найден/, 'чужой заказчик фото не добавит');
    assert.throws(() => tenders.addWorkPhoto(OTHER, second.id, 'before', Buffer.from('не фото')), /JPEG/);
    assert.deepEqual(tenders.addWorkPhoto(OTHER, second.id, 'before', jpeg), { ok: true });
    tenders.addWorkPhoto(OTHER, second.id, 'after', jpeg);
    const [work] = tenders.directory({ city: 'Сочи' }).contractors[0].works;
    assert.deepEqual([work.title, work.days, work.price, work.checks, work.ok], ['Щиток и проводка', 6, 48000, 10, 8]);
    const cid = list[0].id;
    assert.ok(work.before.endsWith(`/c/${cid}/w/${second.id}-before.jpg`) && tenders.workPhoto(cid, `${second.id}-after.jpg`).length > 100);
    assert.equal(tenders.workPhoto(cid, '../../contractors.json'), null);
    assert.match(tenders.contractorPage(cid), /Щиток и проводка/);
    // Заказчик передумал — работы и фото больше нет.
    tenders.review(OTHER, second.id, { items: items(8, 2) });
    assert.equal(tenders.workPhoto(cid, `${second.id}-after.jpg`), null);
    // Галочка ещё раз, а «свободен с…» и «цена от» не тронуты — они остаются, код не просим.
    const again = tenders.create(OTHER, { title: 'Свет', city: 'Сочи', lines: [{ name: 'Свет', unit: 'шт', quantity: 1 }] });
    assert.equal((await tenders.bid(again.id, form({ name: 'Сергей', phone: '+7 900 111-22-33', p0: '5', listed: '1', trade: ['electrician', 'plumber'] }), '10.0.0.6')).verify, null);
    assert.deepEqual([tenders.directory({ city: 'Сочи' }).contractors[0].freeFrom, tenders.directory({ city: 'Сочи' }).contractors[0].priceFrom], ['2099-01-12', 1400]);
    // Отзыв не переименовывает подрядчика; предложение с другим именем без кода — тоже.
    const third = tenders.create(OWNER, { title: 'Ещё', city: 'Сочи', lines: [{ name: 'Свет', unit: 'шт', quantity: 2 }] });
    await tenders.bid(third.id, form({ name: 'Мошенник', phone: '89001112233', p0: '600', listed: '1', trade: ['electrician'] }), '10.0.0.9');
    tenders.choose(OWNER, third.id, tenders.get(OWNER, third.id).bids[0].id);
    tenders.review(OWNER, third.id, { items: items(3, 0) });
    assert.equal(tenders.directory({ city: 'Сочи' }).contractors[0].name, 'Сергей');
    // Предложение с этим номером без галочки каталог не трогает (раньше — удаляло конкурента).
    const fourth = tenders.create(OTHER, { title: 'X', city: 'Сочи', lines: [{ name: 'Свет', unit: 'шт', quantity: 1 }] });
    await tenders.bid(fourth.id, form({ name: 'Кто-то', phone: '89001112233', p0: '1' }), '10.0.0.10');
    assert.equal(tenders.directory({ city: 'Сочи' }).contractors.length, 1);
    // Пётр не давал согласия — его нет.
    assert.ok(!tenders.directory({ city: 'Сочи' }).contractors.some((c) => c.name === 'Пётр'));
    // Убрать себя — только по коду на номер записи.
    await assert.rejects(() => tenders.requestUnlist(list[0].id, form({ phone: '+7 900 444-55-66' }), '10.0.0.11'), /не совпадает/);
    const un = await tenders.requestUnlist(list[0].id, form({ phone: '+7 900 111-22-33' }), '10.0.0.11');
    codes.length = 0; // коды отправок «Мошенника» не нужны
    // Лимит: 3 кода на номер в сутки — третий (после записи и «Мошенника») уже был; новый — 429.
    await assert.rejects(() => tenders.requestUnlist(list[0].id, form({ phone: '+7 900 111-22-33' }), '10.0.0.12'), /Слишком много/);
    assert.ok(un.id);
  } finally {
    console.log = log;
    delete process.env.SMS_PROVIDER;
    delete process.env.TENDER_REVIEW_DAYS;
  }
});

test('«Его работы»: двенадцать последних, ушедшая — вместе с фото; удалили запрос или аккаунт — фото дома нет нигде', async (t) => {
  process.env.TENDER_REVIEW_DAYS = '0';
  t.after(() => { delete process.env.TENDER_REVIEW_DAYS; });
  const who = (n) => `works-owner-${String(n).padStart(8, '0')}`, items = Array(5).fill({ kind: 'flatness_wall_tile', deviationMm: 2, toleranceMm: 3 });
  const accept = async (n, more = { publish: true, work: { title: `Работа ${n}`, days: n } }) => {
    const { id } = tenders.create(who(n), { title: 'Т', city: 'Тверь', lines: [{ name: 'Плитка', unit: 'м²', quantity: 1 }] });
    await tenders.bid(id, form({ name: 'Глеб', phone: '+7 900 777-00-11', p0: '5' }), `10.1.0.${n}`);
    tenders.choose(who(n), id, tenders.get(who(n), id).bids[0].id);
    tenders.review(who(n), id, { items, ...more });
    if (more.work) for (const side of ['before', 'after']) tenders.addWorkPhoto(who(n), id, side, jpeg());
    return id;
  };
  const cid = tenders.contractorId('+79007770011'), folder = path.join(dataDir, 'contractor-works', cid);
  const works = () => JSON.parse(fs.readFileSync(path.join(dataDir, 'contractors.json'), 'utf8'))[cid].works.length;
  const ids = [];
  for (let n = 1; n <= 13; n += 1) ids.push(await accept(n));
  assert.deepEqual([works(), fs.readdirSync(folder).length], [12, 24]);
  assert.ok(!fs.existsSync(path.join(folder, `${ids[0]}-before.jpg`)));
  await accept(14, {});
  assert.equal(works(), 12, 'приёмка без показа список не укорачивает');
  tenders.remove(who(13), ids[12]);
  assert.ok(!fs.existsSync(path.join(folder, `${ids[12]}-after.jpg`)));
  tenders.forgetInstall(who(12));
  assert.deepEqual([works(), fs.readdirSync(folder).length], [10, 20]);
  fs.writeFileSync(path.join(folder, `${ids[0]}-before.jpg`), jpeg());
  tenders.cleanup();
  assert.equal(fs.readdirSync(folder).length, 20);
  // Срок — со склонением.
  const file = path.join(dataDir, 'contractors.json'), all = JSON.parse(fs.readFileSync(file, 'utf8'));
  all[cid].listed = { name: 'Глеб', city: 'Тверь', phone: '+79007770011', verified: true, at: new Date().toISOString() };
  fs.writeFileSync(file, JSON.stringify(all));
  assert.match(tenders.contractorPage(cid), /11 дней/);
  assert.match(tenders.contractorPage(cid, 'en'), /2 days/);
});

test('запросов слишком много — уходят давние без ответа; картинок — тоже, сначала там, где мастер выбран', async (t) => {
  t.after(() => { delete process.env.TENDERS_MAX; delete process.env.TENDER_PICTURES_CAP_MB; });
  const who = 'room-owner-0000000001', lines = [{ name: 'Пол', unit: 'м²', quantity: 1 }];
  const [old, fresh] = ['Давний', 'Свежий'].map((title) => tenders.create(who, { title, lines }).id);
  const file = path.join(dataDir, 'tenders', `${old}.json`), aged = { ...JSON.parse(fs.readFileSync(file, 'utf8')), createdAt: new Date(Date.now() - 100 * 86_400_000).toISOString() };
  fs.writeFileSync(file, JSON.stringify(aged));
  tenders.addPicture(who, old, 1, jpeg()); // запись перечитана — указатель знает и давний день
  tenders.addPicture(who, fresh, 1, jpeg());
  process.env.TENDER_PICTURES_CAP_MB = String(jpeg().length / 1024 / 1024 * 1.5);
  tenders.capPictures();
  assert.deepEqual([old, fresh].map((id) => tenders.get(who, id).pictures), [0, 1]);
  process.env.TENDERS_MAX = String(fs.readdirSync(path.join(dataDir, 'tenders')).filter((name) => name.endsWith('.json')).length);
  const next = tenders.create(who, { title: 'Новый', lines }).id;
  assert.deepEqual([old, fresh, next].map((id) => fs.existsSync(path.join(dataDir, 'tenders', `${id}.json`))), [false, true, true]);
  process.env.TENDERS_MAX = '1';
  assert.throws(() => tenders.create(who, { title: 'Лишний', lines }), (e) => e.status === 503);
});

test('приёмка — не раньше TENDER_REVIEW_DAYS после выбора; без поставщика SMS запись в каталог не публикуется', async () => {
  const created = tenders.create(OWNER, { title: 'Плитка', city: 'Тула', lines: [{ name: 'Плитка', unit: 'м²', quantity: 5 }] });
  const res = await tenders.bid(created.id, form({ name: 'Анна', phone: '+7 901 000-00-01', p0: '900', listed: '1' }), '10.0.1.1');
  assert.equal(res.verify.asked, true, 'кода отправить нечем — заявка ждёт звонка менеджера');
  assert.deepEqual(tenders.directory({ city: 'Тула' }).contractors, []);
  tenders.choose(OWNER, created.id, tenders.get(OWNER, created.id).bids[0].id);
  assert.throws(() => tenders.review(OWNER, created.id, { checks: 5, ok: 5 }), /через 7 дн/);
  assert.doesNotThrow(() => tenders.review(OWNER, created.id, { checks: 5, ok: 5 }, Date.now() + 8 * 86_400_000));
  // Лимиты списка проверок: до 200 пунктов, вид — до 40 символов.
  const later = Date.now() + 8 * 86_400_000;
  const item = { kind: 'flatness_wall_tile', deviationMm: 1, toleranceMm: 2 };
  assert.throws(() => tenders.review(OWNER, created.id, { items: Array(201).fill(item) }, later), /Не больше 200/);
  assert.throws(() => tenders.review(OWNER, created.id, { items: [...Array(3).fill(item), { ...item, kind: 'x'.repeat(41) }] }, later), /длинный вид/);
  assert.doesNotThrow(() => tenders.review(OWNER, created.id, { items: Array(200).fill(item) }, later));
  assert.ok(JSON.stringify({ items: Array(200).fill({ ...item, kind: 'flatness_floor_laminate', deviationMm: -12.5, toleranceMm: 10 }) }).length < 16 * 1024);

  // Допуск — min(присланный, потолок вида); на метр — по длине проверки; неизвестный вид и вид «на метр» без длины не считаются.
  const r = (items) => { tenders.review(OWNER, created.id, { items, publish: true }, later); return tenders.contractorPage(tenders.get(OWNER, created.id).bids[0].contractorId); };
  const page = r([
    { kind: 'flatness_floor_laminate', deviationMm: 3, toleranceMm: 10 }, // потолок 2 → не в норме
    { kind: 'flatness_floor_tile', deviationMm: -3.5, toleranceMm: 10 }, // потолок 4, по модулю → в норме
    { kind: 'vertical_wall', deviationMm: 2.5, toleranceMm: 9, lengthM: 2.7 }, // 1 мм/м × 2,7 → в норме
    { kind: 'vertical_wall', deviationMm: 1, toleranceMm: 9 }, // без длины — не считается
    { kind: 'made_up', deviationMm: 0, toleranceMm: 9 }, // неизвестный вид — не считается
    { kind: 'defect' },
  ]);
  assert.match(page, /2 из 4 в норме/);
  const view = tenders.get(OWNER, created.id);
  assert.ok(view.chosenAt);
  assert.equal(Date.parse(view.reviewFrom) - Date.parse(view.chosenAt), 7 * 86_400_000);
});

test('сервер: каталог по ключу установки, публикация вакансий только владельцу, шаблоны магазинов', async (t) => {
  const PORT = await freePort();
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
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(data, { recursive: true, force: true }); fs.rmSync(prices, { recursive: true, force: true }); });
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
