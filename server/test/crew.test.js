// «Ссылка мастеру»: хозяин создаёт ссылку, мастер отвечает из браузера, приложение забирает ответы ровно один раз.
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { freePort, until } from './with-server.js';

const { config } = await import('../src/config.js');
const made = [];
/** Свежая папка данных: проверки не мешают друг другу. */
function fresh() { made.push(config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'crew-'))); crew.reset(); }
test.after(() => made.forEach((dir) => fs.rmSync(dir, { recursive: true, force: true })));
process.env.PUBLIC_URL = 'https://ai.example.ru/';
const crew = await import('../src/crew.js');
const { cleanJpeg } = await import('../src/crew/jpeg.js');
const { TEXTS, days, language, browserLanguage } = await import('../src/crew/texts.js');
const { page, headers } = await import('../src/crew/page.js');

const DAY = 86_400_000;
const OWNER = 'INSTALL-CREW-OWNER-0001', STRANGER = 'INSTALL-CREW-OTHER-0002';
const uuid = () => crypto.randomUUID();
const segment = (marker, body) => { const head = Buffer.from([0xff, marker, 0, 0]); head.writeUInt16BE(body.length + 2, 2); return Buffer.concat([head, body]); };
/** JPEG, целый по строению (точки — шум): размеры, EXIF с местом съёмки, комментарий и хвост после конца. */
function jpeg({ w = 1600, h = 1200, bytes = 3000, exif = false, tail = '', end = true, scans = 1 } = {}) {
  const frame = Buffer.from([8, h >> 8, h & 255, w >> 8, w & 255, 1, 1, 0x11, 0]);
  const noise = Buffer.alloc(bytes, 0x5a); noise[10] = 0xff; noise[11] = 0x00; noise[20] = 0xff; noise[21] = 0xd3;
  return Buffer.concat([
    Buffer.from([0xff, 0xd8]), segment(0xe0, Buffer.from('JFIF\0\x01\x01\0\0\x01\0\x01\0\0', 'latin1')),
    ...(exif ? [segment(0xe1, Buffer.from('Exif\0\0GPS 55.7558 37.6173', 'latin1')), segment(0xfe, Buffer.from('<script>alert(1)</script>'))] : []),
    segment(0xdb, Buffer.alloc(65, 1)), segment(0xc0, frame),
    ...Array.from({ length: scans }, () => Buffer.concat([segment(0xda, Buffer.from([1, 1, 0, 0, 63, 0])), noise])),
    ...(end ? [Buffer.from([0xff, 0xd9])] : []), Buffer.from(tail),
  ]);
}
const tile = uuid(), paint = uuid(), grout = uuid(), before = uuid();
const content = (more = {}) => ({
  object: 'object-1', master: 'master-1', title: 'Квартира на Лесной', name: 'Иван', lang: 'ru',
  jobs: [{ id: tile, title: 'Плитка', place: 'Санузел', from: '2026-12-22', to: '2026-12-26' }, { id: paint, kind: 'task', title: 'Покрасить стены', to: '2026-12-28' }],
  fixes: [{ id: grout, number: 3, title: 'Нет затирки', room: 'Санузел', place: 'пол у ванны', detail: 'Шов 3 мм', due: '2026-12-25', photo: before }],
  rooms: [{ name: 'Санузел', line: 'пол 4,2 м², потолок 2,7 м' }], materials: ['Затирка: 2 кг'], ...more,
});
/** Запрос к странице без сети: тот же код, что за HTTP. */
async function web(method, at, { body = null, type = 'application/json', headers: extra = {}, ip = '10.0.0.1' } = {}) {
  const out = { status: 0, headers: {}, body: Buffer.alloc(0) };
  const data = body === null ? Buffer.alloc(0) : Buffer.isBuffer(body) ? body : Buffer.from(JSON.stringify(body));
  const req = { method, headers: { 'content-type': type, 'content-length': String(data.length), ...extra } };
  const res = { writeHead(status, head) { out.status = status; out.headers = head; }, end(chunk) { if (chunk) out.body = Buffer.from(chunk); } };
  const tools = { ip, readBody: async () => JSON.parse(data.toString() || '{}'), readRaw: async () => data };
  try { assert.equal(await crew.route(req, res, new URL(at, 'http://local'), tools), true); } catch (error) {
    if (!error.status) throw error;
    return { status: error.status, code: error.code, error: error.message };
  }
  const text = out.body.toString();
  return { status: out.status, headers: out.headers, bytes: out.body, text, json: /json/.test(out.headers['Content-Type'] || '') ? JSON.parse(text) : null };
}
const post = (id, what, body) => web('POST', `/b/${id}/${what}`, { body });
const upload = (id, name, data = jpeg()) => web('POST', `/b/${id}/p/${name}`, { body: data, type: 'image/jpeg' });
const stateIn = (html) => JSON.parse(/<script type="application\/json" id="state">(.*?)<\/script>/s.exec(html)[1]);

test('ссылка мастеру: создать, показать только своё, забрать ответы по номерам', async () => {
  fresh();
  const start = crew.create(OWNER, { ...content(), secret: '120 000 ₽', jobs: [...content().jobs, { id: uuid(), title: '' }] });
  assert.match(start.link.url, /^https:\/\/ai\.example\.ru\/b\/[A-Za-z0-9]{22}$/);
  const id = start.link.id;
  assert.ok(!/[0O1lI_-]/.test(id), 'в ключе нет похожих знаков и дефисов');
  assert.deepEqual(start.need, [before], 'фото «было» приложение дошлёт');
  assert.equal(start.link.openedAt, null);
  // Повтор запроса (ответ потерялся) второй ссылки не заводит.
  assert.equal(crew.create(OWNER, content()).link.id, id);
  assert.equal(crew.all(OWNER).links.length, 1);
  assert.notEqual(crew.create(OWNER, content({ master: 'master-2', name: 'Пётр' })).link.id, id);

  // Картинки — только те, что стоят в содержимом, и только JPEG.
  assert.throws(() => crew.addPicture(OWNER, id, uuid(), jpeg()), (e) => e.status === 409);
  assert.throws(() => crew.addPicture(OWNER, id, before, Buffer.from('GIF89a'.padEnd(200, 'x'))), (e) => e.status === 400);
  assert.throws(() => crew.addPicture(STRANGER, id, before, jpeg()), (e) => e.status === 404);
  assert.deepEqual(crew.addPicture(OWNER, id, before, jpeg({ exif: true })).need, []);

  const shown = await web('GET', `/b/${id}`);
  assert.equal(shown.status, 200);
  for (const text of ['Квартира на Лесной', 'Вы: Иван', 'Плитка', 'Санузел', '22–26 дек', 'Покрасить стены', 'Нет затирки', '№ 3', 'пол у ванны', 'Готово, принимайте', 'Исправил', 'Затирка: 2 кг', 'через 7 дней']) assert.ok(shown.text.includes(text), text);
  assert.ok(!shown.text.includes('120 000'), 'лишнее поле на страницу не попало');
  assert.ok(!shown.text.includes('INSTALL') && !shown.text.includes('object-1') && !shown.text.includes('master-1'), 'служебного на странице нет');
  // Открытая страница — ещё не «мастер открывал»: так же её читает превью мессенджера.
  assert.equal(crew.all(OWNER).links.find((l) => l.id === id).openedAt, null);
  assert.equal((await post(id, 'hello', {})).json.state.jobs.length, 2);
  assert.ok(crew.all(OWNER).links.find((l) => l.id === id).openedAt);

  // Фото и отчёт. Повтор того же фото и той же отправки ничего не добавляет.
  const [one, two] = [uuid(), uuid()], report = uuid();
  assert.equal((await upload(id, one)).status, 200);
  assert.deepEqual((await post(id, 'send', { id: report, kind: 'report', text: 'Положил плитку', photos: [one, two] })).json, { missing: [two] });
  await upload(id, two); await upload(id, two);
  const first = await post(id, 'send', { id: report, kind: 'report', text: ' Положил плитку\r\nна полу ', needs: 'купить затирку', photos: [one, two], ago: 3_600_000 });
  assert.equal(first.json.n, 1);
  assert.equal((await post(id, 'send', { id: report, kind: 'report', text: 'ещё раз', photos: [one, two] })).json.n, 1);
  const done = await post(id, 'send', { id: uuid(), kind: 'done', job: tile, text: '' });
  assert.equal(done.json.n, 2);
  assert.equal(done.json.state.jobs.find((j) => j.id === tile).state, 'sent');

  // Приложение: всё после номера, с самого начала и дальше.
  const got = crew.sync(OWNER, { links: [{ id, after: 0 }] }).links[0];
  assert.deepEqual(got.events.map((e) => [e.n, e.kind]), [[1, 'report'], [2, 'done']]);
  assert.equal(got.events[0].text, 'Положил плитку\nна полу');
  assert.equal(got.events[0].needs, 'купить затирку');
  assert.deepEqual(got.events[0].photos.map((p) => [p.id, p.gone]), [[one, false], [two, false]]);
  assert.ok(Math.abs(Date.now() - 3_600_000 - Date.parse(got.events[0].at)) < 5000, 'время — когда нажал, а не когда дошло');
  assert.deepEqual([got.events[1].job, got.events[1].title], [tile, 'Плитка, Санузел']);
  assert.ok(crew.photo(OWNER, id, one).length > 1000);
  assert.equal(crew.photo(STRANGER, id, one), null);
  // Не подтвердили — отдаём снова то же; подтвердили — мастер видит «хозяин получил».
  assert.equal(crew.sync(OWNER, { links: [{ id, after: 0 }] }).links[0].events.length, 2);
  assert.equal(stateIn((await web('GET', `/b/${id}`)).text).sent[1].level, 0);
  const rest = crew.sync(OWNER, { links: [{ id, after: 1 }] }).links[0];
  assert.deepEqual([rest.events.map((e) => e.n), rest.saved], [[2], 1]);
  const page1 = stateIn((await web('GET', `/b/${id}`)).text).sent;
  assert.deepEqual(page1.map((e) => [e.kind, e.level]), [['done', 0], ['report', 1]]);
  // Чужой установке ссылка не видна: ни ответов, ни списка, ни закрытия.
  assert.deepEqual(crew.sync(STRANGER, { links: [{ id, after: 0 }] }), { links: [{ id, closed: true }], others: [] });
  assert.equal(crew.close(STRANGER, id).closed, true);
  assert.throws(() => crew.update(STRANGER, id, content()), (e) => e.code === 'closed');
  assert.equal((await web('GET', `/b/${id}`)).status, 200);
});

test('ссылка мастеру: «Готово» и «Исправил» не спорят с тем, что решил хозяин', async () => {
  fresh();
  const { link: { id } } = crew.create(OWNER, content({ object: 'object-2' }));
  const jobs = async () => Object.fromEntries((await post(id, 'hello', {})).json.state.jobs.map((j) => [j.id, j.state]));
  const fixes = async () => (await post(id, 'hello', {})).json.state.fixes[0];
  const put = (job, seen, more = {}) => crew.update(OWNER, id, content({ seen, jobs: [{ id: tile, title: 'Плитка', state: job, note: 'Шов у ванны' }], ...more }));
  await post(id, 'send', { id: uuid(), kind: 'done', job: tile });
  // Приложение прислало содержимое, собранное до «Готово»: ответ мастера не пропадает.
  put('todo', 0);
  assert.equal((await jobs())[tile], 'sent');
  put('sent', 1);
  assert.equal((await jobs())[tile], 'sent');
  // Вернули на доделку, мастер закончил ещё раз и передумал.
  put('back', 1);
  assert.equal((await jobs())[tile], 'back');
  await post(id, 'send', { id: uuid(), kind: 'done', job: tile });
  assert.equal((await jobs())[tile], 'sent');
  await post(id, 'send', { id: uuid(), kind: 'undo', job: tile });
  assert.equal((await jobs())[tile], 'back');
  await post(id, 'send', { id: uuid(), kind: 'done', job: tile });
  put('sent', 4);
  await post(id, 'send', { id: uuid(), kind: 'undo', job: tile });
  assert.equal((await jobs())[tile], 'todo');
  // Приняли: дальше ничего не нажать, в присланном — «принято».
  await post(id, 'send', { id: uuid(), kind: 'done', job: tile });
  put('done', 6);
  assert.equal((await jobs())[tile], 'done');
  const html = (await web('GET', `/b/${id}`)).text;
  assert.ok(html.includes('Принято: 1'));
  assert.deepEqual(stateIn(html).sent.map((e) => e.level), [3], 'отменённые «Готово» мастер не видит, последнее — принято');
  // Замечание: исправил, хозяин вернул с фото и словами.
  await post(id, 'send', { id: uuid(), kind: 'fixed', fix: grout, text: 'Затёр' });
  assert.equal((await fixes()).state, 'sent');
  const shot = uuid();
  const answer = crew.update(OWNER, id, content({ seen: 7, fixes: [{ id: grout, number: 3, title: 'Нет затирки', state: 'back', note: 'Снова щель', photo: before, back: shot }] }));
  assert.deepEqual(answer.need, [before, shot]);
  crew.addPicture(OWNER, id, shot, jpeg());
  assert.deepEqual([(await fixes()).state, (await fixes()).back, (await fixes()).photo], ['back', shot, '']);
  assert.equal((await web('GET', `/b/${id}/i/${shot}.jpg`)).status, 200);
  // Замечание закрыли — его картинки с сервера ушли.
  crew.update(OWNER, id, content({ seen: 7, fixes: [] }));
  assert.equal((await web('GET', `/b/${id}/i/${shot}.jpg`)).status, 404);
  // Работу убрали, пока мастер был без связи: «Готово» всё равно дойдёт, с названием, которое он видел.
  const lost = await post(id, 'send', { id: uuid(), kind: 'done', job: uuid(), title: 'Стяжка, кухня' });
  assert.equal(crew.sync(OWNER, { links: [{ id, after: lost.json.n - 1 }] }).links[0].events[0].title, 'Стяжка, кухня');
});

test('ссылка мастеру: закрыть, не потеряв последнего; сроки фото и ссылки', async () => {
  fresh();
  const now = Date.now();
  const { link: { id } } = crew.create(OWNER, content({ object: 'object-3' }));
  const [shot, lone] = [uuid(), uuid()];
  await upload(id, shot); await upload(id, lone);
  await post(id, 'send', { id: uuid(), kind: 'report', photos: [shot] });
  // Мастер успел прислать новое — сначала забрать.
  assert.throws(() => crew.close(OWNER, id, '0'), (e) => e.status === 409 && e.code === 'more');
  crew.sync(OWNER, { links: [{ id, after: 1 }] });
  // Фото живёт 7 дней после доставки, загруженное без отправки — трое суток; само сообщение остаётся.
  assert.equal(crew.sweep(now + 2 * DAY).photos, 0);
  assert.equal(crew.sweep(now + 4 * DAY).photos, 1);
  assert.ok(crew.photo(OWNER, id, shot));
  assert.equal(crew.sweep(now + 8 * DAY).photos, 1);
  assert.equal(crew.photo(OWNER, id, shot), null);
  const later = crew.sync(OWNER, { links: [{ id, after: 0 }] }).links[0];
  assert.deepEqual(later.events[0].photos.map((p) => p.gone), [true]);
  assert.ok((await web('GET', `/b/${id}`)).text.includes('Фото: 1'));
  assert.equal(fs.readdirSync(path.join(config.dataDir, 'crew', id, 'in')).length, 0);
  // Приложение заходит — ссылка живёт; не заходило 60 дней — удаляется целиком.
  crew.sync(OWNER, { links: [{ id, after: 1 }] }, now + 50 * DAY);
  assert.equal(crew.sweep(now + 100 * DAY).links, 0);
  assert.ok(crew.all(OWNER, now + 100 * DAY).links.some((l) => l.id === id));
  assert.equal(crew.all(OWNER, now + 111 * DAY).links.length, 0);
  assert.equal(crew.sweep(now + 111 * DAY).links, 1);
  assert.equal(fs.existsSync(path.join(config.dataDir, 'crew', id)), false);
  // Закрыли: папки нет, страница говорит, что делать, на языке телефона.
  const { link: { id: next } } = crew.create(OWNER, content({ object: 'object-3' }));
  await upload(next, uuid());
  assert.deepEqual(crew.close(OWNER, next, '0'), { ok: true, closed: true });
  assert.deepEqual(crew.close(OWNER, next), { ok: true, closed: true });
  assert.equal(fs.existsSync(path.join(config.dataDir, 'crew', next)), false);
  const gone = await web('GET', `/b/${next}`, { headers: { 'accept-language': 'zh-CN,zh;q=0.9' } });
  assert.equal(gone.status, 404);
  assert.ok(gone.text.includes('链接已关闭'));
  assert.ok((await web('GET', `/b/${next}`)).text.includes('Ссылка закрыта'));
  assert.equal((await post(next, 'send', { id: uuid(), kind: 'report', text: 'привет' })).code, 'closed');
});

test('ссылка мастеру: удаление данных установки, перезапуск сервера, номера после отката копии', async () => {
  fresh();
  const { link: { id } } = crew.create(OWNER, content({ object: 'object-4' }));
  const { link: { id: foreign } } = crew.create(STRANGER, content({ object: 'object-4' }));
  await post(id, 'send', { id: uuid(), kind: 'report', text: 'первое' });
  crew.reset(); // сервер перезапустили: указатель собирается с диска
  assert.equal(crew.sync(OWNER, { links: [{ id, after: 0 }] }).links[0].events[0].text, 'первое');
  // Для общего списка ссылок объекта: чья, о чём, кому, открывали ли — без номера установки.
  const shown = crew.links.alive(id);
  assert.deepEqual([shown.object, shown.to, shown.title, shown.opens, crew.links.until(shown)], ['object-4', 'Иван', 'Квартира на Лесной', 0, null]);
  assert.equal(shown.owner, crew.links.raw(id).owner);
  assert.notEqual(shown.owner, crew.links.raw(foreign).owner);
  assert.ok(!JSON.stringify(crew.links.raw(id)).includes('INSTALL'));
  assert.deepEqual(crew.links.ids().sort(), [id, foreign].sort());
  assert.deepEqual(crew.sync(OWNER, { links: [] }).others.map((l) => l.id), [id], 'о ссылках, которых приложение не знает, говорим');
  // Данные сервера вернули из старой копии: приложение видело больше, чем он помнит, — новые номера идут дальше.
  crew.sync(OWNER, { links: [{ id, after: 40 }] });
  assert.equal((await post(id, 'send', { id: uuid(), kind: 'report', text: 'после отката' })).json.n, 41);
  assert.equal(crew.forgetInstall(OWNER, { dry: true }), 1, 'только посчитать — ничего не удаляет');
  assert.equal(crew.links.ids().length, 2);
  assert.equal(crew.forgetInstall(OWNER), 1);
  assert.equal((await web('GET', `/b/${id}`)).status, 404);
  assert.equal((await web('GET', `/b/${foreign}`)).status, 200);
  assert.equal(crew.forgetInstall(STRANGER), 1);
});

test('ссылка мастеру: обновил другой телефон хозяина — фото «было» остаются', async () => {
  fresh();
  const bare = content({ fixes: [] }), page = content({ fixes: [], jobs: bare.jobs.map((j) => (j.id === tile ? { ...j, photo: before } : j)) });
  const { link: { id } } = crew.create(OWNER, page);
  crew.addPicture(OWNER, id, before, jpeg());
  const photos = async () => (await post(id, 'hello', {})).json.state.jobs.filter((j) => j.photo).map((j) => j.id);
  assert.deepEqual(await photos(), [tile]);
  assert.deepEqual(crew.update(OWNER, id, { ...bare, keepPhotos: true }).need, []);
  assert.deepEqual(await photos(), [tile], 'на том телефоне фото нет, на странице оно осталось');
  crew.update(OWNER, id, bare);
  assert.deepEqual(await photos(), [], 'убрали там, где ссылку сделали');
});

test('ссылка мастеру: слова забраны в фоне, фото — позже; до этого сервер их бережёт', async () => {
  fresh();
  const { link: { id } } = crew.create(OWNER, content());
  const [first, second] = [uuid(), uuid()];
  for (const name of [first, second]) await upload(id, name);
  await post(id, 'send', { id: uuid(), kind: 'report', text: 'Первое', photos: [first] });
  await post(id, 'send', { id: uuid(), kind: 'done', job: tile, photos: [second] });
  await post(id, 'send', { id: uuid(), kind: 'report', text: 'Третье' });
  const [item] = crew.news(OWNER);
  assert.deepEqual([item.kind, item.id, item.title, item.count, item.object], ['crew', id, 'Иван · Квартира на Лесной', 3, 'object-1']);
  assert.deepEqual([crew.news(STRANGER), crew.news(OWNER, Date.parse(item.at)), crew.news(OWNER, Date.parse(item.at) - 1).length], [[], [], 1], 'только своё и только новое');
  assert.equal(crew.sync(OWNER, { links: [{ id, after: 0 }] }).links[0].events.length, 3);
  // Приложение в фоне записало все три ответа, а фото ещё не качало.
  let mine = crew.sync(OWNER, { links: [{ id, after: 3, got: 0 }] }).links[0];
  assert.deepEqual([mine.events.length, mine.saved, crew.news(OWNER)[0].count], [0, 0, 3], 'второй раз не приходят, но и доставленными не считаются');
  const levels = async () => (await post(id, 'hello', {})).json.state.sent.map((e) => e.level);
  assert.deepEqual(await levels(), [0, 0, 0]);
  const now = Date.now();
  crew.sweep(now + 40 * DAY);
  assert.ok(crew.photo(OWNER, id, first), 'незабранное фото ждёт дольше обычного срока');
  // Открыли приложение: фото первого ответа скачаны, второго — нет.
  mine = crew.sync(OWNER, { links: [{ id, after: 3, got: 1 }] }).links[0];
  assert.deepEqual([mine.saved, crew.news(OWNER)[0].count], [1, 2]);
  assert.deepEqual(await levels(), [0, 0, 1]);
  // Ссылку закрыли из общего списка: незабранное фото приложение ещё получит, и только потом всё удаляется.
  crew.links.close(id);
  assert.deepEqual(crew.sync(OWNER, { links: [{ id, after: 3, got: 1 }] }).links, [{ id, closed: true }]);
  assert.ok(crew.photo(OWNER, id, second), 'фото закрытой ссылки ещё отдаётся');
  assert.equal(crew.photo(OWNER, id, first), null);
  // Больше записанного подтвердить нельзя; подтвердили всё — ссылки нет.
  assert.deepEqual(crew.sync(OWNER, { links: [{ id, after: 2, got: 9 }] }).links[0].events.map((e) => e.n), [3]);
  assert.deepEqual(crew.sync(OWNER, { links: [{ id, after: 3, got: 3 }] }).links, [{ id, closed: true }]);
  assert.equal(crew.photo(OWNER, id, second), null);
  assert.deepEqual([crew.news(OWNER), crew.links.ids()], [[], []]);
});

test('ссылка мастеру: закрыли из общего списка, а мастер успел прислать — последнее доходит', async () => {
  fresh();
  const object = '11111111-2222-4333-8444-555555555abc';
  const { link: { id } } = crew.create(OWNER, content({ object }));
  assert.equal(crew.links.raw(id).object, object.toUpperCase(), 'номер объекта — как у остальных ссылок');
  const [old, shot] = [uuid(), uuid()];
  crew.addPicture(OWNER, id, before, jpeg());
  await upload(id, old);
  await post(id, 'send', { id: uuid(), kind: 'report', photos: [old] });
  crew.sync(OWNER, { links: [{ id, after: 1 }] });
  await upload(id, shot);
  await post(id, 'send', { id: uuid(), kind: 'report', text: 'последнее', photos: [shot] });
  crew.links.close(id);
  assert.deepEqual([crew.links.closed(id), crew.links.alive(id)], [true, null]);
  assert.equal((await web('GET', `/b/${id}`)).status, 404);
  assert.equal((await web('GET', `/b/${id}/p/${shot}.jpg`)).status, 404);
  const files = path.join(config.dataDir, 'crew', id);
  assert.deepEqual([fs.readdirSync(path.join(files, 'in')), fs.readdirSync(path.join(files, 'out'))], [[`${shot}.jpg`], []]);
  assert.ok(!fs.readFileSync(path.join(files, 'link.json'), 'utf8').includes('Лесной'), 'содержимое удалено сразу');
  assert.equal(crew.all(OWNER).links.length, 0);
  assert.deepEqual(crew.sync(STRANGER, { links: [{ id, after: 0 }] }).links, [{ id, closed: true }]);
  const left = crew.sync(OWNER, { links: [{ id, after: 1 }] }).links[0];
  assert.deepEqual([left.closed, left.events.map((e) => e.text)], [true, ['последнее']]);
  assert.ok(crew.photo(OWNER, id, shot));
  assert.deepEqual(crew.sync(OWNER, { links: [{ id, after: 2 }] }).links, [{ id, closed: true }]);
  assert.equal(fs.existsSync(files), false);
  // Приложение так и не пришло — через неделю удаляется само. На того же мастера можно сделать новую.
  const next = crew.create(OWNER, content({ object })).link.id;
  assert.notEqual(next, id);
  await post(next, 'send', { id: uuid(), kind: 'report', text: 'x' });
  crew.links.close(next);
  assert.notEqual(crew.create(OWNER, content({ object })).link.id, next);
  assert.equal(crew.sweep(Date.now() + 8 * DAY).links, 1);
  assert.equal(crew.links.ids().length, 1);
});

test('ссылка мастеру: объём фото с одного адреса за сутки ограничен, у остальных всё работает', async () => {
  fresh();
  const [mine, other] = ['object-7', 'object-8'].map((object) => crew.create(OWNER, content({ object })).link.id);
  const send = (id, ip) => web('POST', `/b/${id}/p/${uuid()}`, { body: jpeg({ bytes: 6000 }), type: 'image/jpeg', ip });
  process.env.CREW_ADDRESS_MB = '0.015';
  try {
    assert.deepEqual([(await send(mine, '10.0.0.5')).status, (await send(mine, '10.0.0.5')).status, (await send(mine, '10.0.0.5')).code], [200, 200, 'limit']);
    assert.equal((await send(other, '10.0.0.6')).status, 200);
  } finally { delete process.env.CREW_ADDRESS_MB; }
});

test('ссылка мастеру: пределы и неверные запросы', async () => {
  fresh();
  assert.throws(() => crew.create(OWNER, { title: 'Без номера' }), (e) => e.status === 400);
  assert.throws(() => crew.create(OWNER, content({ object: 'x', name: ' ' })), (e) => e.status === 400);
  const { link: { id } } = crew.create(OWNER, content({ object: 'object-5' }));
  const send = (body) => post(id, 'send', { id: uuid(), ...body });
  assert.equal((await send({ kind: 'report' })).code, 'empty');
  assert.equal((await send({ kind: 'party', text: 'x' })).code, 'bad');
  assert.equal((await send({ kind: 'done', job: '../../etc' })).code, 'bad');
  assert.equal((await post(id, 'send', { id: '1', kind: 'report', text: 'x' })).code, 'bad');
  assert.equal((await send({ kind: 'report', photos: Array.from({ length: 11 }, uuid) })).code, 'many');
  // Не JPEG, обрезанный файл, слишком большие стороны и вес.
  assert.equal((await upload(id, uuid(), Buffer.from('<html>'.padEnd(500, ' ')))).code, 'photo');
  assert.equal((await upload(id, uuid(), jpeg({ end: false }))).code, 'photo');
  assert.equal((await upload(id, uuid(), jpeg({ w: 9000 }))).code, 'photo');
  assert.equal((await upload(id, 'not-a-photo-id', jpeg())).code, 'photo');
  assert.equal((await web('POST', `/b/${id}/p/${uuid()}`, { body: jpeg(), headers: { 'content-length': '9000000' } })).code, 'big');
  // Число фото и отправок в сутки.
  const limits = { ...crew.LIMITS };
  try {
    Object.assign(crew.LIMITS, { photosPerDay: 2, sendsPerDay: 3 });
    const ids = [uuid(), uuid(), uuid()];
    assert.deepEqual([(await upload(id, ids[0])).status, (await upload(id, ids[1])).status, (await upload(id, ids[2])).code], [200, 200, 'limit']);
    for (let i = 0; i < 3; i += 1) assert.ok((await send({ kind: 'report', text: `${i}` })).json.n);
    assert.equal((await send({ kind: 'report', text: 'ещё' })).code, 'limit');
    // Место одной ссылки и общее место: доставленное уходит первым, недоставленное не трогаем.
    Object.assign(crew.LIMITS, { ...limits, linkBytes: 7000 });
    assert.equal((await upload(id, uuid())).code, 'busy');
    Object.assign(crew.LIMITS, limits);
    process.env.CREW_CAP_MB = '0.013'; // ≈ 13 КБ, из них 6 уже заняты
    const { link: { id: other } } = crew.create(OWNER, content({ object: 'object-6' }));
    const kept = uuid();
    await upload(other, kept, jpeg({ bytes: 3500 }));
    assert.equal((await upload(other, uuid(), jpeg({ bytes: 9000 }))).code, 'busy', 'недоставленное не удаляем');
    await post(other, 'send', { id: uuid(), kind: 'report', photos: [kept] });
    crew.sync(OWNER, { links: [{ id: other, after: 1 }] });
    crew.reset();
    assert.equal((await upload(other, uuid(), jpeg({ bytes: 4000 }))).status, 200);
    assert.equal(crew.photo(OWNER, other, kept), null, 'доставленное освободило место');
  } finally { Object.assign(crew.LIMITS, limits); delete process.env.CREW_CAP_MB; }
  process.env.CREW_MIN_FREE_MB = '999999999';
  assert.equal((await upload(id, uuid())).code, 'busy', 'на диске мало места');
  delete process.env.CREW_MIN_FREE_MB;
  // Число ссылок.
  crew.LIMITS.links = crew.all(OWNER).links.length;
  assert.throws(() => crew.create(OWNER, content({ object: 'object-7' })), (e) => e.status === 429);
  assert.equal(crew.create(OWNER, content({ object: 'object-5' })).link.id, id, 'своя прежняя ссылка открывается и на пределе');
  Object.assign(crew.LIMITS, limits);
  // Перебор адресов и слишком частые запросы.
  let last;
  for (let i = 0; i < 130; i += 1) last = await web('GET', '/b/AAAAAAAAAAAAAAAAAAAAAA', { ip: '10.9.9.9' });
  assert.equal(last.status, 429);
  assert.equal((await web('GET', '/b/AAAAAAAAAAAAAAAAAAAAAA', { ip: '10.9.9.8' })).status, 404);
  for (let i = 0; i < 1000 && last.code !== 'spam'; i += 1) { last = await web('POST', `/b/${id}/hello`, { body: {}, ip: '10.1.1.1' }); if (last.status === 429) last.code = 'spam'; }
  assert.equal(last.code, 'spam');
});

test('ссылка мастеру: JPEG без лишнего', () => {
  const clean = cleanJpeg(jpeg({ exif: true, tail: 'PK\x03\x04 приписанный архив' }));
  assert.deepEqual([clean.width, clean.height], [1600, 1200]);
  const text = clean.data.toString('latin1');
  assert.ok(!text.includes('GPS') && !text.includes('script') && !text.includes('PK'), 'место съёмки, комментарий и хвост убраны');
  assert.ok(text.includes('JFIF'));
  assert.deepEqual([...clean.data.subarray(-2)], [0xff, 0xd9]);
  assert.equal(cleanJpeg(jpeg({ scans: 3 })).data.length, jpeg({ scans: 3 }).length, 'постепенный JPEG с тремя проходами цел');
  for (const bad of [null, Buffer.alloc(0), Buffer.alloc(5000), jpeg({ end: false }), jpeg().subarray(0, 1500), jpeg({ w: 4 }), jpeg({ w: 4000, h: 4000 }), Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe1, 0xff, 0xff]), Buffer.alloc(300)])]) assert.equal(cleanJpeg(bad), null);
});

test('ссылка мастеру: страница на четырёх языках, чужой текст не становится кодом', async () => {
  fresh();
  const keys = Object.keys(TEXTS.ru).sort();
  assert.deepEqual(['es', 'zh'].map((lang) => TEXTS[lang].madeWith), ['PlanObra 3D', '建筑规划 3D']);
  for (const [lang, words] of Object.entries(TEXTS)) {
    assert.deepEqual(Object.keys(words).sort(), keys, lang);
    for (const key of keys) assert.equal((words[key].match(/%s/g) || []).length, (TEXTS.ru[key].match(/%s/g) || []).length, `${lang}: ${key}`);
  }
  assert.deepEqual([language('zh-Hans'), language('es-MX'), language('de'), language(''), language('constructor')], ['zh', 'es', 'en', 'ru', 'en']);
  assert.deepEqual([browserLanguage('de-DE,es;q=0.8'), browserLanguage('fr'), browserLanguage('')], ['es', 'en', 'ru']);
  assert.deepEqual([days('ru', '2026-12-22', '2026-12-26'), days('ru', '2026-12-28', '2027-01-05'), days('ru', '', '2026-12-25')], ['22–26 дек', '28 дек – 5 янв', '25 дек']);
  assert.deepEqual([days('en', '2026-12-22', '2026-12-26'), days('es', '2026-12-22', '2026-12-26'), days('zh', '2026-12-22', '2026-12-26'), days('en', '', '')], ['Dec 22–26', '22–26 dic', '12月22–26日', '']);

  const evil = '</script><img src=x onerror=alert(1)>"\'`&';
  const { link: { id } } = crew.create(OWNER, content({
    object: 'object-8', title: evil, name: evil, lang: 'zh-Hans',
    jobs: [{ id: tile, title: evil, place: evil, state: 'back', note: evil }], fixes: [{ id: grout, number: 1, title: evil, room: evil, detail: evil, photo: before }], rooms: [{ name: evil, line: evil }], materials: [evil],
  }));
  await post(id, 'send', { id: uuid(), kind: 'report', text: evil, needs: evil });
  const shown = await web('GET', `/b/${id}`);
  assert.ok(!shown.text.includes('<img src=x'), 'чужой текст экранирован');
  assert.equal((shown.text.match(/<\/script>/g) || []).length, 3, 'данные не закрывают скрипт');
  assert.equal(stateIn(shown.text).title, evil, 'а сам текст цел');
  assert.ok(shown.text.includes('lang="zh-Hans"') && shown.text.includes('发照片'));
  // Заголовки: скрипт и стили — только свои, по отпечатку; в поиск и чужие рамки не попадаем.
  const policy = shown.headers['Content-Security-Policy'];
  assert.match(policy, /default-src 'none'/);
  assert.ok(!/unsafe/.test(policy));
  assert.match(policy, /frame-ancestors 'none'/);
  const hash = (text) => `sha256-${crypto.createHash('sha256').update(text).digest('base64')}`;
  assert.ok(policy.includes(hash(/<style>(.*?)<\/style>/s.exec(shown.text)[1])), 'отпечаток стилей');
  assert.ok(policy.includes(hash(/<script>(.*?)<\/script>/s.exec(shown.text)[1])), 'отпечаток скрипта');
  assert.match(shown.headers['X-Robots-Tag'], /noindex/);
  assert.deepEqual([shown.headers['Referrer-Policy'], shown.headers['X-Content-Type-Options'], shown.headers['X-Frame-Options'], shown.headers['Cache-Control']], ['no-referrer', 'nosniff', 'DENY', 'no-store']);
  // Хозяин открыл свою ссылку из приложения («…#own») или «Как видит мастер» («?see=1»): это не мастер.
  assert.ok(shown.text.includes("location.hash === '#own'") && shown.text.includes('see=1'), 'хозяин не засчитывается как мастер');
  // В разметке — ни встроенных стилей, ни обработчиков: политика их всё равно не пустит.
  const body = shown.text.replace(/<script[\s\S]*?<\/script>/g, '').replace(/<style>[\s\S]*?<\/style>/, '').replace(/"[^"]*"/g, '""');
  assert.ok(!/<[^>]*\s(?:style|on[a-z]+)=/.test(body), 'без style= и on…=');
  // Знак, прилипший к ссылке в мессенджере.
  for (const tail of ['.', '/', '%C2%BB', ')', ',']) {
    const moved = await web('GET', `/b/${id}${tail}`);
    assert.deepEqual([moved.status, moved.headers.Location], [302, `/b/${id}`], tail);
  }
  assert.ok(page('/b/x', { lang: 'ru', title: 'Дом', name: '', jobs: [], fixes: [], rooms: [], materials: [], sent: [], max: 10, keep: 7 }).includes('Работ пока нет'));
  assert.ok(headers()['Content-Type'].startsWith('text/html'));
});

test('ссылка мастеру: через сервер — токен приложения, установка, страница, фото', async (t) => {
  const port = await freePort(), dir = fs.mkdtempSync(path.join(os.tmpdir(), 'crew-http-'));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(port), DATA_DIR: dir, APP_TOKEN: 'token-for-test', PUBLIC_URL: '', OPENROUTER_API_KEY: '', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', TELEGRAM_BOT_TOKEN: '' }, stdio: 'pipe' });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${port}`;
  const app = { 'X-Install-ID': OWNER, 'X-App-Token': 'token-for-test', 'Content-Type': 'application/json' };
  const call = async (method, at, body, headersFor = app) => {
    const r = await fetch(base + at, { method, headers: headersFor, body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body) });
    return { status: r.status, body: /json/.test(r.headers.get('content-type') || '') ? await r.json() : Buffer.from(await r.arrayBuffer()), headers: r.headers };
  };
  assert.equal((await call('GET', '/v1/crew', undefined, { 'X-Install-ID': OWNER })).status, 401);
  assert.equal((await call('GET', '/v1/crew', undefined, { 'X-App-Token': 'token-for-test' })).status, 400);
  assert.deepEqual((await call('GET', '/v1/crew')).body, { links: [] });
  assert.equal((await call('GET', '/v1/crewman')).status, 404);
  const made = (await call('POST', '/v1/crew', content())).body;
  assert.match(made.link.url, /^\/b\/[A-Za-z0-9]{22}$/);
  const at = made.link.url, id = made.link.id;
  assert.deepEqual((await call('PUT', `/v1/crew/${id}/pictures/${before}`, jpeg(), { ...app, 'Content-Type': 'image/jpeg' })).body, { ok: true, need: [] });
  const web200 = await fetch(base + at);
  assert.equal(web200.status, 200);
  assert.match(web200.headers.get('content-security-policy'), /script-src 'sha256-/);
  assert.equal((await fetch(base + at, { method: 'HEAD' })).status, 200);
  assert.equal((await fetch(`${base}${at}/i/${before}.jpg`)).headers.get('content-type'), 'image/jpeg');
  const shot = uuid();
  const sent = await fetch(`${base}${at}/p/${shot}`, { method: 'POST', body: jpeg() });
  assert.deepEqual(await sent.json(), { ok: true });
  const report = await fetch(`${base}${at}/send`, { method: 'POST', body: JSON.stringify({ id: uuid(), kind: 'report', text: 'Готова стяжка', photos: [shot] }) });
  assert.equal((await report.json()).n, 1);
  const news = (await call('POST', '/v1/crew/sync', { links: [{ id, after: 0 }] })).body.links[0];
  assert.equal(news.events[0].text, 'Готова стяжка');
  const photo = await call('GET', `/v1/crew/${id}/photos/${shot}`);
  assert.deepEqual([photo.status, photo.body[0], photo.body[1]], [200, 0xff, 0xd8]);
  assert.equal((await call('GET', `/v1/crew/${id}/photos/${uuid()}`)).body.code, 'gone');
  assert.equal((await call('PUT', `/v1/crew/${id}`, content({ jobs: [], seen: 1, looked: 1 }))).body.link.last, 1);
  assert.equal((await call('DELETE', `/v1/crew/${id}?through=0`)).body.code, 'more');
  assert.equal((await call('DELETE', `/v1/crew/${id}?through=1`)).status, 200);
  const closed = await fetch(base + at, { headers: { 'Accept-Language': 'en' } });
  assert.equal(closed.status, 404);
  assert.match(await closed.text(), /This link is closed/);
  const refused = await fetch(`${base}${at}/hello`, { method: 'POST', body: '{}' });
  assert.deepEqual([refused.status, (await refused.json()).code], [404, 'closed']);
  // Прежняя ссылка подрядчику (старые приложения) работает как раньше.
  const old = (await call('POST', '/v1/share', { title: 'Объект', text: 'КОМНАТЫ\nКухня' })).body;
  assert.equal((await fetch(base + old.url)).status, 200);
});

test('ссылка мастеру: на его языке — задачи переводятся, а хозяин получает ответ на своём', async () => {
  fresh();
  const speech = await import('../src/crew/translate.js');
  speech.reset();
  const real = { ...speech.engine };
  let asked = 0;
  // Подмена модели: «[uz] текст»; строку с подстановкой возвращаем без неё — такая не годится.
  speech.engine.ready = () => true;
  const settings = new Set();
  speech.engine.json = async ({ messages, model, effort }) => {
    asked += 1;
    settings.add(`${model} ${effort}`);
    const lang = /language: ([A-Za-z]+)/.exec(messages[0].text)?.[1] ?? /language: ([A-Za-z]+)/.exec(messages[0].content ?? '')?.[1];
    const raw = messages[0].text ?? messages[0].content;
    return { items: JSON.parse(raw.slice(raw.indexOf('[', raw.indexOf('Items')))).map((x) => `[${lang}] ${x}`) };
  };
  try {
    const job = { id: tile, title: 'Плитка', place: 'Санузел', from: '2026-12-22', to: '2026-12-26', size: '6,4 м²', photo: before };
    const { link, need } = crew.create(OWNER, content({ jobs: [job], notice: 'Срок по договору — 26 дек.' }));
    assert.ok(need.includes(before), 'фото места у работы — нужная картинка');
    assert.equal((await post(link.id, 'lang', { lang: 'xx' })).status, 400);
    assert.deepEqual((await post(link.id, 'lang', { lang: 'uz' })).json, { ok: true });
    let { state } = (await post(link.id, 'hello', {})).json;
    assert.equal(state.lang, 'uz');
    assert.equal(state.jobs[0].title, '[Uzbek] Плитка');
    assert.equal(state.jobs[0].size, '[Uzbek] 6,4 м²');
    assert.equal(state.notice, '[Uzbek] Срок по договору — 26 дек.');
    const html = (await web('GET', `/b/${link.id}`)).text;
    assert.match(html, /O&#8216;zbekcha|O‘zbekcha/);
    assert.match(html, /\[Uzbek\]/);
    assert.deepEqual([...settings], [`${config.openrouter.helperModels[0]} low`], 'человек ждёт — быстрая модель');
    // Второй раз то же самое не переводим.
    const times = asked;
    await post(link.id, 'hello', {});
    assert.equal(asked, times);
    // Хозяин дописал работу: переводится только новое, и один раз, сколько бы страниц ни открыли разом.
    crew.update(OWNER, link.id, content({ jobs: [job, { id: paint, title: 'Затирка' }] }));
    [{ json: { state } }] = await Promise.all([post(link.id, 'hello', {}), post(link.id, 'hello', {})]);
    assert.equal(state.jobs[1].title, '[Uzbek] Затирка');
    assert.equal(asked, times + 1);
    // Ответ мастера — на языке хозяина, рядом его слова.
    await post(link.id, 'send', { id: uuid(), kind: 'done', job: tile, text: 'Tayyor' });
    let sent = null;
    await crew.api({ method: 'POST', headers: {} }, {}, new URL('http://local/v1/crew/sync'), { installId: OWNER, send: (res, status, body) => { sent = body; }, readBody: async () => ({ links: [{ id: link.id, after: 0 }] }) });
    assert.equal(sent.links[0].events[0].text, '[Russian] Tayyor');
    assert.equal(sent.links[0].events[0].said, 'Tayyor');
    // Мастер написал на языке хозяина: перевод тот же — второй раз за ним не ходим.
    await post(link.id, 'send', { id: uuid(), kind: 'done', job: paint, text: 'Готово' });
    const translated = speech.engine.json;
    speech.engine.json = async ({ messages }) => { asked += 1; return { items: JSON.parse(messages[0].text.slice(messages[0].text.indexOf('[', messages[0].text.indexOf('Items')))) }; };
    const sync = () => crew.api({ method: 'POST', headers: {} }, {}, new URL('http://local/v1/crew/sync'), { installId: OWNER, send: () => {}, readBody: async () => ({ links: [{ id: link.id, after: 0 }] }) });
    await sync();
    const now = asked;
    await sync();
    assert.equal(asked, now);
    // Слова страницы после обновления сервера поправили: язык остаётся, новое переводится в фоне.
    const file = path.join(config.dataDir, 'crew-words', 'uz.json'), saved = JSON.parse(fs.readFileSync(file, 'utf8'));
    fs.writeFileSync(file, JSON.stringify({ print: 'прежний', from: { ...saved.from, send: 'Отослать' }, words: { ...saved.words, send: 'eski' } }));
    speech.reset();
    speech.engine.json = translated;
    assert.equal(speech.words('uz').done, saved.words.done);
    assert.equal(speech.words('uz').send, speech.words('ru').send);
    await post(link.id, 'hello', {});
    assert.ok(await until(() => speech.words('uz').send === saved.words.send));
    // Закрыли ссылку, а ответ ещё не забран: слов хозяина на диске больше нет.
    const left = crew.create(OWNER, content({ object: 'object-9', master: 'master-9', jobs: [job] })).link;
    await post(left.id, 'lang', { lang: 'uz' });
    await post(left.id, 'send', { id: uuid(), kind: 'done', job: tile, text: 'Tayyor' });
    crew.links.close(left.id);
    assert.doesNotMatch(fs.readFileSync(path.join(config.dataDir, 'crew', left.id, 'link.json'), 'utf8'), /\[Uzbek\]|6,4 м²/);
    // Модель недоступна — исходные слова, а не пустое место.
    speech.engine.json = async () => { throw new Error('нет связи'); };
    crew.update(OWNER, link.id, content({ jobs: [{ id: paint, title: 'Новая работа' }] }));
    ({ state } = (await post(link.id, 'hello', {})).json);
    assert.equal(state.jobs[0].title, 'Новая работа');
    speech.reset();
    fs.rmSync(path.join(config.dataDir, 'crew-words'), { recursive: true, force: true });
    assert.equal((await post(link.id, 'lang', { lang: 'hy' })).status, 503, 'слов страницы нет — говорим, а не показываем вперемешку');
    // Обратно на язык ссылки — без модели.
    assert.deepEqual((await post(link.id, 'lang', { lang: 'ru' })).json, { ok: true });
    ({ state } = (await post(link.id, 'hello', {})).json);
    assert.equal(state.lang, 'ru');
  } finally { Object.assign(speech.engine, real); speech.reset(); }
});

test('ссылка мастеру: сначала — что сделать сегодня', async () => {
  const { crewView } = await import('../src/crew/view.js');
  const base = { id: 'a', title: 'Пол', place: '', when: '', from: '2026-12-20', to: '2026-12-22', toText: '', state: 'todo', note: '', size: '18 м²', photo: 'pic' };
  const S = { jobs: [base, { ...base, id: 'b', title: 'Плинтус', from: '2026-12-29', to: '2026-12-30', photo: '' }], fixes: [], rooms: [], materials: [], sent: [], keep: 7, notice: '' };
  const html = crewView(S, TEXTS.ru, '/b/x', '2026-12-21', {});
  assert.ok(html.indexOf('Сегодня') < html.indexOf('Пол') && html.indexOf('Пол') < html.indexOf('Дальше') && html.indexOf('Дальше') < html.indexOf('Плинтус'));
  assert.match(html, /\/b\/x\/i\/pic\.jpg/);
  assert.match(html, /Готово, снять фото/);
  assert.match(html, /18 м²/);
});
