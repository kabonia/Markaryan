// «Удалить данные», пока задания ещё идут: они останавливаются, ничего больше не пишут, очередь едет дальше. И то, что после
// удаления: подписка находится на следующей установке, подарок второй раз не приходит, менеджер удаляет по просьбе.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.BILLING_ENABLED = '1';
process.env.SUPPORT_ADMIN_KEY = 'admin-key-for-erase-tests';
const tmp = (name) => fs.mkdtempSync(path.join(os.tmpdir(), `${name}-`));
const { config } = await import('../src/config.js');
config.dataDir = tmp('erase-jobs');
const billing = await import('../src/billing.js');
const payments = await import('../src/payments.js');
const smeta = await import('../src/smeta.js');
const photo3d = await import('../src/photo3d.js');
const media = await import('../src/media.js');
const cad = await import('../src/cad.js');
const scans = await import('../src/house-scans.js');
const support = await import('../src/support.js');
const erase = await import('../src/erase.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000, 7)]);
const until = async (check, what = 'не дождались') => { for (let i = 0; i < 400; i += 1) { if (check()) return; await new Promise((r) => setTimeout(r, 10)); } throw new Error(what); };
const files = (folder) => { try { return fs.readdirSync(path.join(config.dataDir, folder), { recursive: true }); } catch { return []; } };
const has = (needle) => fs.readdirSync(config.dataDir, { recursive: true, withFileTypes: true }).filter((e) => e.isFile()).map((e) => path.join(e.parentPath, e.name))
  .filter((file) => fs.readFileSync(file, 'latin1').includes(needle));

test('смета считается, а человек удалил данные: ИИ больше не зовём, на диске ничего', async (t) => {
  let release, calls = 0;
  const waiting = new Promise((resolve) => { release = resolve; });
  smeta.setAgents({ json: async ({ name }) => { calls += 1; if (name === 'triage') return { pages: [{ sheet: 1, kind: 'drawing', useful: true, positions: 8 }] }; await waiting; return { items: [], facts: [] }; } });
  t.after(() => smeta.setAgents());
  const me = ID(1);
  billing.account(me).credits = 50;
  const paid = billing.chargeCall(me, 'smeta', { pages: 1 });
  const job = smeta.create({ title: 'Секретная дача', docs: [{ name: 'А.pdf', pages: [{ image: 'x'.repeat(200) }] }] }, me, paid);
  await until(() => calls >= 2);
  assert.equal(smeta.status(job.id, me).status, 'running');
  await erase.run(me);
  assert.throws(() => smeta.status(job.id, me), /не найдена/);
  const before = calls;
  release();
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(calls <= before + 1, `после удаления ИИ звали ещё ${calls - before} раз`);
  assert.deepEqual([files('smeta-jobs'), files('smeta-inputs'), files('smeta-stages')], [[], [], []]);
  // Фоновая запись балансов, начатая до удаления, ещё убирает свой временный файл — дождаться, а не ловить его на середине.
  await until(() => !has(me).some((file) => file.endsWith('.tmp')), 'временный файл с данными остался на диске');
  assert.deepEqual(has(me), []);
  assert.equal(billing.isErased(me), true, 'возврат за остановленную смету не завёл аккаунт заново');
});

test('видеокарта: идущее задание останавливается, ждущее уходит из очереди, чужое считается дальше', async () => {
  for (const [module, make] of [
    [photo3d, (id) => { const job = photo3d.create(id); for (let n = 0; n < 12; n += 1) photo3d.addImage(id, job.id, n, jpeg); return job.id; }],
    [media, (id) => { const job = media.create(id, 'enhance', {}); media.addFrame(id, job.id, 0, jpeg); return job.id; }],
  ]) {
    const asked = new Map();
    let hold = true;
    module.setTransport({
      put: async () => {}, run: async () => {}, clean: async () => {},
      status: async (id) => { asked.set(id, (asked.get(id) || 0) + 1); return hold ? { stage: 'work', progress: 0.5 } : { stage: 'done', progress: 1 }; },
      get: async (_, file) => fs.writeFileSync(file, Buffer.concat([Buffer.from('PK'), Buffer.alloc(100)])),
      fetch: async (_, __, file) => fs.writeFileSync(file, jpeg),
    }, 2);
    const [me, other] = [ID(2), ID(3)];
    const [running, waiting, theirs] = [make(me), make(me), make(other)];
    for (const [who, id] of [[me, running], [me, waiting], [other, theirs]]) module.start(who, id, 1);
    await until(() => asked.get(running) > 1);
    assert.equal(module.forgetInstall(me, { dry: true }), 2);
    assert.equal(module.status(me, running).status, 'processing', 'подсчёт ничего не трогает');
    assert.equal(module.forgetInstall(me), 2);
    hold = false;
    await module.idle();
    assert.equal(module.status(other, theirs).status, 'done');
    assert.equal(asked.has(waiting), false);
    assert.deepEqual(files(module === photo3d ? 'photo3d' : 'media').filter((name) => !name.includes('/')), [theirs]);
    module.setTransport(null);
  }
});

test('обработчики дома и чертежей: процесс останавливается, папка исчезает, следующий в очереди идёт', { skip: process.platform === 'win32' }, async (t) => {
  // «Обработчик» — скрипт: отмечает, что начал, и долго работает; второму хватает мгновения.
  const bin = path.join(tmp('worker'), 'python');
  fs.writeFileSync(bin, '#!/bin/sh\nfor a in "$@"; do case "$a" in */plan.json|*/scan.zip) d=$(dirname "$a");; esac; done\nmkdir -p "$d/out" "$d/result"; echo $$ > "$d/started"\n[ -f "$d/quick" ] && exit 1\nexec sleep 30\n', { mode: 0o755 });
  const env = { CAD_WORKER_PYTHON: bin, CAD_WORKER_DIR: path.dirname(bin), CAD_WORKER_SYSTEMD: 'off', HOUSE_WORKER_PYTHON: bin, HOUSE_WORKER_DIR: path.dirname(bin), HOUSE_WORKER_SYSTEMD: 'off' };
  Object.assign(process.env, env);
  t.after(() => { for (const name of Object.keys(env)) delete process.env[name]; });
  const [me, other] = [ID(4), ID(5)];
  const plan = JSON.parse(fs.readFileSync(new URL('../../cad-worker/tests/plans/two_rooms.json', import.meta.url), 'utf8'));
  const zip = Buffer.alloc(500, 1);
  const scan = async (who) => { const { id } = scans.create({ bytes: zip.length, manifest: { lidar: true } }, who); await scans.putPart([zip], id, 0, who); return id; };
  const cases = [
    { folder: 'cad-jobs', forget: cad.forgetInstall, make: async (who) => cad.create({ plan, formats: ['ifc'] }, who).id, launch: async () => {}, status: cad.status },
    { folder: 'house-scans', forget: scans.forgetInstall, make: scan, launch: (id, who) => scans.complete(id, who), status: scans.status },
  ];
  for (const { folder, forget, make, launch, status } of cases) {
    const [mine, theirs] = [await make(me), await make(other)];
    const dir = (id) => path.join(config.dataDir, folder, id);
    fs.writeFileSync(path.join(dir(theirs), 'quick'), '');
    await launch(mine, me); await launch(theirs, other);
    // Файл появляется раньше, чем в нём номер процесса: пустой дал бы 0, а это уже не обработчик.
    const started = () => { try { return Number(fs.readFileSync(path.join(dir(mine), 'started'), 'utf8')); } catch { return 0; } };
    await until(() => started() > 0, `${folder}: не начался`);
    const pid = started();
    assert.equal(status(theirs, other).queuePosition, 1);
    assert.equal(forget(me), 1);
    await until(() => status(theirs, other).status === 'failed', `${folder}: очередь стоит`);
    assert.equal(fs.existsSync(dir(mine)), false);
    const gone = () => { try { process.kill(pid, 0); return false; } catch (error) { return error.code === 'ESRCH'; } };
    await until(gone, `${folder}: процесс ещё работает`);
  }
});

const tx = (token, id, o = {}) => ({ bundleId: 'com.sochiart.markaryan', environment: 'Production', productId: 'smetapro.pro.yearly2', transactionId: id, originalTransactionId: `chain-${id.split('-')[0]}`,
  appAccountToken: token.toLowerCase(), appTransactionId: '704000000000009', purchaseDate: Date.now(), expiresDate: Date.now() + 365 * DAY, transactionReason: 'PURCHASE', ...o });
const genuine = { attested: true };

test('после удаления: годовая подписка и её оставшиеся месяцы — следующей установке, подарок — нет, возврат денег сходится', async () => {
  const [old, next] = [ID(6), ID(7)];
  const person = '704000000000009';
  billing.me(old, { ip: '9.9.9.1', attested: true, person });
  payments.applyAppleTransaction(old, tx(old, 'y-1'), { ...genuine, person });
  assert.equal(billing.account(old).credits, 90);
  assert.equal(billing.account(old).plan.monthly.left, 11);
  await erase.run(old);
  assert.equal(billing.isKnown(old), false);

  // Продление пришло, пока у этого Apple ID приложения нет: период ждёт.
  assert.equal(payments.applyNotice(tx(old, 'y-2', { transactionReason: 'RENEWAL', expiresDate: Date.now() + 730 * DAY })).status, 'waiting');
  assert.equal(billing.isKnown(old), false, 'продление не заводит удалённый аккаунт заново');

  billing.me(next, { ip: '9.9.9.2', attested: true, person });
  assert.equal(billing.account(next).credits, 0, 'подарок этому человеку уже был');
  payments.applyAppleTransaction(next, tx(old, 'y-2', { transactionReason: 'RENEWAL', expiresDate: Date.now() + 730 * DAY }), { ...genuine, person });
  const plan = billing.me(next).plan;
  assert.equal(plan.id, 'pro');
  assert.equal(billing.account(next).credits, 80, 'кредиты периода, который ждал');
  // Деньги за первый год вернули: у стёртой установки брать нечего, новая не страдает.
  assert.equal(billing.revoke('as:y-1', 'appstore').status, 'revoked');
  assert.equal(billing.account(next).credits, 80);
  // Прежний номер вернулся (старый архив iPhone): чистый аккаунт, подарка нет.
  billing.me(old, { ip: '9.9.9.3', attested: true });
  assert.equal(billing.account(old).credits, 0);
});

test('деньги за период, который ждал человека, вернули — вместе с периодом приходит и возврат', async () => {
  const [old, next] = [ID(13), ID(14)], person = '704000000000013';
  const mine = (id, o = {}) => tx(old, id, { appTransactionId: person, ...o });
  billing.me(old, { ip: '9.9.9.8', attested: true, person });
  payments.applyAppleTransaction(old, mine('w-1'), { ...genuine, person });
  await erase.run(old);
  const year = (n) => ({ transactionReason: 'RENEWAL', expiresDate: Date.now() + n * 365 * DAY });
  assert.equal(payments.applyNotice(mine('w-2', year(2))).status, 'waiting');
  assert.equal(billing.revoke('as:w-2', 'appstore').status, 'waiting');
  assert.equal(payments.applyNotice(mine('w-2', year(2))).status, 'waiting', 'то же уведомление ещё раз ничего не меняет');
  billing.me(next, { ip: '9.9.9.9', attested: true, person });
  const before = billing.account(next).credits;
  payments.applyAppleTransaction(next, mine('w-3', year(3)), { ...genuine, person });
  assert.equal(billing.account(next).credits, before + 80, 'кредиты — только за оплаченный период');
  assert.equal(billing.revoke('as:w-2', 'appstore').status, 'unknown', 'второй раз за тот же период не вычесть');
  assert.equal(billing.me(next).plan.id, 'pro');
});

test('удалили посреди оплаченного года — следующая установка получает тариф и остальные месяцы, а уже полученные кредиты второй раз — нет', async () => {
  const [old, next] = [ID(11), ID(12)];
  billing.me(old, { ip: '9.9.9.6', attested: true });
  payments.applyAppleTransaction(old, tx(old, 'z-1', { appTransactionId: '704000000000011' }), genuine);
  await erase.run(old);
  billing.me(next, { ip: '9.9.9.7', attested: true });
  const before = billing.account(next).credits;
  payments.applyAppleTransaction(next, tx(old, 'z-1', { appTransactionId: '704000000000011' }), genuine);
  const { plan, credits } = billing.account(next);
  assert.deepEqual([plan.id, plan.monthly.left, credits], ['pro', 11, before]);
  plan.monthly.next = new Date(Date.now() - 1000).toISOString();
  assert.equal(billing.me(next).credits, before + 80);
});

test('удаление не даёт второй бесплатной квоты за тот же день, а подарок, который ещё не пришёл, остаётся за человеком', async () => {
  const [used, waiting] = [ID(8), ID(9)];
  billing.me(used, { ip: '9.9.9.4', attested: true });
  for (let i = 0; i < 20; i += 1) billing.charge(used, 'helper', {}, '', { attested: true });
  await erase.run(used);
  assert.equal(billing.me(used, { attested: true }).freeUsed.helper, 20);
  billing.me(waiting, { ip: '9.9.9.5' }); // подлинность ещё не подтвердилась — подарок ждёт
  await erase.run(waiting);
  assert.equal(billing.me(waiting, { ip: '9.9.9.5', attested: true }).credits, 10);
});

test('менеджер удаляет данные по просьбе: только с номером обращения; человеку команда не уходит', async () => {
  support.reset();
  support.onErase((id) => erase.run(id));
  const me = ID(10), key = process.env.SUPPORT_ADMIN_KEY;
  billing.account(me).credits = 5;
  const ticket = await support.create(me, { text: 'Удалите мои данные, пожалуйста', photo: jpeg.toString('base64') });
  const req = { headers: { authorization: `Basic ${Buffer.from(`admin:${key}`).toString('base64')}` } };
  const page = (form) => support.admin(req, `/support/admin/${ticket.number}`, '1.1.1.1', form && new URLSearchParams(form));
  const token = /name="token" value="([^"]+)"/.exec((await page()).body)[1];
  for (const text of ['/удалить', '/удалить 5', `/удалить ${ticket.number} и ещё`, `/удалить${ticket.number + 1}`]) {
    const answer = await page({ token, text });
    assert.match(answer.body, new RegExp(`/удалить ${ticket.number}`), text);
    assert.equal(support.list(me).tickets[0].messages.length, 1, `${text}: ничего не ушло и не удалилось`);
  }
  const done = await page({ token, text: `/удалить №${ticket.number}` });
  assert.match(done.body, /все данные человека удалены/);
  assert.match(done.body, /<h2>Обращения<\/h2>/);
  assert.deepEqual([support.list(me).tickets, billing.isKnown(me), files('support-photos'), has(me)], [[], false, [], []]);
});
