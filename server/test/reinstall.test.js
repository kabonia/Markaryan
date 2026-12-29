// После «Удалить аккаунт» и на новом iPhone номер установки другой, а Apple ID тот же: подписка находится сама, кредиты
// каждого периода — один раз, подарок новичку — один на человека. Новый телефон, второе устройство и семья — без потерь.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.BILLING_ENABLED = '1';
const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'reinstall-'));
const billing = await import('../src/billing.js');
const payments = await import('../src/payments.js');
const people = await import('../src/people.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;
const file = () => path.join(config.dataDir, 'billing.json');
const saved = () => { billing.flush(); return JSON.parse(fs.readFileSync(file(), 'utf8')); };
/** Чистая папка данных: каждый случай — с начала. */
const fresh = (data) => {
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'reinstall-'));
  if (data) fs.writeFileSync(file(), JSON.stringify(data));
  billing.reload();
};
let day = 0;
const tx = (token, id, o = {}) => ({ bundleId: 'com.sochiart.markaryan', environment: 'Production', productId: 'smetapro.pro.monthly2', transactionId: id, originalTransactionId: `chain-${id.split('-')[0]}`,
  appAccountToken: token.toLowerCase(), appTransactionId: '704000000000001', purchaseDate: Date.now(), expiresDate: Date.now() + 30 * DAY, transactionReason: 'PURCHASE', ...o });
const renewal = (token, id, n = 1, o = {}) => tx(token, id, { transactionReason: 'RENEWAL', expiresDate: Date.now() + (30 + 30 * n) * DAY, ...o });
const real = { attested: true };
const credits = (id) => billing.account(id).credits;
/** Приложение открыли: баланс и текущие подписки Apple ID. */
const open = (id, list = [], options = real) => { billing.me(id, { ip: `9.9.9.${day += 1}`, attested: options.attested }); return list.map((t) => payments.applyAppleTransaction(id, t, options)); };
const wait = () => new Promise((r) => setTimeout(r, 5));

test('подписка идёт за Apple ID: на новой установке видна, следующие периоды — ей, кредиты за период — один раз', async () => {
  fresh();
  const [A, B] = [ID(1), ID(2)];
  open(A, [tx(A, 'm-1')]);
  assert.equal(credits(A), 110);
  await wait();
  const [found] = open(B, [tx(A, 'm-1')]);
  assert.deepEqual([found.status, found.moved, found.duplicate], ['ok', true, true]);
  assert.equal(billing.me(B).plan.id, 'pro');
  assert.equal(credits(B), 10, 'этот период уже оплачен кредитами — второй раз не даём');
  assert.equal(open(B, [tx(A, 'm-1')])[0].moved, undefined, 'повтор ничего не меняет');

  await wait();
  assert.equal(payments.applyNotice(renewal(A, 'm-2')).status, 'ok');
  assert.deepEqual([credits(A), credits(B)], [110, 110]);
  assert.equal(payments.applyNotice(renewal(A, 'm-2')).duplicate, true);
  open(B, [renewal(A, 'm-2')]);
  assert.deepEqual([credits(A), credits(B)], [110, 110]);
  assert.ok(Date.parse(billing.me(B).plan.until) > Date.now() + 50 * DAY);
  // Продление принесло само приложение (уведомления не было) — то же самое.
  open(B, [renewal(A, 'm-3', 2)]);
  assert.deepEqual([credits(A), credits(B)], [110, 210]);
});

test('два устройства одного человека: тариф виден на обоих, кредиты — там, где подписку оформили и пользуются', async () => {
  fresh();
  const [phone, tablet] = [ID(14), ID(15)];
  open(phone, [tx(phone, 'd-1')]);
  await wait();
  open(tablet, [tx(phone, 'd-1')]);
  assert.equal(billing.me(tablet).plan.id, 'pro');
  await wait();
  open(phone, [tx(phone, 'd-1')]); // телефон в деле — подписка снова за ним
  await wait();
  open(tablet, [tx(phone, 'd-1')]);
  payments.applyNotice(renewal(phone, 'd-2'));
  open(tablet, [renewal(phone, 'd-2')]);
  assert.deepEqual([credits(phone), credits(tablet)], [210, 10]);
  assert.ok(Date.parse(billing.me(tablet).plan.until) > Date.now() + 50 * DAY, 'новый срок виден и на планшете');
  // Телефон молчит две недели — периоды там, где человек сейчас; то, что телефон не застал, — тоже.
  const quiet = (id, days) => { const acc = billing.account(id); acc.seenAt = Date.now() - days * DAY; acc.createdAt = new Date(acc.seenAt).toISOString(); };
  const data = saved();
  data.chains['as:chain-d'].installs[tablet] = Date.now() - 100 * DAY; // планшет у человека давно
  data.refs['as:d-1'].at = new Date(Date.now() - 40 * DAY).toISOString();
  fs.writeFileSync(file(), JSON.stringify(data));
  billing.reload();
  quiet(phone, 13);
  assert.equal(open(tablet, [renewal(phone, 'd-2')])[0].moved, undefined);
  quiet(phone, 15);
  assert.equal(open(tablet, [renewal(phone, 'd-2')])[0].moved, true);
  assert.deepEqual([credits(phone), credits(tablet)], [110, 110]);
  // «Восстановить покупки» — человек сам сказал, где подписка нужна: дальше она там, даже если открыть старый телефон.
  open(phone, [renewal(phone, 'd-2')]);
  open(tablet, [renewal(phone, 'd-2')], { attested: true, here: true });
  open(phone, [renewal(phone, 'd-2')]);
  await wait();
  payments.applyNotice(renewal(phone, 'd-3', 2));
  await wait();
  open(tablet, [renewal(phone, 'd-3', 2)]);
  assert.deepEqual([credits(phone), credits(tablet)], [110, 210]);
  // Новая покупка — тому устройству, где её сделали.
  payments.applyNotice(tx(phone, 'd-4', { productId: 'smetapro.business.monthly2', expiresDate: Date.now() + 91 * DAY }));
  assert.equal(credits(phone), 470);
});

test('вышли из аккаунта: подписка остаётся ему, пока её не восстановят на этом телефоне', () => {
  fresh();
  const [phone, second] = [ID(40), ID(41)], mail = { kind: 'email', value: 'anna@mail.ru', shown: 'an•••@mail.ru' };
  open(phone, [tx(phone, 'l-1')]);
  people.enter(phone, mail);
  people.enter(second, mail);
  const account = people.idFor(phone);
  people.leave(phone);
  const guest = people.idFor(phone);
  open(guest, [tx(phone, 'l-1')]);
  payments.applyNotice(renewal(phone, 'l-2'));
  open(guest, [renewal(phone, 'l-2')]);
  assert.deepEqual([credits(account), credits(guest), billing.me(guest).plan.id], [210, 0, 'pro']);
  // Восстановили здесь: вместе с подпиской — и период, которого в аккаунте ещё не видели.
  open(guest, [renewal(phone, 'l-2')], { attested: true, here: true });
  payments.applyNotice(renewal(phone, 'l-3', 2));
  assert.deepEqual([credits(account), credits(guest)], [110, 200]);
});

test('продление пришло, пока приложение не открывали: кредиты — на ту установку, где человек сейчас', async () => {
  fresh();
  const [A, B, C] = [ID(3), ID(4), ID(5)];
  open(A, [tx(A, 'u-1')]);
  billing.charge(A, 'json');
  await wait();
  payments.applyNotice(renewal(A, 'u-2'));
  await wait();
  assert.equal(credits(A), 203);
  open(B, [renewal(A, 'u-2')]);
  assert.deepEqual([credits(A), credits(B)], [103, 110], 'непрочитанный период перешёл, прежний остаток — на месте');
  const rows = billing.operations(B).operations;
  assert.ok(rows.some((r) => r.kind === 'moved' && r.credits === 100 && r.title === 'Подписка перенесена сюда'));
  // Дальше не гуляют: на B человек их уже видел.
  await wait();
  open(C, [renewal(A, 'u-2')]);
  assert.deepEqual([credits(B), credits(C)], [110, 10]);
  // Деньги за период вернули — забираем там, где кредиты сейчас.
  billing.revoke('as:u-2', 'appstore');
  assert.deepEqual([credits(A), credits(B)], [103, 10]);
  assert.equal(billing.me(C).plan, null, 'и тариф заканчивается у того, кому подписка перешла');
});

test('годовая: ежемесячные кредиты приходят туда, где подписка, — каждый месяц один раз и без остановки функций', async () => {
  fresh();
  const [A, B] = [ID(6), ID(7)];
  const year = tx(A, 'y-1', { productId: 'smetapro.pro.yearly2', expiresDate: Date.now() + 365 * DAY });
  open(A, [year]);
  assert.equal(credits(A), 90);
  await wait();
  open(B, [year]);
  assert.equal(billing.account(A).plan.monthly, undefined);
  const plan = billing.account(B).plan;
  assert.equal(plan.monthly.left, 11);
  for (let i = 0; i < 11; i += 1) { plan.monthly.next = new Date(Date.now() - 1).toISOString(); billing.monthlyTopUp(B); }
  assert.deepEqual([credits(A), credits(B)], [90, 10 + 11 * 80]);
  // За этими кредитами стоит покупка: функции на них работают до конца.
  billing.spent(B, (11 * 80 * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST);
  assert.equal(billing.isOverdrawn(B), false);
  // Возврат денег за год: у каждой установки — её часть.
  billing.revoke('as:y-1', 'appstore');
  assert.deepEqual([credits(A), credits(B)], [10, 10]);
  assert.equal(billing.me(B).plan, null);
});

test('чужое не взять: разовая покупка — её установке, подписка — только подлинному приложению с тем же Apple ID', () => {
  fresh();
  const [A, B] = [ID(8), ID(9)];
  open(A, [tx(A, 'x-1')]);
  billing.me(B, real);
  const refused = (t, options) => assert.throws(() => payments.applyAppleTransaction(B, t, options), (e) => e.status === 403 && /другого аккаунта/.test(e.message));
  refused(tx(A, 'c-1', { productId: 'smetapro.v2.credits.100', originalTransactionId: 'c-1', expiresDate: undefined }), real);
  refused(tx(A, 'x-1'), { attested: false });
  refused(tx(A, 'x-1'), { attested: true, person: '704000000000999' });
  assert.equal(credits(B), 10);
  // Покупатель удалил аккаунт до того, как покупка дошла до сервера: она не пропадает.
  const lost = tx(ID(99), 'c-2', { productId: 'smetapro.v2.credits.100', originalTransactionId: 'c-2', expiresDate: undefined });
  assert.equal(payments.applyAppleTransaction(B, lost, { attested: false }).status, 'ok');
  assert.equal(payments.applyAppleTransaction(B, lost, { attested: false }).duplicate, true);
  assert.equal(credits(B), 110);
});

test('подписка с сайта дольше — остаётся на экране; тестовая настоящую не заменяет и заново кредитов не даёт', async (t) => {
  fresh();
  const hidden = [...billing.HIDDEN_PRODUCTS];
  billing.HIDDEN_PRODUCTS.clear();
  t.after(() => hidden.forEach((id) => billing.HIDDEN_PRODUCTS.add(id)));
  const [A, B, C] = [ID(10), ID(11), ID(12)];
  open(A, [tx(A, 's-1')]);
  billing.grant(B, 'pro_year', 'yookassa', 'yk:long');
  await wait();
  open(B, [tx(A, 's-1')]);
  assert.equal(billing.me(B).plan.source, 'yookassa');
  assert.equal(billing.account(B).plan.monthly.left, 11, 'ежемесячные кредиты сайта не потеряны');

  const test1 = tx(C, 'z-1', { environment: 'Sandbox', expiresDate: Date.now() + DAY });
  open(C, [test1]);
  const got = credits(C);
  assert.equal(got, 110);
  const D = ID(13);
  await wait();
  open(D, [test1]);
  assert.equal(billing.me(D).plan.sandbox, true, 'проверяющий Apple видит «восстановлено»');
  payments.applyNotice(tx(C, 'z-2', { environment: 'Sandbox', transactionReason: 'RENEWAL', expiresDate: Date.now() + 2 * DAY }));
  assert.equal(credits(D), 10, 'продление тестовой подписки кредитов не даёт и на новой установке');
});

test('подарок новичку — один на человека: переустановка его не повторяет, семья и дом за одним адресом его получают', () => {
  fresh();
  const gift = (id, person, ip = '1.2.3.4') => { billing.me(id, { ip, attested: true, person }); return credits(id); };
  const me = '704000000000010';
  assert.equal(gift(ID(20), me), 10);
  assert.equal(gift(ID(21), me), 0, 'тот же Apple ID, новая установка');
  assert.equal(billing.account(ID(21)).welcomePending, false, 'и не обещаем');
  // За одним адресом — сколько угодно разных людей; неизвестных — как раньше, не больше десяти.
  for (let i = 0; i < 14; i += 1) assert.equal(gift(ID(30 + i), `70400000000${1000 + i}`), 10);
  const unknown = Array.from({ length: 12 }, (_, i) => gift(ID(50 + i)));
  assert.equal(unknown.filter((n) => n === 10).length, 10);
  // Не дали из‑за общего адреса, а новая версия приложения подтвердила человека — подарок его.
  assert.equal(gift(ID(61), '704000000005555'), 10);
  assert.equal(gift(ID(62), '704000000005555'), 0);
  // Прежняя версия: человек стал известен по покупке — на следующей установке подарка уже нет.
  assert.equal(gift(ID(70), null, '5.5.5.5'), 10);
  payments.applyAppleTransaction(ID(70), tx(ID(70), 'g-1', { appTransactionId: '704000000007777' }), real);
  assert.equal(gift(ID(71), '704000000007777', '5.5.5.6'), 0);
});

test('адреса и Apple ID — только отпечатками, прежний файл переводится при запуске, старое забывается', () => {
  const now = Date.now(), old = now - 40 * DAY;
  fresh({ accounts: {}, refs: {}, welcome: { '1.2.3.4': Array(10).fill(now - DAY), '4.4.4.4': [old], '': [now] }, devGift: { r: { count: 1, ips: { '1.2.3.4': 2 }, ids: {} } } });
  assert.equal(billing.me(ID(80), { ip: '1.2.3.4', attested: true }).credits, 0, 'предел по адресу помнит прежние подарки');
  billing.me(ID(81), { ip: '2a00:1fa0:4b2:7c10::/64', attested: true, person: '704000000008888' });
  const text = JSON.stringify(saved());
  assert.ok(!/1\\.2\\.3\\.4|4\\.4\\.4\\.4|2a00|704000000008888/.test(text), text.slice(0, 300));
  assert.equal(Object.keys(JSON.parse(text).welcome).length, 2, 'у старых записей срок вышел');
  const ledger = fs.readFileSync(path.join(config.dataDir, 'billing-ledger.log'), 'utf8');
  assert.ok(!/1\\.2\\.3\\.4|2a00/.test(ledger));
});

test('номер приложения на Apple ID берётся только из подписи Apple', () => {
  assert.equal(payments.appPerson(undefined), null);
  assert.equal(payments.appPerson('a.b.c'), null);
  assert.equal(payments.appPerson('pending'), null);
});

test('приложение ещё ждёт подтверждения от App Store — подарок придёт следующим запросом, а не вслепую', async (t) => {
  const { startServer } = await import('./with-server.js');
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off' } });
  const me = async (headers) => (await server.api(ID(90), 'GET', '/v1/billing/me', undefined, headers)).body;
  const first = await me({ 'X-App-Transaction': 'pending' });
  assert.deepEqual([first.credits, first.welcomePending], [0, true]);
  const second = await me();
  assert.deepEqual([second.credits, second.welcomePending], [10, false]);
  assert.equal((await me({ 'X-App-Transaction': 'not.a.signature' })).credits, 10);
});
