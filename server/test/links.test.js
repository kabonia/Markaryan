// «Кто видит объект», часть «по ссылкам»: живые ссылки объекта, открывали ли их, закрытие раньше срока — и страница,
// которую видит человек по закрытой ссылке.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { Readable } from 'node:stream';
import { freePort } from './with-server.js';

const { config } = await import('../src/config.js');
const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'links-'));
config.dataDir = dataDir;
test.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));
const links = await import('../src/links.js');
const shares = await import('../src/shares.js');
const walks = await import('../src/walk-shares.js');
const models = await import('../src/model-shares.js');
const tenders = await import('../src/tenders.js');
const sync = await import('../src/object-sync.js');

let install = 0;
const newInstall = () => `00000000-0000-4000-8000-${String(install += 1).padStart(12, '0')}`;
const HOME = 'AAAAAAAA-0000-4000-8000-00000000000A', DACHA = 'BBBBBBBB-0000-4000-8000-00000000000B';
const jpeg = (n) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000 + n, n)]).toString('base64');
const frames = [{ image: jpeg(1), room: 'Кухня' }, { image: jpeg(2), room: 'Зал' }];
const usdz = Buffer.concat([Buffer.from('PK\x03\x04'), Buffer.alloc(4000, 7)]);
const upload = () => Object.assign(Readable.from([usdz]), { headers: { 'content-length': String(usdz.length) } });
const lines = [{ name: 'Плитка', unit: 'м²', quantity: 20 }];
const PHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 Version/26.0 Mobile/15E148 Safari/604.1';
const fresh = () => { config.dataDir = fs.mkdtempSync(path.join(dataDir, 'case-')); };
const idOf = (made) => made.url.split('/').at(-1);

test('ссылки объекта: четыре вида, для кого и до какого дня; о другом объекте и чужие — не здесь', async () => {
  fresh();
  const me = newInstall(), other = newInstall();
  shares.create(me, { title: 'Квартира', text: 'РАБОТЫ', to: 'contractor' }, { object: HOME });
  shares.create(me, { title: 'Квартира', text: 'РАБОТЫ', to: 'Иван' }, { object: HOME.toLowerCase() });
  walks.create(me, { title: 'Прогулка', frames }, { object: HOME });
  const model = await models.create(me, upload(), 'Кухня в 3D', { object: HOME });
  const tender = tenders.create(me, { title: 'Ванная', lines }, { object: HOME });
  shares.create(me, { title: 'Дача', text: 'РАБОТЫ' }, { object: DACHA });
  shares.create(other, { title: 'Чужая', text: 'РАБОТЫ' }, { object: HOME });

  const { links: list, unsignedUntil } = links.list(me, { object: HOME });
  assert.equal(unsignedUntil, null);
  assert.deepEqual(list.map((l) => l.kind).sort(), ['model', 'prices', 'summary', 'summary', 'walk']);
  assert.deepEqual(list.filter((l) => l.kind === 'summary').map((l) => l.to).sort(), ['contractor', 'Иван']);
  assert.ok(list.every((l) => l.bound && l.mine && l.canClose && l.by === null && l.opens === 0 && l.openedAt === null));
  const day = (l) => (Date.parse(l.until) - Date.parse(l.createdAt)) / 86_400_000;
  assert.equal(day(list.find((l) => l.kind === 'walk')), 60);
  assert.equal(day(list.find((l) => l.kind === 'model')), 30);
  assert.equal(list.find((l) => l.kind === 'prices').until, null, 'у запроса цен срока нет');
  assert.equal(list.find((l) => l.kind === 'prices').bids, 0);
  assert.ok(list.find((l) => l.kind === 'model').url.endsWith(`/m/${model.id}`));
  assert.ok(list.find((l) => l.kind === 'prices').url.endsWith(`/t/${tender.id}`));
  assert.ok(!JSON.stringify(list).includes(me));
  // Без номера объекта — только те, про которые объект не известен.
  assert.deepEqual(links.list(me, {}).links, []);
});

test('открывали ли: считает человек на странице, а не превью мессенджера; своя проверка не в счёт', () => {
  fresh();
  const me = newInstall();
  const id = idOf(shares.create(me, { title: 'Квартира', text: 'РАБОТЫ' }, { object: HOME }));
  const row = () => links.list(me, { object: HOME }).links[0];
  assert.match(shares.page(id), new RegExp(`/s/${id}/open`));
  assert.match(shares.page(id), /#own/);
  for (const agent of ['TelegramBot (like TwitterBot)', 'Mozilla/5.0 (Macintosh) Safari/601.2.4 facebookexternalhit/1.1 Facebot Twitterbot/1.0', 'Mozilla/5.0 (compatible; YandexBot/3.0)']) links.opened('s', id, agent);
  assert.equal(row().opens, 0);
  links.opened('s', id, PHONE);
  links.opened('s', id, PHONE); // та же страница перезагрузилась
  assert.equal(row().opens, 1);
  assert.ok(Date.now() - Date.parse(row().openedAt) < 5000);
  // Телефон CUBOT — не робот.
  const file = path.join(config.dataDir, 'shares', id, 'share.json');
  const meta = JSON.parse(fs.readFileSync(file, 'utf8'));
  fs.writeFileSync(file, JSON.stringify({ ...meta, openedAt: new Date(Date.now() - 60_000).toISOString() }));
  links.opened('s', id, 'Mozilla/5.0 (Linux; Android 13; CUBOT X70) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36');
  assert.equal(row().opens, 2);
  // Мусор и чужие адреса не роняют сервер.
  links.opened('s', 'AAAAAAAAAAAA', PHONE); links.opened('x', id, PHONE); links.opened('t', 'AAAAAAAAAAAA', PHONE);
});

test('закрыть ссылку раньше срока: страница и файлы пропадают сразу, повтор — не ошибка, чужую не закрыть', async () => {
  fresh();
  const me = newInstall(), other = newInstall();
  const made = [
    ['s', 'shares', shares.create(me, { title: 'Квартира', text: 'РАБОТЫ', images: [jpeg(3)] }, { object: HOME })],
    ['w', 'walks', walks.create(me, { title: 'Прогулка', frames }, { object: HOME })],
    ['m', 'models', await models.create(me, upload(), 'Кухня', { object: HOME })],
  ];
  models.poster(idOf(made[2][2]), Buffer.from(jpeg(4), 'base64'), me);
  const [first, ...rest] = links.list(me, { object: HOME }).links;
  assert.throws(() => links.close(other, { key: first.key, object: HOME }), (e) => e.status === 403 && e.code === 'not_owner');
  for (const link of [first, ...rest]) assert.deepEqual(links.close(me, { key: link.key, object: HOME }), { ok: true, closed: 1 });
  assert.deepEqual(links.close(me, { key: first.key, object: HOME }), { ok: true, closed: 0 });
  assert.deepEqual(links.close(me, { key: 'нет такой' }), { ok: true, closed: 0 });
  assert.deepEqual(links.list(me, { object: HOME }).links, []);
  for (const [letter, folder, link] of made) {
    const id = idOf(link);
    assert.equal({ s: shares, w: walks, m: models }[letter].page(id), null);
    assert.ok(links.isClosed(letter, id));
    const files = fs.readdirSync(path.join(config.dataDir, folder, id));
    assert.equal(files.length, 1, `${folder}: осталась только отметка`);
    assert.doesNotMatch(fs.readFileSync(path.join(config.dataDir, folder, id, files[0]), 'utf8'), /Квартира|Прогулка|Кухня|owner/);
  }
  assert.equal(shares.image(idOf(made[0][2]), 0), null);
  assert.equal(walks.image(idOf(made[1][2]), 0), null);
  assert.equal(models.file(idOf(made[2][2]), 'usdz'), null);
  assert.throws(() => models.poster(idOf(made[2][2]), Buffer.from(jpeg(4), 'base64'), me), (e) => e.status === 404);
  // Уборка отметку не трогает, пока срок не вышел: человек видит «закрыл хозяин», а не «не найдено».
  shares.cleanup(); walks.enforceCap(); models.enforceCap();
  for (const [letter, , link] of made) assert.ok(links.isClosed(letter, idOf(link)));
  shares.cleanup(Date.now() + 31 * 86_400_000);
  assert.ok(!links.isClosed('s', idOf(made[0][2])));
});

test('запрос цен закрыт: страница и новые предложения — нет, полученные остались у заказчика', async () => {
  fresh();
  const me = newInstall();
  const { id } = tenders.create(me, { title: 'Ванная', lines }, { object: HOME });
  const bid = (name, phone) => tenders.bid(id, new URLSearchParams({ name, phone, p0: '900' }), `10.1.0.${phone.at(-1)}`);
  await bid('Анна', '+7 901 000-00-01');
  const [link] = links.list(me, { object: HOME }).links;
  assert.equal(link.bids, 1);
  links.close(me, { key: link.key, object: HOME });
  assert.throws(() => tenders.page(id), (e) => e.status === 410);
  await assert.rejects(bid('Пётр', '+7 901 000-00-02'), (e) => e.status === 410);
  const mine = tenders.get(me, id);
  assert.equal(mine.bids.length, 1);
  assert.ok(Date.parse(mine.stoppedAt));
  tenders.choose(me, id, mine.bids[0].id); // выбрать мастера можно и после закрытия ссылки
  assert.deepEqual(links.list(me, { object: HOME }).links, []);
});

test('общий объект: хозяин видит и закрывает ссылки всех участников, участник — видит все, закрывает свои', () => {
  fresh();
  const owner = newInstall(), anna = newInstall(), ivan = newInstall(), stranger = newInstall();
  let { code } = sync.share(owner, { workspace: { id: HOME } });
  sync.get(anna, code); sync.rename(anna, code, { name: 'Анна' });
  sync.get(ivan, code); sync.rename(ivan, code, { name: 'Иван' });
  shares.create(owner, { title: 'От хозяина', text: 'РАБОТЫ' }, { object: HOME });
  shares.create(anna, { title: 'От Анны', text: 'РАБОТЫ' }, { object: HOME });
  shares.create(ivan, { title: 'От Ивана', text: 'РАБОТЫ' }, { object: HOME });
  shares.create(stranger, { title: 'Чужая', text: 'РАБОТЫ' }, { object: HOME });
  const titles = (who, c = code) => links.list(who, { object: HOME, code: c }).links.map((l) => l.title).sort();
  assert.deepEqual(titles(owner), ['От Анны', 'От Ивана', 'От хозяина']);
  assert.deepEqual(titles(anna), ['От Анны', 'От Ивана', 'От хозяина']);
  const seenByAnna = links.list(anna, { object: HOME, code }).links;
  const ofOwner = seenByAnna.find((l) => l.title === 'От хозяина');
  assert.deepEqual([ofOwner.mine, ofOwner.canClose, ofOwner.url], [false, false, undefined]);
  assert.ok(seenByAnna.find((l) => l.mine).canClose);
  assert.throws(() => links.close(anna, { key: ofOwner.key, object: HOME, code }), (e) => e.status === 403);
  // Ивану закрыли доступ: его ссылки хозяин видит и закроет; самому Ивану список больше не показывают.
  code = sync.remove(owner, code, { person: sync.people(owner, code).people.find((p) => p.name === 'Иван').id }).code;
  const fromIvan = links.list(owner, { object: HOME, code }).links.find((l) => l.title === 'От Ивана');
  assert.deepEqual([fromIvan.by, fromIvan.canClose], [{ name: 'Иван', gone: true }, true]);
  assert.deepEqual(titles(ivan), ['От Ивана'], 'свою — видит и может закрыть сам');
  assert.deepEqual(titles(stranger), ['Чужая']);
  assert.equal(links.close(owner, { key: fromIvan.key, object: HOME, code }).closed, 1);
  // Код от этого объекта, а спрашивают про другой: чужого не показать.
  assert.deepEqual(links.list(owner, { object: DACHA, code }).links, []);
  // «Закрыть доступ всем»: участник закрывает только свои, хозяин — все.
  assert.equal(links.close(anna, { all: true, object: HOME, code }).closed, 1);
  assert.deepEqual(titles(owner), ['От хозяина']);
  shares.create(anna, { title: 'От Анны', text: 'РАБОТЫ' }, { object: HOME });
  assert.equal(links.close(owner, { all: true, object: HOME, code }).closed, 2);
  assert.deepEqual(titles(owner), []);
  // Объект уже закрыт, а ответ потерялся: повтор не ошибка, свои ссылки закрываются и без кода.
  shares.create(owner, { title: 'Ещё одна', text: 'РАБОТЫ' }, { object: HOME });
  sync.leave(owner, code);
  assert.equal(links.close(owner, { all: true, object: HOME, code }).closed, 1);
  assert.equal(links.list(stranger, { object: HOME }).links.length, 1);
});

test('старые ссылки: хозяин не записан — доживают срок; объект не записан — видны своему хозяину отдельно', async () => {
  fresh();
  const me = newInstall();
  const old = path.join(config.dataDir, 'walks', 'OLDwalk-0001');
  fs.mkdirSync(old, { recursive: true });
  const createdAt = new Date(Date.now() - 10 * 86_400_000).toISOString();
  fs.writeFileSync(path.join(old, 'walk.json'), JSON.stringify({ title: 'Старая', lang: 'ru', rooms: ['', ''], frames: 2, createdAt }));
  // Прежнее приложение не говорит, о каком объекте ссылка; прежний сервер не считал открытия модели.
  shares.create(me, { title: 'Без объекта', text: 'РАБОТЫ' });
  const model = await models.create(me, upload(), 'Модель');
  const file = path.join(config.dataDir, 'models', model.id, 'meta.json');
  const { opens, object, ...before } = JSON.parse(fs.readFileSync(file, 'utf8'));
  fs.writeFileSync(file, JSON.stringify(before));
  const { links: list, unsignedUntil } = links.list(me, { object: HOME });
  assert.equal(Date.parse(unsignedUntil), Date.parse(createdAt) + 60 * 86_400_000);
  assert.deepEqual(list.map((l) => [l.title, l.bound, l.canClose, l.opens]).sort(), [['Без объекта', false, true, 0], ['Модель', false, true, null]]);
  // «Закрыть доступ всем» у этого объекта их не трогает: вдруг они о другом. По одной — закрываются.
  assert.equal(links.close(me, { all: true, object: HOME }).closed, 0);
  assert.equal(links.close(me, { key: list[0].key, object: HOME }).closed, 1);
  assert.equal(links.list(me, { object: HOME }).links.length, 1);
  assert.ok(walks.page('OLDwalk-0001'), 'старая ссылка работает до своего срока');
  // Аккаунт удалён — закрываются все свои ссылки, о каком бы объекте они ни были.
  shares.create(me, { title: 'Дача', text: 'РАБОТЫ' }, { object: DACHA });
  assert.equal(links.closeAll(me), 2);
  assert.deepEqual(links.list(me, { object: DACHA }).links, []);
});

test('сервер: путь целиком — код, имя, ссылка, открытие, закрытие, страница закрытой ссылки', async (t) => {
  const PORT = await freePort();
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'links-srv-'));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(PORT), DATA_DIR: data, PUBLIC_URL: `http://127.0.0.1:${PORT}`,
    APP_TOKEN: '', ATTEST_MODE: 'off', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '' }, stdio: 'pipe' });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(data, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${PORT}`;
  const owner = newInstall(), anna = newInstall();
  const call = async (who, method, address, body, extra = {}) => {
    const res = await fetch(`${base}${address}`, { method, headers: { 'X-Install-ID': who, 'Content-Type': 'application/json', ...extra }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, ...(await res.json()) };
  };
  const { code } = await call(owner, 'POST', '/v1/objects', { workspace: { id: HOME }, name: 'Олег' });
  assert.equal((await call(anna, 'GET', `/v1/objects/${code}`)).members, 2);
  const named = await call(anna, 'POST', `/v1/objects/${code}/name`, { name: 'Анна' });
  assert.deepEqual(named.people.map((p) => p.name), ['Олег', 'Анна']);
  const summary = await call(owner, 'POST', '/v1/share', { title: 'Квартира', text: 'РАБОТЫ', to: 'Иван' }, { 'X-Object-ID': HOME });
  const walk = await call(anna, 'POST', '/v1/share/walk', { title: 'Прогулка', frames }, { 'X-Object-ID': HOME });
  await call(owner, 'POST', '/v1/tenders', { title: 'Ванная', lines }, { 'X-Object-ID': HOME });
  const usdzRes = await fetch(`${base}/v1/share/model?title=${encodeURIComponent('Кухня')}`, { method: 'PUT', headers: { 'X-Install-ID': owner, 'X-Object-ID': HOME }, body: usdz });
  assert.equal(usdzRes.status, 200);

  // Страница открывается; превью и «посмотреть самому» не считаются, человек — считается.
  assert.equal((await fetch(summary.url)).status, 200);
  assert.equal((await fetch(`${summary.url}/open`, { method: 'POST', headers: { 'User-Agent': PHONE } })).status, 204);
  const query = `/v1/share/links?object=${HOME}&code=${code}`;
  const list = await call(owner, 'GET', query);
  assert.deepEqual(list.links.map((l) => [l.kind, l.opens]).sort(), [['model', 0], ['prices', 0], ['summary', 1], ['walk', 0]]);
  assert.equal(list.links.find((l) => l.kind === 'walk').by.name, 'Анна');

  // Хозяин закрывает ссылку Анны: в браузере — понятная страница на языке браузера, файлы больше не отдаются.
  const target = list.links.find((l) => l.kind === 'walk');
  assert.equal((await call(owner, 'POST', '/v1/share/links/close', { key: target.key, object: HOME, code })).closed, 1);
  const shut = await fetch(walk.url, { headers: { 'Accept-Language': 'ru-RU,ru;q=0.9' } });
  assert.equal(shut.status, 410);
  assert.match(shut.headers.get('content-type'), /text\/html/);
  assert.match(await shut.text(), /Ссылка закрыта/);
  assert.match(await (await fetch(walk.url, { headers: { 'Accept-Language': 'en-US' } })).text(), /This link is closed/);
  assert.match(await (await fetch(walk.url, { headers: { 'Accept-Language': 'zh-Hans-CN,zh;q=0.9' } })).text(), /链接已关闭[\s\S]*建筑规划 3D/);
  assert.match(await (await fetch(walk.url, { headers: { 'Accept-Language': 'es-ES' } })).text(), /PlanObra 3D/);
  assert.equal((await fetch(`${walk.url}/0.jpg`)).status, 404);
  const none = await fetch(`${base}/s/AAAAAAAAAAAA`);
  assert.equal(none.status, 404);
  assert.match(await none.text(), /больше не работает/);

  // Закрыть доступ Анне: старый код её больше не пускает, хозяин получает новый.
  const person = (await call(owner, 'GET', `/v1/objects/${code}/people`)).people.find((p) => !p.owner).id;
  const after = await call(owner, 'POST', `/v1/objects/${code}/remove`, { person });
  assert.equal(after.people.length, 1);
  const denied = await call(anna, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace: { id: HOME } });
  assert.deepEqual([denied.status, denied.code], [403, 'removed']);
  assert.ok(!('workspace' in denied));
  const renewed = await call(owner, 'POST', `/v1/objects/${after.code}/code`, {});
  assert.notEqual(renewed.code, after.code);
  // Незнакомый адрес — без причины: по этому приложение узнаёт прежний сервер.
  const unknown = await call(owner, 'GET', `/v1/objects/${renewed.code}/nothing`);
  assert.deepEqual([unknown.status, unknown.code], [404, undefined]);

  // Аккаунт удалён: закрыто всё, что открывала эта установка.
  const gone = await call(owner, 'POST', '/v1/objects/leave-all', { codes: [code] });
  assert.deepEqual([gone.closed, gone.left, gone.links], [1, 0, 3]);
  assert.equal((await fetch(summary.url)).status, 410);
  assert.deepEqual([(await call(anna, 'GET', `/v1/objects/${code}`)).code], ['closed']);
});

test('места не хватает — свои прежние ссылки убирает тот, кто занял больше всех, а не самый давний', async () => {
  const { overflow } = await import('../src/link-kit.js');
  const item = (owner, at, size) => ({ owner, at, size });
  const [old, big1, big2, big3] = [item('старая', 1, 10), item('большая', 2, 80), item('большая', 3, 80), item('большая', 4, 80)];
  assert.deepEqual(overflow([big3, old, big1, big2], 200), [big1]);
  assert.deepEqual(overflow([big3, old, big1, big2], 100), [big1, big2]);
  assert.deepEqual(overflow([old], 1), [], 'единственная остаётся');
  assert.deepEqual(overflow([], 1), []);
});
