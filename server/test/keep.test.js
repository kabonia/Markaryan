// Файлы данных: повреждённый файл не заменяется пустым, копии — раз в сутки, старое и пустое убирается само.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const DAY = 86_400_000;
const mine = install(660), other = install(661);
const account = (credits, more = {}) => ({ code: `SP-AAAA-${String(credits).padStart(4, '0')}`, credits, createdAt: '2026-12-01T00:00:00.000Z', welcomePending: false, netRub: 0, costRub: 0, freeRub: 0, ...more });
const tmp = (t) => { const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'keep-')); t.after(() => fs.rmSync(dir, { recursive: true, force: true })); return dir; };

test('повреждённый файл балансов: берём копию и досчитываем по журналу, сам файл откладываем', async (t) => {
  const copied = Date.now() - 6 * 3_600_000;
  const line = (at, installId, balance) => JSON.stringify({ at: new Date(at).toISOString(), installId, type: 'charge', kind: 'json', credits: -1, balance });
  const server = await startServer(t, { env: { BILLING_ENABLED: '1' } });
  await server.stop();
  const put = (name, data) => fs.writeFileSync(path.join(server.dir, name), typeof data === 'string' ? data : JSON.stringify(data));
  put('billing.json', '{"accounts":{"00000000-0000-4000-8000-0000000006');
  put('billing.json.copy-2026-12-22', { accounts: { [mine]: account(120), [other]: account(40) }, refs: { 'yk:1': { installId: mine, credits: 100 } }, welcome: {} });
  put('billing-ledger.log', `${line(copied - DAY, other, 7)}\n${line(copied + 3_600_000, mine, 111)}\n${line(copied + 7_200_000, mine, 95)}\n`);
  fs.utimesSync(path.join(server.dir, 'billing.json.copy-2026-12-22'), copied / 1000, copied / 1000);
  await server.restart();
  const credits = async (id) => (await server.api(id, 'GET', '/v1/billing/me')).body.credits;
  assert.equal(await credits(mine), 95);
  assert.equal(await credits(other), 40);
  // Сразу упали и поднялись снова: восстановленное уже на диске.
  await server.stop('SIGKILL');
  await server.restart();
  assert.equal(await credits(mine), 95);
  const names = fs.readdirSync(server.dir);
  assert.ok(names.some((name) => name.startsWith('billing.json.damaged-')), names.join(' '));
  assert.match(server.log, /billing\.json/);
});

test('остановка сервера (обновление, перезапуск): последнее изменение баланса уже на диске', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1' } });
  assert.equal((await server.api(mine, 'GET', '/v1/billing/me')).status, 200); // завёлся аккаунт — запись в фоне, через 200 мс
  await server.stop(); // SIGTERM — так останавливает systemd
  assert.ok(Object.hasOwn(JSON.parse(fs.readFileSync(path.join(server.dir, 'billing.json'), 'utf8')).accounts, mine));
});

test('копия файла балансов — раз в сутки, не больше трёх', async (t) => {
  const { keepCopy, readState, renewCopies } = await import('../src/files.js');
  const dir = tmp(t), file = path.join(dir, 'state.json');
  keepCopy(file); // копировать ещё нечего
  for (const day of ['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04']) fs.writeFileSync(`${file}.copy-${day}`, '{"old":true}');
  fs.writeFileSync(file, '{"n":1}');
  renewCopies(file);
  const copies = () => fs.readdirSync(dir).filter((name) => name.includes('.copy-'));
  assert.equal(copies().length, 1);
  for (const day of ['2026-12-01', '2026-12-02', '2026-12-03']) fs.writeFileSync(`${file}.copy-${day}`, '{"old":true}');
  fs.writeFileSync(file, 'оборвано');
  const found = readState(file);
  assert.deepEqual(found.state, { n: 1 });
  assert.ok(Math.abs(found.from - Date.now()) < 60_000);
  assert.deepEqual(readState(path.join(dir, 'none.json')), { state: {} });
  assert.deepEqual(JSON.parse(fs.readFileSync(file, 'utf8')), { n: 1 }, 'исправное — сразу на место');
  fs.rmSync(file);
  assert.deepEqual(readState(file).state, { n: 1 }, 'файл пропал — тоже из копии');
  // Повреждены и файл, и копии — начинаем с пустого, но файлы остаются для разбора.
  for (const name of copies()) fs.writeFileSync(path.join(dir, name), '{');
  fs.writeFileSync(file, '');
  assert.deepEqual(readState(file), { state: {}, from: null });
  assert.equal(fs.readdirSync(dir).filter((name) => name.includes('.damaged-')).length, 2);
});

test('обращения: файл повреждён — из копии; спустя год после последнего письма — удаляются вместе с фото', async (t) => {
  const { config } = await import('../src/config.js');
  const support = await import('../src/support.js');
  const before = config.dataDir, dir = config.dataDir = tmp(t);
  t.after(() => { config.dataDir = before; support.reset(); });
  const ticket = (id, days) => ({ id, number: 1, installId: mine, topic: 'other', status: 'open', createdAt: new Date(Date.now() - days * DAY).toISOString(), updatedAt: new Date(Date.now() - days * DAY).toISOString(), messages: [] });
  const old = '11111111-1111-4111-8111-111111111111', fresh = '22222222-2222-4222-8222-222222222222';
  fs.writeFileSync(path.join(dir, 'support.json'), '{"tickets":');
  fs.writeFileSync(path.join(dir, 'support.json.copy-2026-12-22'), JSON.stringify({ tickets: { [old]: ticket(old, 366), [fresh]: ticket(fresh, 300) }, seq: 1002 }));
  fs.mkdirSync(path.join(dir, 'support-photos'));
  for (const id of [old, fresh]) fs.writeFileSync(path.join(dir, 'support-photos', `${id}-abcdef12.jpg`), 'x');
  support.reload();
  assert.equal(support.list(mine).tickets.length, 2);
  assert.equal(support.cleanup(), 1);
  assert.deepEqual(support.list(mine).tickets.map((x) => x.id), [fresh]);
  assert.deepEqual(fs.readdirSync(path.join(dir, 'support-photos')), [`${fresh}-abcdef12.jpg`]);
});

test('пустые аккаунты месяц без движения убираются, всё, где что‑то было, остаётся', async (t) => {
  const { config } = await import('../src/config.js');
  const billing = await import('../src/billing.js');
  const before = config.dataDir;
  config.dataDir = tmp(t);
  t.after(() => { billing.reset(); config.dataDir = before; });
  billing.reset();
  const long = new Date(Date.now() - 40 * DAY).toISOString();
  const make = (n, more) => Object.assign(billing.account(install(n)), { createdAt: long, seenAt: Date.parse(long) }, more);
  make(1); make(2, { credits: 5 }); make(3, { netRub: 100 }); make(4, { packs: { smeta: 1 } }); make(5, { welcomePending: false }); make(6, { plan: { id: 'pro', until: long } });
  make(7, { seenAt: Date.now() }); make(8, { trialAt: long }); make(9, { costRub: 3 }); make(10, { packs: { smeta: 0 }, freeUsed: { helper: 3 }, freeDay: '2026-11-01' });
  assert.equal(billing.dropEmpty(), 2);
  assert.deepEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map((n) => billing.isKnown(install(n))), [false, true, true, true, true, true, true, true, true, false]);
  // Человек вернулся: тот же номер аккаунта, подарок по‑прежнему ждёт.
  const again = billing.account(install(1));
  assert.equal(again.code, billing.codeFor(install(1)));
  assert.equal(again.welcomePending, true);
});

test('журнал ошибок не растёт без конца; счётчик согласий — без выдуманных видов', async (t) => {
  const { trimLog } = await import('../src/files.js');
  const file = path.join(tmp(t), 'reports.log');
  trimLog(file, 1000); // нет файла — нечего делать
  fs.writeFileSync(file, Array.from({ length: 200 }, (_, i) => JSON.stringify({ i, text: 'ошибка' })).join('\n') + '\n');
  trimLog(file, 1000);
  const lines = fs.readFileSync(file, 'utf8').trim().split('\n').map((line) => JSON.parse(line));
  assert.ok(fs.statSync(file).size <= 1000);
  assert.equal(lines.at(-1).i, 199);

  const server = await startServer(t);
  for (let i = 0; i < 80; i += 1) await server.api(install(900 + i), 'POST', '/v1/consent', { kind: `kind${i}`, version: 1, granted: true });
  const { days } = JSON.parse(fs.readFileSync(path.join(server.dir, 'consent.json'), 'utf8'));
  assert.ok(Object.keys(Object.values(days)[0]).length <= 40);
});

test('запись не вышла — повторяется через минуту, пока не получится: последняя, а не каждая', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  t.mock.method(console, 'error', () => {});
  const { surely } = await import('../src/files.js');
  let full = true;
  const done = [], write = (n) => () => { if (full) throw new Error('ENOSPC'); done.push(n); };
  surely('job', write(1));
  surely('job', write(2));
  surely('other', () => done.push('рядом'));
  t.mock.timers.tick(60_000);
  assert.deepEqual(done, ['рядом']);
  full = false;
  t.mock.timers.tick(60_000);
  assert.deepEqual(done, ['рядом', 2]);
  t.mock.timers.tick(600_000);
  assert.equal(done.length, 2);
});
