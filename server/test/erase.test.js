// «Удалить данные»: после одного запроса об установке не остаётся ни строки ни в одном файле; чужое цело; покупки в учёте —
// без имени; подписка и подарок ведут себя честно. Прежний путь (данные стирают только на iPhone) — в reinstall.test.js.
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const ME = install(7), OTHER = install(8);
const jpeg = (size = 2000) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(size, 7)]);
const sha = (text) => crypto.createHash('sha256').update(text).digest('hex');
const DAY = 86_400_000;
const ago = (days) => new Date(Date.now() - days * DAY).toISOString();
/** Все файлы папки данных с содержимым. */
const everything = (dir) => fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter((e) => e.isFile())
  .flatMap((e) => {
    const file = path.join(e.parentPath, e.name);
    try { return [{ file: path.relative(dir, file), text: `${e.name}\n${fs.readFileSync(file, 'latin1')}` }]; } catch { return []; } // временный файл записи
  });
const holding = (dir, needle) => everything(dir).filter(({ text }) => text.includes(Buffer.from(needle).toString('latin1'))).map(({ file }) => file);

const job = (id, installId, more) => ({ id, installId, createdAt: ago(0), ...more });
const uuid = (n) => `11111111-1111-4111-8111-${String(n).padStart(12, '0')}`;
const line = (entry) => `${JSON.stringify(entry)}\n`;

/** То, что без видеокарты, ИИ и сайтов с работой через запросы не создать, — готовыми файлами. */
const seeded = {
  'billing.json': {
    accounts: {
      [ME]: { code: 'SP-AAAA-0001', credits: 140, createdAt: ago(40), welcomePending: false, welcomeAt: ago(40), netRub: 6000, costRub: 0, freeRub: 65, person: 'p1', devGifts: ['testers'],
        plan: { id: 'pro', product: 'pro_year', until: ago(-325), source: 'appstore', ref: 'as:900', chain: 'as:77', monthly: { credits: 80, next: ago(-20), left: 10 } } },
      [OTHER]: { code: 'SP-BBBB-0002', credits: 55, createdAt: ago(40), welcomePending: false, netRub: 700, costRub: 0, freeRub: 65 },
    },
    refs: { 'as:900': { installId: ME, product: 'pro_year', source: 'appstore', at: ago(40), credits: 160, net: 6000, chain: 'as:77' }, 'yk:5': { installId: OTHER, product: 'credits_100', source: 'yookassa', at: ago(3), credits: 100, net: 1000 } },
    chains: { 'as:77': { installId: ME, installs: { [ME]: 1, [OTHER]: 2 }, before: ME } }, welcome: {}, revenue: {}, people: { p1: { welcome: '2026-11-01' } },
    devGift: { testers: { count: 1, ips: {}, ids: { 'at:705000000000001': ME } } },
  },
  'billing-ledger.log': [
    line({ at: ago(40), installId: ME, type: 'welcome', credits: 10, ip: '203.0.113.5' }),
    line({ at: ago(40), installId: ME, type: 'grant', product: 'pro_year', source: 'appstore', ref: 'as:900', credits: 80, net: 6000, balance: 90 }),
    line({ at: ago(2), installId: OTHER, type: 'charge', kind: 'smeta', credits: -45, balance: 55, op: 'o1', ref: 'their-key', title: 'Чужой дом' }),
    line({ at: ago(1), installId: ME, type: 'charge', kind: 'smeta', credits: -30, balance: 140, op: 'm1', ref: 'live360:my-object', title: 'Секретная дача' }),
  ].join(''),
  'costs.log': line({ t: ago(1), kind: 'smeta', usd: 1, credits: 30, ok: true, who: sha(`costs:${ME}`).slice(0, 16) }) + line({ t: ago(1), kind: 'smeta', usd: 2, credits: 45, ok: true, who: sha(`costs:${OTHER}`).slice(0, 16) }),
  'usage.json': { day: new Date().toISOString().slice(0, 10), counts: { [`tts:i:${ME}`]: 3, 'tts:ip:203.0.113.5': 3, 'tts:all': 3 } },
  'attest.json': { keys: { key1: { installId: ME, publicKey: 'pem', counter: 1, createdAt: ago(9) }, key2: { installId: OTHER, publicKey: 'pem', counter: 1, createdAt: ago(9) } }, stats: {} },
  'hh.json': { orders: { 'order-1': { vacancyId: '5', token: 't', installId: ME, title: 'Секретная дача' }, 'order-2': { vacancyId: '6', token: 't', installId: OTHER, title: 'Чужая' } }, perInstall: { [ME]: 1 } },
  'avito.json': { orders: { 'order-3': { vacancyId: '7', token: 't', installId: ME, title: 'Секретная дача' } }, perInstall: { [ME]: 1 } },
  [`smeta-jobs/${uuid(1)}.json`]: job(uuid(1), ME, { status: 'done', title: 'Секретная дача', stageKey: 'abc', result: {} }),
  [`smeta-jobs/${uuid(2)}.json`]: job(uuid(2), OTHER, { status: 'done', title: 'Чужая смета', result: {} }),
  [`smeta-inputs/${uuid(1)}.json`]: { title: 'Секретная дача', docs: [] },
  'smeta-stages/abc.json': { vor: { object: 'Секретная дача' }, works: [], at: ago(1) },
  [`photo3d/${uuid(3)}/job.json`]: job(uuid(3), ME, { status: 'done', images: 20 }),
  [`photo3d/${uuid(3)}/model.usdz`]: 'PK секрет',
  [`photo3d/${uuid(4)}/job.json`]: job(uuid(4), OTHER, { status: 'done', images: 20 }),
  [`media/${uuid(5)}/job.json`]: job(uuid(5), ME, { status: 'done', kind: 'walk', frames: 2, files: ['walk.mp4'] }),
  [`media/${uuid(5)}/plan.json`]: { title: 'Секретная дача' },
  'crew/AAAAAAAAAAAAAAAAAAAAAA/link.json': { id: 'AAAAAAAAAAAAAAAAAAAAAA', owner: sha(`model-owner:${ME}`).slice(0, 32), createdAt: ago(1), touchedAt: ago(1), content: { title: 'Секретная дача', name: 'Иван' }, events: [], photos: {}, pictures: {} },
};

test('один запрос убирает всё, что относится к установке; чужое цело, учёт сходится', async (t) => {
  const server = await startServer(t, { files: seeded, env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', HOUSE_SCANS_WITHOUT_WORKER: '1', CAD_JOBS_WITHOUT_WORKER: '1', PUBLIC_URL: 'https://x.test', DISK_MIN_FREE_MB: '0' } });
  const api = (who, ...args) => server.api(who, ...args);
  const made = async (who, ...args) => { const r = await api(who, ...args); assert.equal(r.status, 200, `${args[1]}: ${JSON.stringify(r.body)}`); return r.body; };

  // Своё: общий объект (в нём участвует другой), чужой объект (участвую я), ссылки, запрос цен, обращение с фото, скан, CAD.
  const mine = await made(ME, 'POST', '/v1/objects', { workspace: { id: 'W1', name: 'Секретная дача' } });
  await made(OTHER, 'GET', `/v1/objects/${mine.code}`);
  const theirs = await made(OTHER, 'POST', '/v1/objects', { workspace: { id: 'W2', name: 'Чужая квартира' } });
  await made(ME, 'GET', `/v1/objects/${theirs.code}`);
  await made(ME, 'PUT', `/v1/objects/${theirs.code}`, { baseVersion: 1, workspace: { id: 'W2', name: 'Чужая квартира', budget: 5 } });
  const share = await made(ME, 'POST', '/v1/share', { title: 'Секретная дача', text: 'Комнаты', images: [jpeg().toString('base64')] });
  const theirShare = await made(OTHER, 'POST', '/v1/share', { title: 'Чужая', text: 'Комнаты' });
  const walk = await made(ME, 'POST', '/v1/share/walk', { title: 'Секретная дача', frames: [1, 2].map(() => ({ image: jpeg().toString('base64'), room: 'Кухня' })) });
  const model = await made(ME, 'PUT', '/v1/share/model?title=%D0%A1%D0%B5%D0%BA%D1%80%D0%B5%D1%82', Buffer.concat([Buffer.from('PK'), Buffer.alloc(500)]));
  const lines = [{ name: 'Стяжка', unit: 'м²', quantity: 10 }];
  const tender = await made(ME, 'POST', '/v1/tenders', { title: 'Секретная дача', city: 'Сочи', lines });
  const form = new URLSearchParams({ name: 'Иван', phone: '+79990000001', p0: '500' }).toString();
  assert.equal((await fetch(`${server.base}/t/${tender.id}`, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: form })).status, 200);
  const [bid] = (await made(ME, 'GET', `/v1/tenders/${tender.id}`)).bids;
  await made(ME, 'POST', `/v1/tenders/${tender.id}/choose`, { bidId: bid.id });
  // Приёмку принимают через неделю после выбора мастера.
  const tenderFile = path.join(server.dir, 'tenders', `${tender.id}.json`);
  fs.writeFileSync(tenderFile, fs.readFileSync(tenderFile, 'utf8').replace(/"chosenAt":"[^"]+"/, `"chosenAt":"${ago(8)}"`));
  await made(ME, 'POST', `/v1/tenders/${tender.id}/review`, { checks: 10, ok: 9, publish: true });
  await made(ME, 'POST', '/v1/support/tickets', { text: 'Секретная дача не открывается', contact: 'me@mail.test', photo: jpeg().toString('base64') });
  const theirTicket = await made(OTHER, 'POST', '/v1/support/tickets', { text: 'Чужой вопрос' });
  await made(ME, 'POST', '/v1/ai/house/scans', { bytes: 1000, manifest: { frames: 5, lidar: true } });
  const plan = JSON.parse(fs.readFileSync(new URL('../../cad-worker/tests/plans/two_rooms.json', import.meta.url), 'utf8'));
  await made(ME, 'POST', '/v1/ai/cad/jobs', { plan, formats: ['ifc'], title: 'Секретная дача' });
  // Готовый кадр ждёт повтора: имя файла — с отпечатком установки.
  const { config } = await import('../src/config.js');
  const guard = await import('../src/guard.js');
  config.dataDir = server.dir;
  fs.mkdirSync(path.join(server.dir, 'render-cache'), { recursive: true });
  fs.writeFileSync(path.join(server.dir, 'render-cache', `${guard.fingerprint('render', ME).slice(0, 16)}-${sha(`${ME}\nkey`)}.json`), JSON.stringify({ image: 'секрет' }));

  const seen = await made(ME, 'GET', '/v1/account/data');
  assert.deepEqual(Object.fromEntries(seen.items.map((i) => [i.key, i.count])), { objects: 2, links: 3, crew: 1, prices: 1, support: 1, estimates: 1, houses: 1, items: 1, videos: 1, drawings: 1, vacancies: 2 });
  assert.equal(seen.credits, 133, '140 на балансе − 7 за скан дома');
  assert.equal(seen.subscription.source, 'appstore');
  assert.ok(seen.kept.length && seen.items.every((i) => i.title));
  assert.equal((await api(ME, 'GET', `/v1/objects/${theirs.code}`)).body.members, 2, 'просмотр ничего не меняет');

  assert.equal((await api(ME, 'POST', '/v1/account/delete', {})).status, 400, 'без подтверждения не удаляем');
  const gone = await made(ME, 'POST', '/v1/account/delete', { confirm: true });
  assert.deepEqual(gone.deleted.map((d) => d.key), seen.items.map((i) => i.key));
  assert.equal(gone.subscription.source, 'appstore');

  // Ни в одном файле — ни номера, ни его хешей, ни содержимого.
  for (const needle of [ME, ME.toLowerCase(), sha(`model-owner:${ME}`).slice(0, 32), sha(`costs:${ME}`).slice(0, 16), sha(`tender-owner:${ME}`).slice(0, 16), 'Секретная дача', 'me@mail.test', 'SP-AAAA-0001', '705000000000001', '203.0.113.5']) {
    assert.deepEqual(holding(server.dir, needle), [], needle);
  }
  for (const [kind, id] of [['s', share.id], ['w', walk.id], ['m', model.id], ['t', tender.id]]) assert.equal((await fetch(`${server.base}/${kind}/${id}`)).status, 410, kind);
  assert.equal((await api(OTHER, 'GET', `/v1/objects/${mine.code}`)).status, 410);

  // Чужое цело.
  const left = await made(OTHER, 'GET', `/v1/objects/${theirs.code}`);
  assert.deepEqual([left.members, left.version, left.workspace.name], [1, 2, 'Чужая квартира']);
  assert.equal((await fetch(`${server.base}/s/${theirShare.id}`)).status, 200);
  assert.deepEqual((await made(OTHER, 'GET', '/v1/support/tickets')).tickets.map((x) => x.id), [theirTicket.id]);
  assert.equal((await made(OTHER, 'GET', '/v1/billing/me')).credits, 55);
  assert.equal((await made(OTHER, 'GET', '/v1/billing/history')).operations.find((o) => o.kind === 'smeta').title, 'Чужой дом');
  assert.equal((await api(OTHER, 'GET', `/v1/ai/smeta/${uuid(2)}`)).status, 200);
  assert.equal((await made(OTHER, 'GET', '/v1/account/data')).items.find((i) => i.key === 'vacancies').count, 1);
  // Рейтинг мастера сохраняется, а на открытой странице этой приёмки больше нет.
  const contractor = Object.values(JSON.parse(fs.readFileSync(path.join(server.dir, 'contractors.json'), 'utf8')))[0];
  assert.deepEqual([contractor.reviews.length, contractor.reviews[0].ok, contractor.reviews[0].publish], [1, 9, false]);

  // Учёт: суммы те же, покупка с номером платежа — под случайным именем, одним и тем же везде.
  const ledger = fs.readFileSync(path.join(server.dir, 'billing-ledger.log'), 'utf8').trim().split('\n').map(JSON.parse);
  const bought = ledger.find((e) => e.ref === 'as:900');
  assert.match(bought.installId, /^erased-[0-9a-f]{18}$/);
  assert.deepEqual([...new Set(ledger.map((e) => e.installId))].sort(), [OTHER, bought.installId]);
  assert.deepEqual(ledger.find((e) => e.op === 'm1'), { at: seeded['billing-ledger.log'].split('\n')[3].match(/"at":"([^"]+)/)[1], installId: bought.installId, type: 'charge', kind: 'smeta', credits: -30, balance: 140, op: 'm1' });
  assert.equal(ledger.find((e) => e.op === 'o1').title, 'Чужой дом');
  await server.stop();
  const billing = JSON.parse(fs.readFileSync(path.join(server.dir, 'billing.json'), 'utf8'));
  assert.equal(billing.refs['as:900'].installId, bought.installId);
  assert.deepEqual(billing.refs['as:900'].rest.monthly.left, 10, 'оставшиеся месяцы годовой ждут этот Apple ID');
  assert.deepEqual([billing.erasing, Object.keys(billing.accounts)], [{}, [OTHER]]);
  assert.equal(fs.readFileSync(path.join(server.dir, 'costs.log'), 'utf8').trim().split('\n').length >= 2, true);

  // Повторить можно; тот же номер снова — чистый аккаунт без второго подарка.
  await server.restart();
  assert.deepEqual((await made(ME, 'POST', '/v1/account/delete', { confirm: true })).deleted, []);
  const again = await made(ME, 'GET', '/v1/billing/me');
  assert.deepEqual([again.credits, again.plan, again.welcomePending], [0, null, false]);
});

test('чужие общие объекты «Удалить данные» не меняет, каким бы номером ни назвались', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', DISK_MIN_FREE_MB: '0' } });
  const object = '9c1f0d5e-3b7a-4c8e-9f21-5a6b7c8d9e0f'.toUpperCase();
  const workspace = { id: object, paymentContractSum: 1_200_000, rooms: [{ id: uuid(5), name: 'Кухня', note: uuid(5) }] };
  const { code } = (await server.api(OTHER, 'POST', '/v1/objects', { workspace })).body;
  const file = path.join(server.dir, 'objects', `${code}.json`), kept = () => JSON.parse(fs.readFileSync(file, 'utf8')).workspace;
  // Имя поля вместо номера установки: приложение такого не шлёт.
  for (const name of ['paymentContractSum', 'constructionStages']) assert.equal((await server.api(name, 'POST', '/v1/account/delete', { confirm: true })).status, 400);
  // Номер объекта и номер комнаты — UUID, но это не след установки.
  for (const name of [object, uuid(5)]) assert.equal((await server.api(name, 'POST', '/v1/account/delete', { confirm: true })).status, 200);
  assert.deepEqual(kept(), workspace);
  // Участник уходит — из записи пропадает только он.
  await server.api(ME, 'GET', `/v1/objects/${code}`);
  assert.equal((await server.api(ME, 'POST', '/v1/account/delete', { confirm: true })).status, 200);
  assert.deepEqual(kept(), workspace);
  assert.deepEqual(holding(server.dir, ME), []);
  assert.equal((await server.api(OTHER, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace })).status, 200, 'хозяин сохраняет, как прежде');
  // Тело «null» — отказ, а не ошибка сервера.
  assert.equal((await server.api(ME, 'POST', '/v1/account/delete', 'null')).status, 400);
});

test('подлинность уже подтверждали — удалить может только само приложение', async (t) => {
  const server = await startServer(t, { files: seeded, env: { BILLING_ENABLED: '1' } });
  const refused = await server.api(ME, 'POST', '/v1/account/delete', { confirm: true });
  assert.deepEqual([refused.status, refused.body.attest], [401, true]);
  assert.equal(holding(server.dir, 'Секретная дача').length > 3, true);
  // Старое приложение или iPhone без App Attest (ключа у сервера нет) — как у остальных запросов мягкого режима.
  assert.equal((await server.api(install(9), 'POST', '/v1/account/delete', { confirm: true })).status, 200);
  assert.equal((await server.api(install(9), 'GET', '/v1/account/other')).status, 404);
});

test('сервер остановили посреди удаления — при запуске журналы дописываются', async (t) => {
  const billing = structuredClone(seeded['billing.json']);
  delete billing.accounts[ME];
  billing.refs['as:900'].installId = 'erased-000000000000000001';
  billing.chains = {}; billing.devGift = {};
  billing.erasing = { [ME]: 'erased-000000000000000001' };
  const server = await startServer(t, { files: { 'billing.json': billing, 'billing-ledger.log': seeded['billing-ledger.log'], 'costs.log': seeded['costs.log'] } });
  for (let i = 0; i < 100 && holding(server.dir, ME).length; i += 1) await new Promise((r) => setTimeout(r, 20));
  assert.deepEqual(holding(server.dir, ME), []);
});

test('журнал переписывается, пока его дописывают, — ни одна строка не теряется', async () => {
  const { rewriteLog } = await import('../src/files.js');
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'rewrite-')), 'big.log');
  const row = (i) => JSON.stringify({ i, text: 'Стяжка пола '.repeat(8), who: i % 2 ? 'a' : 'b' });
  fs.writeFileSync(file, `${Array.from({ length: 30_000 }, (_, i) => row(i)).join('\n')}\n`);
  let i = 30_000;
  const timer = setInterval(() => { for (let k = 0; k < 50; k += 1) fs.appendFileSync(file, `${row(i++)}\n`); }, 1);
  const clean = (text) => (text.includes('"who":"a"') ? text.replace('"who":"a"', '"who":"x"') : text);
  await Promise.all([rewriteLog(file, clean), rewriteLog(file, (text) => (text.includes('"i":7,') ? null : text))]);
  clearInterval(timer);
  const rows = fs.readFileSync(file, 'utf8').trim().split('\n').map(JSON.parse);
  assert.deepEqual(rows.map((r) => r.i), Array.from({ length: i }, (_, n) => n).filter((n) => n !== 7));
  assert.ok(i > 30_000, 'дописывали во время работы');
  assert.ok(rows.slice(0, 30_000).every((r) => r.who !== 'a'));
  assert.deepEqual(fs.readdirSync(path.dirname(file)), ['big.log']);
  await rewriteLog(path.join(path.dirname(file), 'нет.log'), clean);
});
