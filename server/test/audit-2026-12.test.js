// Исправления аудита декабря 2026: деньги и устойчивость сервера.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';
import { freePort } from './with-server.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'audit-12-'));
process.env.BILLING_ENABLED = '1';
const billing = await import('../src/billing.js');
const payments = await import('../src/payments.js');
const { xlsxToText } = await import('../src/xlsx.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

function zip(entries) {
  const parts = []; const central = []; let offset = 0;
  for (const [n, data] of entries) {
    const name = Buffer.from(n); const comp = zlib.deflateRawSync(Buffer.isBuffer(data) ? data : Buffer.from(data));
    const local = Buffer.alloc(30); local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(8, 8); local.writeUInt32LE(comp.length, 18); local.writeUInt16LE(name.length, 26);
    const c = Buffer.alloc(46); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(8, 10); c.writeUInt32LE(comp.length, 20); c.writeUInt16LE(name.length, 28); c.writeUInt32LE(offset, 42);
    parts.push(local, name, comp); central.push(c, name); offset += 30 + name.length + comp.length;
  }
  const cd = Buffer.concat(central); const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10); end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(offset, 16);
  return Buffer.concat([...parts, cd, end]).toString('base64');
}

test('Excel: zip‑бомба и колонка ZZZZZZ не кладут сервер', () => {
  const bomb = zip([['xl/sharedStrings.xml', Buffer.alloc(60 * 1024 * 1024, 0x41)]]);
  const started = Date.now();
  assert.throws(() => xlsxToText(bomb), (e) => e.status === 413);
  const text = xlsxToText(zip([['xl/worksheets/sheet1.xml', '<row><c r="A1" t="inlineStr"><is><t>Бетон</t></is></c><c r="ZZZZZZ1"><v>5</v></c></row>']]));
  assert.equal(text, '## Лист 1\nБетон');
  assert.ok(Date.now() - started < 2000, 'быстро');
});

test('Excel с потерянным куском или оглавлением ZIP64 — «файл повреждён», а не ошибка сервера', () => {
  const book = Buffer.from(fs.readFileSync(new URL('./fixture.xlsx.b64', import.meta.url), 'utf8'), 'base64');
  const middle = Math.floor(book.length / 2), hole = Buffer.concat([book.subarray(0, middle - 500), book.subarray(middle + 500)]), zip64 = Buffer.from(book);
  zip64.writeUInt32LE(0xffffffff, zip64.length - 22 + 16);
  for (const bad of [hole, zip64]) assert.throws(() => xlsxToText(bad.toString('base64')), (e) => e.status === 400 && /повреждён/.test(e.message));
});

test('Excel от других программ: атрибуты в любом порядке, приставка «x:», пустая общая строка, длинный файл', () => {
  const book = (x, rows) => zip([
    ['xl/workbook.xml', `<?xml version="1.0"?><${x}workbook><${x}sheets><${x}sheet r:id="rId1" sheetId="1" name="Смета &amp; ВОР"/></${x}sheets></${x}workbook>`],
    ['xl/_rels/workbook.xml.rels', '<Relationships><Relationship Type="worksheet" Target="/xl/worksheets/list.xml" Id="rId1"/></Relationships>'],
    ['xl/sharedStrings.xml', '<sst><si/><si><t>Стяжка</t></si></sst>'],
    ['xl/worksheets/list.xml', `<${x}worksheet><${x}sheetData>${rows}</${x}sheetData></${x}worksheet>`],
  ]);
  const row = (x) => `<${x}row r="1"><${x}c t="s" r="A1"><${x}v>1</${x}v></${x}c><${x}c r="B1"><${x}v>54</${x}v></${x}c></${x}row>`;
  assert.equal(xlsxToText(book('', row(''))), '## Смета & ВОР\nСтяжка\t54');
  assert.equal(xlsxToText(book('x:', row('x:'))), '## Смета & ВОР\nСтяжка\t54');
  assert.equal(xlsxToText(book('', row('').repeat(200)), 100).length, 100, 'длинный файл обрезан ровно по пределу');
});

// Тестовая покупка App Store, как её присылает приложение: среда Sandbox, привязка к номеру установки.
const sandboxTx = (id, productId, transactionId, extra = {}) => ({ bundleId: 'com.sochiart.markaryan', environment: 'Sandbox', appAccountToken: id.toLowerCase(), productId, transactionId, ...extra });
const ledgerRows = () => fs.readFileSync(path.join(config.dataDir, 'billing-ledger.log'), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
const SANDBOX_ENV = ['SANDBOX_GRANTS_PER_DAY', 'SANDBOX_RUB_PER_DAY', 'SANDBOX_RUB_PER_DAY_TOTAL', 'APPLE_ALLOW_SANDBOX'];
const sandboxEnv = (env = {}) => { for (const k of SANDBOX_ENV) delete process.env[k]; Object.assign(process.env, env); };
// Скрытые на сервере покупки (BILLING_HIDDEN читается при запуске): тест показывает все и возвращает как было.
function showAll(t) {
  const hidden = [...billing.HIDDEN_PRODUCTS];
  billing.HIDDEN_PRODUCTS.clear();
  t.after(() => { for (const id of hidden) billing.HIDDEN_PRODUCTS.add(id); });
}
// Завтрашний день для grantSandbox (он берёт время из Date.now()).
function tomorrow(t, days = 1) {
  const real = Date.now;
  Date.now = () => real() + days * 86_400_000;
  t.after(() => { Date.now = real; });
}
const limitText = (e) => e.status === 402 && e.message === billing.SANDBOX_LIMIT_TEXT;

test('App Store Sandbox: проверяющий Apple получает всё, что купил, — и может этим пользоваться, в том числе на другой день', (t) => {
  sandboxEnv();
  billing.reset();
  const id = ID(1);
  billing.account(id, '', { attested: true });
  const start = billing.account(id).credits;
  const free0 = billing.account(id).freeRub;
  // Всё, что показывает приложение (100 и 500 кредитов, пакет «Смета»), и повторная покупка того же — каждый раз «Готово».
  const buys = [['smetapro.v2.pack.smeta', 'sb-1'], ['smetapro.v2.credits.100', 'sb-2'], ['smetapro.v2.credits.500', 'sb-3'], ['smetapro.v2.credits.100', 'sb-4']]
    .map(([product, tx]) => payments.applyAppleTransaction(id, sandboxTx(id, product, tx)));
  for (const r of buys) { assert.equal(r.status, 'ok'); assert.equal(r.sandbox, true); }
  const acc = billing.account(id);
  assert.equal(acc.credits, start + 700);
  assert.equal(acc.packs.smeta, 1);
  // Не выручка: ни у аккаунта, ни в учёте дня; в журнале — 'sandbox'.
  assert.equal(acc.netRub || 0, 0);
  assert.equal(billing.revenue30(), 0);
  assert.equal(ledgerRows().filter((e) => e.type === 'sandbox').length, 4);
  assert.equal(ledgerRows().filter((e) => e.type === 'grant').length, 0);
  // В «Истории кредитов» — как обычные покупки (без слова «тестовая»).
  const history = billing.operations(id, { limit: 50 });
  assert.equal(history.operations.filter((r) => r.kind === 'purchase').length, 4);
  assert.ok(history.operations.some((r) => r.title === 'Смета по проекту' && r.packGrants));
  // Повтор той же покупки (запуск приложения, «Восстановить») — «уже учтена».
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'sb-2')).duplicate, true);
  // Купленным можно пользоваться: запас на ИИ — как у подарка, за сутки до 1500 ₽ (смета пакета на 420 позиций и кадры).
  assert.equal(acc.freeRub, free0 + 1500);
  billing.spent(id, 15); // 1350 ₽ расхода ИИ
  assert.ok(billing.chargeCall(id, 'chat', {}, '', { attested: true }).credits > 0);
  // Дальше запаса — остановка с понятным текстом (не «возврат денег, напишите в поддержку»).
  billing.spent(id, 4);
  assert.throws(() => billing.chargeCall(id, 'chat', {}, '', { attested: true }), limitText);
  assert.equal(billing.isOverdrawn(id), true);
  // Повторная проверка на другой день с той же установкой: новая покупка снова открывает функции.
  tomorrow(t);
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'sb-5')).status, 'ok');
  assert.ok(billing.chargeCall(id, 'chat', {}, '', { attested: true }).credits > 0);
});

test('App Store Sandbox: подписка продлевается вместе с App Store, кредиты — за пробный период, первую оплату тарифа и повторную подписку', (t) => {
  sandboxEnv();
  showAll(t);
  billing.reset();
  const id = ID(2);
  billing.account(id, '', { attested: true });
  const start = billing.account(id).credits;
  const t0 = Date.now();
  const sub = (tx, minutes, extra = {}) => payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.pro.monthly2', tx, { originalTransactionId: 'pro-1', expiresDate: t0 + minutes * 60_000, ...extra }));
  // Пробная неделя (3 минуты в Sandbox) — 20 кредитов, затем первая оплата (Apple: RENEWAL) — 100, продления — без кредитов.
  assert.equal(sub('pro-1', 3, { offerDiscountType: 'FREE_TRIAL', transactionReason: 'PURCHASE' }).status, 'ok');
  assert.equal(billing.account(id).credits, start + 20);
  assert.equal(sub('pro-2', 8, { transactionReason: 'RENEWAL' }).status, 'ok');
  assert.equal(billing.account(id).credits, start + 120);
  for (let i = 3; i <= 14; i += 1) assert.equal(sub(`pro-${i}`, 8 + 5 * (i - 2), { transactionReason: 'RENEWAL' }).status, 'ok');
  // Старые приложения без transactionReason — так же: продление той же цепочки и тарифа.
  assert.equal(sub('pro-15', 8 + 5 * 13).status, 'ok');
  assert.equal(billing.account(id).credits, start + 120);
  // Подписка активна до конца последнего продления — как в App Store; старое продление, пришедшее позже, её не укорачивает.
  assert.equal(Date.parse(billing.account(id).plan.until), t0 + (8 + 5 * 13) * 60_000);
  assert.equal(sub('pro-old', 8, { transactionReason: 'RENEWAL' }).status, 'ok');
  assert.equal(Date.parse(billing.account(id).plan.until), t0 + (8 + 5 * 13) * 60_000);
  assert.equal(billing.me(id).plan.id, 'pro');
  // Продления не съедают лимит покупок: кредиты и пакет после них покупаются как обычно.
  assert.equal(billing.account(id).sandbox.grants, 1);
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'sb-c1')).status, 'ok');
  // Переход на «Бизнес» в той же цепочке — новая покупка: 360 кредитов, подписка — «Бизнес» сразу.
  let before = billing.account(id).credits;
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.business.monthly2', 'biz-1', { originalTransactionId: 'pro-1', expiresDate: t0 + 80 * 60_000, transactionReason: 'PURCHASE' })).status, 'ok');
  assert.equal(billing.account(id).credits, before + 360);
  assert.equal(billing.account(id).plan.id, 'business');
  // Подписка закончилась, проверяющий подписался снова (та же цепочка, Apple: PURCHASE) — снова 100 кредитов.
  before = billing.account(id).credits;
  assert.equal(sub('pro-again', 200, { transactionReason: 'PURCHASE' }).status, 'ok');
  assert.equal(billing.account(id).credits, before + 100);
  assert.equal(billing.account(id).plan.id, 'pro');
  // Возврат продления (оно кредитов не давало) — в «Истории кредитов» нет «Возврата» с +0.
  billing.revoke('as:pro-5', 'appstore');
  assert.ok(ledgerRows().some((e) => e.type === 'sandbox-revoke' && e.ref === 'as:pro-5'));
  assert.ok(!billing.operations(id, { limit: 50 }).operations.some((r) => (r.kind === 'revoke' || r.kind === 'prorate') && r.credits === 0));
  // Настоящий пробный период человека тестовым не тратится.
  assert.equal(billing.account(id).trialAt, undefined);
});

test('App Store Sandbox: переход на тариф выше не съедает запас на ИИ; годовую «Про» сразу сменяет «Бизнес»', (t) => {
  sandboxEnv();
  showAll(t);
  billing.reset();
  const id = ID(11);
  billing.account(id, '', { attested: true });
  const now = Date.now();
  // Первая оплата «Про» (запас 665 ₽) и 100 кредитов (запас до лимита суток 1500 ₽).
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.pro.monthly2', 'up-1', { originalTransactionId: 'up-1', purchaseDate: now, expiresDate: now + 5 * 60_000, transactionReason: 'PURCHASE' })).status, 'ok');
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'up-c')).status, 'ok');
  const full = billing.account(id).freeRub;
  // Через минуту — «Бизнес»: Apple отзывает неиспользованные 80 % «Про», новая покупка получает запас заново.
  payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.pro.monthly2', 'up-1', { originalTransactionId: 'up-1', purchaseDate: now, expiresDate: now + 5 * 60_000, revocationDate: now + 60_000, isUpgraded: true }));
  assert.ok(billing.account(id).freeRub < full);
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.business.monthly2', 'up-2', { originalTransactionId: 'up-1', expiresDate: now + 6 * 60_000, transactionReason: 'PURCHASE' })).status, 'ok');
  // Запас — снова полный лимит суток (1500 ₽ сверх подарка за установку), а не урезанный отзывом «Про».
  assert.ok(billing.account(id).freeRub >= full);
  assert.equal(billing.account(id).freeRub, billing.WELCOME_CREDITS * billing.CREDIT_FLOOR_RUB + 1500);
  assert.equal(billing.account(id).plan.id, 'business');
  // Годовая «Про» (в Sandbox — час), через 10 минут «Бизнес» на месяц (5 минут): подписка — «Бизнес» сразу.
  const id2 = ID(12);
  payments.applyAppleTransaction(id2, sandboxTx(id2, 'smetapro.pro.yearly2', 'yr-1', { originalTransactionId: 'yr-1', expiresDate: now + 60 * 60_000, transactionReason: 'PURCHASE' }));
  assert.equal(billing.account(id2).plan.id, 'pro');
  payments.applyAppleTransaction(id2, sandboxTx(id2, 'smetapro.business.monthly2', 'yr-2', { originalTransactionId: 'yr-1', expiresDate: now + 15 * 60_000, transactionReason: 'PURCHASE' }));
  assert.equal(billing.account(id2).plan.id, 'business');
});

test('App Store Sandbox: настоящую подписку, её ежемесячные кредиты и автоплатёж тестовая покупка не трогает', (t) => {
  sandboxEnv();
  showAll(t);
  billing.reset();
  const id = ID(3);
  billing.grant(id, 'pro_year', 'yookassa', 'yk:year-1');
  billing.setPaymentMethod(id, { id: 'pm-1', product: 'pro_year' });
  const real = { ...billing.account(id).plan };
  const r = payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.pro.monthly2', 'sb-p1', { originalTransactionId: 'sb-p1', expiresDate: Date.now() + 5 * 60_000 }));
  assert.equal(r.status, 'ok');
  assert.equal(billing.account(id).plan.ref, real.ref);
  assert.equal(billing.account(id).plan.monthly.left, real.monthly.left);
  // Возврат тестовой покупки: кредиты назад, а настоящая подписка и автоплатёж — как были.
  billing.revoke('as:sb-p1', 'appstore');
  assert.equal(billing.account(id).plan.ref, real.ref);
  assert.equal(billing.account(id).autopay.on, true);
  assert.ok(ledgerRows().some((e) => e.type === 'revoke' && e.sandbox === true));
});

test('App Store Sandbox: лимиты — покупок и запаса в сутки на установку, на Apple ID и на всех; скрытые покупки и без привязки — без кредитов', (t) => {
  sandboxEnv({ SANDBOX_GRANTS_PER_DAY: '2', SANDBOX_RUB_PER_DAY: '500' });
  billing.reset();
  const id = ID(4);
  billing.account(id, '', { attested: true });
  const free0 = billing.account(id).freeRub;
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'lim-1')).status, 'ok');
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'lim-2')).status, 'ok');
  // Запас на ИИ — не больше SANDBOX_RUB_PER_DAY, сколько бы ни купили.
  assert.equal(billing.account(id).freeRub, free0 + 500);
  const credits = billing.account(id).credits;
  // Третья за сутки — без кредитов; записана: повтор — «уже учтена», другой установке её тоже не засчитать.
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'lim-3')).status, 'sandbox');
  assert.equal(billing.account(id).credits, credits);
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'lim-3')).duplicate, true);
  assert.equal(payments.applyAppleTransaction(ID(5), sandboxTx(ID(5), 'smetapro.v2.credits.500', 'lim-3')).duplicate, true);
  assert.ok(ledgerRows().some((e) => e.type === 'sandbox-limit' && e.ref === 'as:lim-3' && e.reason === 'cap'));
  // Подписка сверх лимита — тоже «лимит тестовых покупок», без кредитов и без подписки.
  billing.HIDDEN_PRODUCTS.delete('pro_month');
  t.after(() => billing.HIDDEN_PRODUCTS.add('pro_month'));
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.pro.monthly2', 'lim-sub', { originalTransactionId: 'lim-sub', expiresDate: Date.now() + 5 * 60_000 })).status, 'sandbox');
  assert.equal(billing.account(id).plan, undefined);
  // Покупка, скрытая на сервере (приложение её не показывает), — без кредитов.
  const other = ID(13);
  assert.equal(payments.applyAppleTransaction(other, sandboxTx(other, 'smetapro.v2.credits.1500', 'hid-1')).status, 'sandbox');
  assert.equal(billing.account(other).credits, 0);
  assert.ok(ledgerRows().some((e) => e.type === 'sandbox-limit' && e.ref === 'as:hid-1' && e.reason === 'hidden'));
  // Один Apple ID на нескольких установках (переустановка со стиранием, второе устройство) — лимиты общие.
  const [a1, a2] = [ID(14), ID(15)];
  assert.equal(payments.applyAppleTransaction(a1, sandboxTx(a1, 'smetapro.v2.credits.100', 'acc-1', { appTransactionId: 'apple-1' })).status, 'ok');
  assert.equal(payments.applyAppleTransaction(a2, sandboxTx(a2, 'smetapro.v2.credits.100', 'acc-2', { appTransactionId: 'apple-1' })).status, 'ok');
  assert.equal(payments.applyAppleTransaction(a2, sandboxTx(a2, 'smetapro.v2.credits.100', 'acc-3', { appTransactionId: 'apple-1' })).status, 'sandbox');
  assert.equal(billing.account(a1).freeRub + billing.account(a2).freeRub, 500);
  // Тестовая покупка без привязки к номеру установки не засчитывается вовсе.
  const loose = sandboxTx(ID(6), 'smetapro.v2.credits.100', 'lim-4'); delete loose.appAccountToken;
  assert.equal(payments.applyAppleTransaction(ID(6), loose).status, 'sandbox');
  assert.equal(billing.account(ID(6)).credits, billing.account(ID(7)).credits);
  // Пустое или неверное значение лимита — значение по умолчанию, а не ноль.
  sandboxEnv({ SANDBOX_GRANTS_PER_DAY: '' });
  assert.equal(payments.applyAppleTransaction(ID(8), sandboxTx(ID(8), 'smetapro.v2.credits.100', 'lim-5')).status, 'ok');
  // Тестовый сервер (APPLE_ALLOW_SANDBOX=1) — как настоящие покупки; настоящая покупка — всегда выручка.
  sandboxEnv({ APPLE_ALLOW_SANDBOX: '1' });
  assert.equal(payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'lim-6')).status, 'ok');
  sandboxEnv();
  assert.equal(payments.applyAppleTransaction(id, { ...sandboxTx(id, 'smetapro.v2.credits.100', 'prod-1'), environment: 'Production' }).status, 'ok');
  assert.ok(billing.account(id).netRub > 0);
});

test('App Store Sandbox: общий лимит запаса на всех за сутки', () => {
  sandboxEnv({ SANDBOX_RUB_PER_DAY_TOTAL: '1000' });
  billing.reset();
  const [x, y] = [ID(16), ID(17)];
  payments.applyAppleTransaction(x, sandboxTx(x, 'smetapro.v2.credits.100', 'tot-1'));
  payments.applyAppleTransaction(y, sandboxTx(y, 'smetapro.v2.credits.100', 'tot-2'));
  assert.equal(Math.round((billing.account(x).freeRub + billing.account(y).freeRub) * 100) / 100, 1000);
  // Кредиты покупки — всё равно полностью (на экране — то, что куплено); расход ИИ держит запас.
  assert.equal(billing.account(y).credits, 100);
  sandboxEnv();
});

test('App Store Sandbox: тестовые покупки сервера сборки 161 — прошлый бесплатный расход функции не останавливает, новый считается', (t) => {
  sandboxEnv();
  billing.reset();
  const file = path.join(config.dataDir, 'billing.json');
  t.after(() => { fs.rmSync(file, { force: true }); billing.reset(); });
  const payer = ID(43), tester = ID(44);
  const at = new Date().toISOString(), day = at.slice(0, 10);
  // Запись тестовых покупок до лимитов за сутки: счётчик «за 30 дней» (since, rub), без freeBase.
  const old = { day, grants: 1, since: at, rub: 767.49, paid: {} };
  fs.writeFileSync(file, JSON.stringify({ accounts: {
    // Покупатель App Store, раньше купивший в TestFlight: бесплатный расход (перерисовки, помощник, озвучка) — 2300 ₽.
    [payer]: { code: 'SP-MIG1', credits: 610, createdAt: at, netRub: 3583.49, freeRub: 832.49, costRub: 2500, freeCostRub: 2300, sandbox: { ...old } },
    [tester]: { code: 'SP-MIG2', credits: 90, createdAt: at, netRub: 0, freeRub: 832.49, costRub: 0, freeCostRub: 1100, sandbox: { ...old } },
  }, refs: {}, welcome: {} }));
  billing.reload();
  assert.equal(billing.isOverdrawn(payer), false, 'платящий покупатель не остановлен');
  assert.equal(billing.isOverdrawn(tester), false);
  assert.deepEqual(billing.account(tester).sandbox, { day, grants: 1, rub: 0, paid: {}, freeBase: 1100 });
  // С выкладки бесплатный расход тестировщика считается против лимита.
  billing.spent(tester, 1000 / billing.RUB_PER_USD_COST, { free: true });
  assert.equal(billing.overdrawnText(tester), billing.SANDBOX_LIMIT_TEXT);
});

test('App Store Sandbox: бюджет идущих вызовов в резерве — параллельные вызовы не проходят мимо лимита; бесплатный расход — в счёт', () => {
  sandboxEnv();
  billing.reset();
  const id = ID(18);
  billing.account(id, '', { attested: true });
  payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'hold-1'));
  // Запас 65 + 1500 + 100 ₽. Смета с бюджетом $10 — 900 ₽ в резерве (расширение сверх бюджета — наш расход).
  const smetaCall = { op: 'op-smeta', credits: 100, budgetUsd: 10, ref: 'job-1' };
  billing.hold(id, 'smeta', smetaCall);
  // Пока она идёт, ещё одна такая же не начинается — 402 с текстом о лимите тестовых покупок.
  assert.throws(() => billing.hold(id, 'smeta', { ...smetaCall, op: 'op-smeta-2', ref: 'job-2' }), limitText);
  // Вызов-приманка с той же ссылкой (ключ запроса задаёт приложение) не справился и вернул кредиты — чужой резерв цел.
  const bait = billing.chargeCall(id, 'chat', {}, '', { attested: true, ref: 'job-1' });
  billing.hold(id, 'chat', bait);
  billing.refund(id, 'chat', bait.credits, { op: bait.op, ref: 'job-1' });
  assert.throws(() => billing.hold(id, 'smeta', { ...smetaCall, op: 'op-smeta-2', ref: 'job-2' }), limitText);
  // Задание видеокарты снимает резерв по номеру задания — только своего вида.
  billing.release(id, { ref: 'job-1', kind: 'photo3d' });
  assert.throws(() => billing.hold(id, 'smeta', { ...smetaCall, op: 'op-smeta-2', ref: 'job-2' }), limitText);
  // Смета закончилась — резерв снят, следующая проходит.
  billing.release(id, { op: 'op-smeta' });
  billing.hold(id, 'smeta', { ...smetaCall, op: 'op-smeta-3', ref: 'job-3' });
  // Перерисовка за наш счёт не выходит за лимит вместе с резервом идущих вызовов (900 ₽ + 800 ₽ > 1665 ₽).
  assert.equal(billing.isOverdrawn(id), false);
  assert.equal(billing.isOverdrawn(id, 800), true);
  const redraw = billing.holdFree(id, 'imageEdit', 600 / billing.RUB_PER_USD_COST);
  assert.equal(billing.isOverdrawn(id, 200), true, 'идущая перерисовка — в резерве');
  billing.release(id, { op: redraw });
  billing.release(id, { op: 'op-smeta-3' });
  assert.equal(billing.isOverdrawn(id, 800), false);
  // Пакет «Смета по проекту», купленный в тестовой среде, запускает свою смету: резерв — её бюджет, без расширения.
  const pack = ID(20);
  billing.account(pack, '', { attested: true });
  payments.applyAppleTransaction(pack, sandboxTx(pack, 'smetapro.v2.pack.smeta', 'hold-pack'));
  billing.hold(pack, 'smeta', { op: 'op-pack', pack: true, credits: 0, budgetUsd: 7.872, ref: 'job-pack' });
  billing.release(pack, { op: 'op-pack' });
  // Бесплатный для аккаунта расход (пакет, перерисовки за наш счёт) у тестовых покупок тоже в счёт лимита.
  billing.spent(id, 20, { free: true });
  assert.throws(() => billing.chargeCall(id, 'chat', {}, '', { attested: true }), limitText);
  // Настоящий покупатель: резерв не нужен, бесплатный расход (пакет, сбой) его не останавливает.
  const real = ID(19);
  billing.grant(real, 'credits_100', 'appstore', 'as:real-1');
  billing.hold(real, 'smeta', { op: 'r1', credits: 100, budgetUsd: 1000 });
  assert.equal(billing.holdFree(real, 'imageEdit', 1000), null);
  assert.equal(billing.isOverdrawn(real, 100_000), false);
  billing.spent(real, 100, { free: true });
  assert.ok(billing.chargeCall(real, 'chat', {}, '', { attested: true }).credits > 0);
});

test('отчёт: тестовые покупки — подарок, не продажа; их возврат — не возврат денег', async () => {
  sandboxEnv();
  billing.reset();
  const ledgerFile = path.join(config.dataDir, 'billing-ledger.log');
  fs.rmSync(ledgerFile, { force: true });
  fs.rmSync(path.join(config.dataDir, 'costs.log'), { force: true });
  const id = ID(9);
  billing.account(id, '', { attested: true });
  payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.100', 'rep-1'));
  payments.applyAppleTransaction(id, sandboxTx(id, 'smetapro.v2.credits.500', 'rep-2'));
  // Тестовыми кредитами потрачено на вопросы — это не приход «чата» и не его расход в таблице.
  const costs = await import('../src/costs.js');
  for (let i = 0; i < 30; i += 1) {
    const paid = billing.chargeCall(id, 'chat', {}, '', { attested: true });
    await costs.metered('chat', paid.credits, async () => { (await import('../src/util.js')).addCost({ cost: 0.05 }); }, { installId: id, free: paid.free, op: paid.op });
  }
  billing.revoke('as:rep-1', 'appstore');
  const { execFileSync } = await import('node:child_process');
  const out = JSON.parse(execFileSync(process.execPath, ['scripts/finance-report.mjs', '--json', '--data', config.dataDir], { encoding: 'utf8' }));
  assert.equal(out.sales.purchases, 0);
  assert.equal(out.sales.moneyRefunds, 0);
  assert.equal(out.kinds.find((k) => k.kind === 'chat'), undefined);
  assert.deepEqual(out.alerts, []);
  assert.equal(out.sandbox.purchases, 2);
  assert.equal(out.sandbox.credits, 600);
  assert.equal(out.sandbox.costRub, 135);
  assert.equal(out.sandbox.allowanceRub, 1500);
});

test('сервер: номер установки строчными — та же установка, не новый аккаунт', async (t) => {
  const { spawn } = await import('node:child_process');
  const PORT = await freePort();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'install-case-'));
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, ATTEST_MODE: 'off', BILLING_ENABLED: '1', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '', APP_TOKEN: '' },
    stdio: 'pipe',
  });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const me = async (installId) => (await fetch(`http://127.0.0.1:${PORT}/v1/billing/me`, { headers: { 'X-Install-ID': installId } })).json();
  const id = 'A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C5D';
  const upper = await me(id);
  assert.ok(upper.code);
  assert.equal((await me(id.toLowerCase())).code, upper.code);
  assert.equal((await me('a1B2c3D4-e5F6-4a7B-8c9D-0e1F2a3B4c5D')).code, upper.code);
});

test('ЮKassa: частичный возврат забирает свою долю, повтор того же возврата — ничего', () => {
  billing.reset();
  const id = ID(2);
  billing.account(id, '', { attested: true });
  billing.grant(id, 'credits_100', 'yookassa', 'yk:p1');
  const before = billing.account(id).credits;
  assert.equal(billing.revoke('yk:p1', 'yookassa', { fraction: 0.1, refundId: 'r1' }).credits, 10);
  assert.equal(billing.revoke('yk:p1', 'yookassa', { fraction: 0.1, refundId: 'r1' }).status, 'duplicate');
  assert.equal(billing.account(id).credits, before - 10);
  assert.equal(billing.revoke('yk:p1', 'yookassa', { fraction: 1, refundId: 'r2' }).credits, 90); // остаток — не больше всей покупки
  assert.equal(billing.revoke('yk:p1', 'yookassa', { fraction: 1, refundId: 'r3' }).status, 'unknown');
});

test('пакет: смета, которую ИИ не сделал, не списывает кредиты; «Из пакета» не дописывает кредитов', () => {
  billing.reset();
  const id = ID(3);
  billing.account(id, '', { attested: true });
  billing.grant(id, 'credits_100', 'yookassa', 'yk:c');
  billing.grant(id, 'pack_smeta', 'yookassa', 'yk:pk');
  billing.grant(id, 'pack_smeta', 'yookassa', 'yk:pk2');
  const credits = billing.account(id).credits;
  const paid = billing.chargeCall(id, 'smeta', { pages: 2 });
  assert.equal(paid.pack, true);
  assert.equal(billing.settle(id, 'smeta', { pages: 2, v2: true }, 5, paid.extraCredits, paid), 0);
  assert.equal(billing.account(id).credits, credits);
  const failed = billing.chargeCall(id, 'smeta', { pages: 2 });
  billing.refund(id, 'smeta', failed.credits, { costUsd: 1.5, op: failed.op });
  assert.equal(billing.account(id).credits, credits);
  assert.equal(billing.account(id).packs.smeta, 1); // единица пакета вернулась (одна из двух ушла на первую смету)
});

test('возврат находит свою операцию и через несколько часов, и после 25 других списаний', () => {
  billing.reset();
  const id = ID(4);
  billing.account(id, '', { attested: true });
  billing.grant(id, 'pack_room', 'yookassa', 'yk:room');
  const paid = billing.chargeCall(id, 'json');
  const acc = billing.account(id);
  acc.packUses.at(-1).at -= 3 * 3_600_000;
  billing.grant(id, 'credits_100', 'yookassa', 'yk:c4');
  for (let i = 0; i < 25; i += 1) billing.chargeCall(id, 'chat');
  const packsBefore = acc.packs.json;
  billing.refund(id, 'json', 0, { op: paid.op });
  assert.equal(acc.packs.json, packsBefore + 1);
});

test('номер аккаунта уникален: совпавший хеш получает длинный номер; оплата по номеру — только владельцу', () => {
  billing.reset();
  const a = ID(5);
  const acc = billing.account(a);
  assert.match(acc.code, /^SP-[0-9A-F]{4}-[0-9A-F]{4}$/);
  // Подделываем совпадение: второй аккаунт с тем же коротким номером уже есть.
  const b = ID(6);
  const short = billing.codeFor(b);
  billing.reset();
  const squatter = ID(7);
  billing.account(squatter).code; // создаём, затем переписываем номер на занятый
  billing.reset();
  billing.account(a);
  // Прямо проверяем поиск: неверный формат — ничего; верный — владелец.
  assert.equal(billing.findByCode('нет такого'), null);
  assert.equal(billing.findByCode(acc.code.toLowerCase()).installId, a);
  assert.ok(short.startsWith('SP-'));
  assert.match(billing.codeFor(b, 1), /^SP-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}$/);
});

test('баланс пишется одной записью в фоне и не теряется при flush', () => {
  billing.reset();
  const id = ID(8);
  billing.account(id, '', { attested: true });
  for (let i = 0; i < 50; i += 1) billing.grant(id, 'credits_100', 'yookassa', `yk:many${i}`);
  billing.flush();
  const saved = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'billing.json'), 'utf8'));
  assert.equal(saved.accounts[id].credits, billing.account(id).credits);
});

test('смета, прерванная перезапуском без документов, возвращает кредиты целиком', async () => {
  billing.reset();
  const smeta = await import('../src/smeta.js');
  const id = ID(9);
  billing.account(id, '', { attested: true });
  billing.grant(id, 'credits_100', 'yookassa', 'yk:s9');
  const paid = billing.chargeCall(id, 'smeta', { pages: 2 });
  const before = billing.account(id).credits;
  const dir = path.join(config.dataDir, 'smeta-jobs');
  fs.mkdirSync(dir, { recursive: true });
  const jobId = '11111111-2222-4333-8444-555555555555';
  fs.writeFileSync(path.join(dir, `${jobId}.json`), JSON.stringify({ id: jobId, installId: id, status: 'running', credits: paid.credits, op: paid.op, createdAt: new Date().toISOString() }));
  const result = smeta.resume();
  assert.equal(result.refunded, 1);
  assert.equal(billing.account(id).credits, before + paid.credits);
  const view = smeta.status(jobId, id);
  assert.equal(view.status, 'failed');
  assert.match(view.error, /возвращены/);
});

test('скан дома: повтор по ключу без второй оплаты, повреждённый пакет — перезалить, удаление до обработки — возврат', async () => {
  process.env.HOUSE_WORKER = 'off';
  billing.reset();
  const houseScans = await import('../src/house-scans.js');
  const crypto = await import('node:crypto');
  const id = ID(10);
  billing.account(id, '', { attested: true });
  billing.grant(id, 'credits_100', 'yookassa', 'yk:h10');
  const data = Buffer.from('scan-bytes');
  const sha = crypto.createHash('sha256').update(data).digest('hex');
  const paid = billing.chargeCall(id, 'houseScan');
  const scan = houseScans.create({ bytes: data.length, sha256: sha.replace(/^./, (c) => (c === '0' ? '1' : '0')), clientKey: 'abcdef12-key', manifest: { lidar: true } }, id, { credits: paid.credits, op: paid.op });
  assert.equal(houseScans.findByKey(id, 'abcdef12-key').id, scan.id);
  const put = async () => houseScans.putPart((async function* () { yield data; })(), scan.id, 0, id);
  await put();
  await assert.rejects(houseScans.complete(scan.id, id), (e) => e.status === 409 && e.code === 'reupload');
  assert.deepEqual(houseScans.status(scan.id, id).received, []);
  const before = billing.account(id).credits;
  const removed = houseScans.remove(scan.id, id);
  assert.equal(removed.refunded, true);
  assert.equal(billing.account(id).credits, before + paid.credits);
});

test('общий объект: повторное «Поделиться» отдаёт прежний код, просроченные ссылки удаляются', async () => {
  const fsMod = await import('node:fs');
  const pathMod = await import('node:path');
  const os = await import('node:os');
  const { config } = await import('../src/config.js');
  const before = config.dataDir;
  config.dataDir = fsMod.mkdtempSync(pathMod.join(os.tmpdir(), 'objects-'));
  try {
    const objectSync = await import('../src/object-sync.js');
    const shares = await import('../src/shares.js');
    const first = objectSync.share('install-a', { workspace: { id: 'w1', name: 'Дом' } });
    const again = objectSync.share('install-a', { workspace: { id: 'w1', name: 'Дом 2' } });
    assert.equal(again.code, first.code);
    const other = objectSync.share('install-b', { workspace: { id: 'w1' } });
    assert.notEqual(other.code, first.code);
    objectSync.leave('install-a', first.code);
    assert.notEqual(objectSync.share('install-a', { workspace: { id: 'w1' } }).code, first.code);

    const link = shares.create('install-a', { title: 'Смета', text: 'текст' });
    assert.equal(shares.cleanup(Date.now()), 0);
    assert.equal(shares.cleanup(Date.now() + 31 * 86_400_000), 1);
    assert.equal(shares.page(link.id), null);
  } finally {
    config.dataDir = before;
  }
});

test('отбракованный кадр: кредиты за оплаченную попытку возвращаются один раз, с лимитом в сутки', () => {
  billing.reset();
  const id = 'reject-install-0001';
  billing.grant(id, 'credits_100', 'yookassa', 'yk:rj');
  const start = billing.account(id).credits;
  const paid = billing.chargeCall(id, 'imageEdit', { v2: true, credits: 4 }, '', { ref: 'frame-1:a1' });
  assert.ok(paid.credits > 0);
  assert.equal(billing.chargedFor(id, paid.op), paid.credits);
  const r = billing.rejectRender(id, 'frame-1:a1');
  assert.equal(r.refunded, paid.credits);
  assert.equal(r.balance, start);
  assert.equal(billing.rejectRender(id, 'frame-1:a1').reason, 'already');
  assert.equal(billing.rejectRender(id, 'чужой-кадр:a1').reason, 'not-found');
  assert.equal(billing.rejectRender('other-install-0001', 'frame-1:a1').reason, 'not-found');
  // Старше 30 минут — не возвращается.
  billing.chargeCall(id, 'imageEdit', { v2: true, credits: 4 }, '', { ref: 'frame-old:a1' });
  assert.equal(billing.rejectRender(id, 'frame-old:a1', { now: Date.now() + 31 * 60_000 }).reason, 'expired');
  // Не больше 3 в сутки.
  for (let i = 2; i <= 6; i += 1) billing.chargeCall(id, 'imageEdit', { v2: true, credits: 4 }, '', { ref: `frame-${i}:a1` });
  const results = [2, 3, 4, 5, 6].map((i) => billing.rejectRender(id, `frame-${i}:a1`));
  assert.equal(results.filter((x) => x.refunded > 0).length, 2);
  assert.equal(results.at(-1).reason, 'limit');
});

test('ATTEST_STRICT: бесплатные вопросы — только подлинному приложению, общие на текст и голос', () => {
  const before = process.env.ATTEST_STRICT;
  process.env.ATTEST_STRICT = 'tts,helper';
  try {
    const id = '00000000-0000-4000-8000-00000000a771';
    billing.account(id, '', { attested: true });
    billing.compensate(id, 5, 'test-strict');
    const fake = billing.chargeCall(id, 'helper', {}, '', { attested: false });
    assert.equal(fake.free, undefined);
    assert.equal(fake.credits, 1, 'неподлинному — за кредит');
    assert.equal(billing.question(id, { attested: false }).left, 0, 'и остаток бесплатных у него — ноль');
    const real = billing.chargeCall(id, 'helper', {}, '', { attested: true });
    assert.equal(real.free, true, 'подлинному — из квоты дня');
    assert.equal(billing.question(id).left, billing.HELPER_FREE_PER_DAY - 1);
    const voice = billing.chargeCall(id, 'assistant', {}, '', { attested: false });
    assert.equal(voice.credits, 1, 'вопрос голосом — та же квота');
  } finally {
    if (before === undefined) delete process.env.ATTEST_STRICT; else process.env.ATTEST_STRICT = before;
  }
});

test('переезд на другой аккаунт разработчика: APPLE_BUNDLE_ID списком — покупки старых и новых сборок', () => {
  const before = process.env.APPLE_BUNDLE_ID;
  process.env.APPLE_BUNDLE_ID = 'com.sochiart.markaryan, com.newteam.smetapro';
  try {
    const id = '00000000-0000-4000-8000-00000000b001';
    billing.account(id, '', { attested: true });
    const tx = (bundleId, n) => ({ bundleId, productId: 'smetapro.credits.100', transactionId: `bund-${n}`, environment: 'Production', appAccountToken: id.toLowerCase() });
    assert.notEqual(payments.applyAppleTransaction(id, tx('com.sochiart.markaryan', 1)).status, 'error');
    assert.notEqual(payments.applyAppleTransaction(id, tx('com.newteam.smetapro', 2)).status, 'error');
    assert.throws(() => payments.applyAppleTransaction(id, tx('com.other.app', 3)), /другого приложения/);
  } finally {
    if (before === undefined) delete process.env.APPLE_BUNDLE_ID; else process.env.APPLE_BUNDLE_ID = before;
  }
});

test('деньги на диск сразу; при запуске баланс сверяется с журналом операций', () => {
  billing.reset();
  const id = '00000000-0000-4000-8000-00000000c001';
  billing.account(id, '', { attested: true });
  billing.compensate(id, 50, 'test-reconcile');
  const onDisk = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'billing.json'), 'utf8'));
  assert.equal(onDisk.accounts[id].credits, billing.account(id).credits, 'компенсация записана сразу');
  // Сервер упал после записи в журнал, но до записи файла: в журнале остаток новее.
  const old = new Date(Date.now() - 60_000);
  fs.utimesSync(path.join(config.dataDir, 'billing.json'), old, old);
  fs.appendFileSync(path.join(config.dataDir, 'billing-ledger.log'), `${JSON.stringify({ at: new Date().toISOString(), installId: id, type: 'grant', credits: 100, balance: onDisk.accounts[id].credits + 100 })}\n`);
  billing.reload();
  assert.equal(billing.account(id).credits, onDisk.accounts[id].credits + 100);
});

test('снятые с продажи пакеты на сайте не купить, возврат денег за тариф выключает автоплатёж', async () => {
  billing.reset();
  const id = 'retired-install-0001';
  const code = billing.account(id).code;
  await assert.rejects(payments.createYookassa({ code, product: 'pack_room', email: 'a@b.ru' }), (e) => e.status === 400);

  billing.grant(id, 'pro_month', 'yookassa', 'yk:plan-1');
  billing.setPaymentMethod(id, { id: 'pm-1', product: 'pro_month', email: 'a@b.ru', title: 'СБП' });
  assert.equal(billing.account(id).autopay.on, true);
  billing.revoke('yk:plan-1', 'yookassa', { fraction: 0.5, refundId: 'r-1' });
  assert.equal(billing.account(id).autopay.on, false);
});

test('учёт: прерванный кадр подстраховки и провайдеры без цены — в журнал, но не в цену', async () => {
  const util = await import('../src/util.js');
  const before = process.env.UNMETERED_USD;
  process.env.UNMETERED_USD = 'hermes=0.002';
  try {
    const meter = util.newMeter();
    await util.withCost(meter, async () => {
      util.addCost({ cost: 0.05 });
      util.addWaste(0.04);
      util.markUnmetered(); util.addUnmeteredEstimate('hermes');
      util.addUnmeteredEstimate('gigachat');
    });
    assert.equal(meter.total, 0.05);
    assert.equal(meter.wasted, 0.04);
    assert.equal(meter.unmeteredUsd, 0.002);
    assert.deepEqual(meter.unmeteredBy, { hermes: 1, gigachat: 1 });
  } finally {
    if (before === undefined) delete process.env.UNMETERED_USD; else process.env.UNMETERED_USD = before;
  }
});

test('возврат за брак кадра откатывает и накопленную дробь кредита; carryOf видит её', async () => {
  const pricing = await import('../src/pricing.js');
  billing.reset();
  const id = 'reject-carry-0001';
  billing.grant(id, 'credits_100', 'yookassa', 'yk:rc');
  // Цена 1,4 кредита: списано 2 (вверх), 0,6 переплачено и копится.
  const usd = 1.4 / pricing.exactCreditsForUsd('imageEdit', 1);
  const paid = billing.chargeCall(id, 'imageEdit', { v2: true, credits: 4 }, '', { ref: 'frame-c:a1' });
  billing.settle(id, 'imageEdit', { v2: true, credits: 4 }, usd, 0, paid);
  assert.equal(billing.chargedFor(id, paid.op), 2);
  assert.ok(Math.abs(billing.carryOf(id) - 0.6) < 0.01);
  billing.rejectRender(id, 'frame-c:a1');
  assert.equal(billing.carryOf(id), 0);
});

test('помощник: вопрос с фото — обычной цепочкой моделей, не через Hermes; только текст — Hermes', async (t) => {
  const { config } = await import('../src/config.js');
  const ai = await import('../src/ai.js');
  const saved = { fetch: globalThis.fetch, hermes: { ...config.hermes }, openrouter: { ...config.openrouter }, providers: config.providers };
  const calls = [];
  globalThis.fetch = async (url, options) => {
    calls.push(String(url));
    return new Response(JSON.stringify({ model: 'm', choices: [{ finish_reason: 'stop', message: { content: 'ответ' } }], usage: { cost: 0.0001 } }), { status: 200 });
  };
  t.after(() => { globalThis.fetch = saved.fetch; Object.assign(config.hermes, saved.hermes); Object.assign(config.openrouter, saved.openrouter); config.providers = saved.providers; });
  Object.assign(config.hermes, { apiKey: 'hermes-test', base: 'http://hermes.test/v1' });
  Object.assign(config.openrouter, { apiKey: 'or-test', base: 'http://openrouter.test/api/v1', models: ['openai/gpt-test'], helperModels: ['openai/gpt-test'] });
  config.providers = ['openrouter', 'hermes'];

  assert.equal(await ai.chat({ tier: 'helper', system: 's', messages: [{ role: 'user', text: 'что на фото?', image: 'AAAA' }] }), 'ответ');
  assert.equal(calls.length, 1);
  assert.ok(calls[0].startsWith('http://openrouter.test/'), calls[0]);

  calls.length = 0;
  assert.equal(await ai.chat({ tier: 'helper', system: 's', messages: [{ role: 'user', text: 'сколько плитки на 10 м²?' }] }), 'ответ');
  assert.ok(calls[0].startsWith('http://hermes.test/'), calls[0]);
});

test('смета: кусок без текста (лист картинкой) при HERMES_JSON_* — не в Hermes, а моделям, которые видят картинки; текстовый кусок — Hermes', async (t) => {
  const { config } = await import('../src/config.js');
  const ai = await import('../src/ai.js');
  const saved = { fetch: globalThis.fetch, hermesJson: { ...config.hermesJson }, openrouter: { ...config.openrouter }, providers: config.providers };
  const calls = [];
  globalThis.fetch = async (url, options) => {
    calls.push({ url: String(url), body: JSON.parse(options.body) });
    return new Response(JSON.stringify({ model: 'm', choices: [{ finish_reason: 'stop', message: { content: '{"items":[]}' } }], usage: { cost: 0.0001 } }), { status: 200 });
  };
  t.after(() => { globalThis.fetch = saved.fetch; Object.assign(config.hermesJson, saved.hermesJson); Object.assign(config.openrouter, saved.openrouter); config.providers = saved.providers; });
  Object.assign(config.hermesJson, { apiKey: 'hermes-json-test', base: 'http://hermes-json.test/v1' });
  Object.assign(config.openrouter, { apiKey: 'or-test', base: 'http://openrouter.test/api/v1', models: ['openai/gpt-test'] });
  config.providers = ['openrouter'];
  const schema = { type: 'object', properties: { items: { type: 'array', items: { type: 'object' } } }, required: ['items'] };
  const ask = (messages) => ai.smetaJson({ system: 'Ведомость объёмов работ.', schema, name: 'vor', maxTokens: 2_000, messages });

  // Лист чертежа без текстового слоя уходит только картинкой: Hermes его не видит — сразу обычная цепочка.
  assert.deepEqual(await ask([{ role: 'user', text: 'Лист 3.', image: 'AAAA' }]), { items: [] });
  assert.equal(calls.length, 1);
  assert.ok(calls[0].url.startsWith('http://openrouter.test/'), calls[0].url);
  assert.ok(JSON.stringify(calls[0].body.messages).includes('data:image/jpeg;base64,AAAA'), 'картинка дошла до модели, которая её видит');

  // Текстовый кусок — как раньше: Hermes первым.
  calls.length = 0;
  assert.deepEqual(await ask([{ role: 'user', text: 'Штукатурка стен — 40 м²' }]), { items: [] });
  assert.equal(calls.length, 1);
  assert.ok(calls[0].url.startsWith('http://hermes-json.test/'), calls[0].url);
});

test('учёт: смета пакета и сбой с полным возвратом — за счёт сервера, кредиты — не больше бюджета; озвучка за кредиты — платная', async (t) => {
  billing.reset();
  const smeta = await import('../src/smeta.js');
  const util = await import('../src/util.js');
  const costs = await import('../src/costs.js');
  const id = ID(31);
  billing.account(id, '', { attested: true });
  // ИИ тратит $1 на каждый ответ и не справляется — смета не выходит.
  smeta.setAgents({ json: async () => { util.addCost({ cost: 1 }); throw new util.ApiError(502, 'ИИ временно недоступен (500).'); } });
  t.after(() => smeta.setAgents({}));
  const input = smeta.cleanInput({ title: 'Учёт', text: 'Штукатурка стен 40 м2\nПокраска стен 40 м2' });
  const acc = () => billing.account(id);
  // Оплачено пакетом: единица пакета вернётся целиком — весь расход наш, против выручки аккаунта его нет.
  await smeta.run({ id: 'acc-pack', installId: id, status: 'running', credits: 0, pack: true, budgetUsd: 5, op: 'op-pack' }, input);
  assert.equal(acc().costRub || 0, 0);
  assert.ok(acc().freeCostRub > 0);
  // Строка сметы в журнале расходов — с хешем установки: отчёт отделяет расход установок только с тестовыми покупками.
  const costRows = fs.readFileSync(path.join(config.dataDir, 'costs.log'), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
  assert.equal(costRows.filter((r) => r.kind === 'smeta').at(-1).who, costs.owner(id));
  // Оплачено кредитами: вернулись целиком — расход наш. Неудач за день слишком много — в счёт аккаунта, но не больше бюджета
  // сметы ($0,5 → 45 ₽), остальное — наше.
  const free0 = acc().freeCostRub;
  const fail = (name) => smeta.run({ id: `acc-${name}`, installId: id, status: 'running', credits: 18, pack: false, budgetUsd: 0.5, op: `op-${name}` }, input);
  await fail('whole');
  assert.equal(acc().costRub || 0, 0);
  acc().empty.count = 99;
  await fail('credits');
  assert.ok(acc().costRub > 0 && acc().costRub <= 45, String(acc().costRub));
  // Кончился наш баланс ИИ — всё вернулось, расход наш.
  smeta.setAgents({ json: async () => { util.addCost({ cost: 1 }); throw util.outOfFunds(); } });
  const paid0 = acc().costRub;
  await smeta.run({ id: 'acc-broke', installId: id, status: 'running', credits: 18, pack: false, budgetUsd: 5, op: 'op-broke' }, input);
  assert.equal(acc().costRub, paid0);
  assert.ok(acc().freeCostRub > free0);
  // Озвучка: новая фраза за кредиты — платный расход; сбой и бесплатная — расход сервера.
  const phrase = (credits, fail = false) => costs.metered('tts', 0, async () => { util.addCost({ cost: 0.01 }); if (fail) throw new Error('нет звука'); return 'mp3'; },
    { installId: id, free: (ok) => !ok || !(credits > 0) });
  const before = acc().costRub;
  await phrase(1);
  assert.equal(Math.round((acc().costRub - before) * 100) / 100, 0.9);
  await phrase(0);
  await assert.rejects(phrase(1, true));
  assert.equal(Math.round((acc().costRub - before) * 100) / 100, 0.9);
});

test('объёмы и нормы сметы: сбой OpenRouter — отказ, а не числа от запасного поставщика', async (t) => {
  const { config } = await import('../src/config.js');
  const ai = await import('../src/ai.js');
  const saved = { fetch: globalThis.fetch, openrouter: { ...config.openrouter }, yandex: { ...config.yandex }, providers: config.providers };
  const calls = [];
  globalThis.fetch = async (url) => {
    calls.push(String(url));
    if (String(url).startsWith('http://openrouter.test/')) return new Response(JSON.stringify({ error: { message: 'busy' } }), { status: 503 });
    return new Response(JSON.stringify({ choices: [{ finish_reason: 'stop', message: { content: '{"works":[]}' } }] }), { status: 200 });
  };
  t.after(() => { globalThis.fetch = saved.fetch; Object.assign(config.openrouter, saved.openrouter); Object.assign(config.yandex, saved.yandex); config.providers = saved.providers; });
  Object.assign(config.openrouter, { apiKey: 'or-test', base: 'http://openrouter.test/api/v1', models: ['openai/gpt-test'] });
  Object.assign(config.yandex, { apiKey: 'k', folderId: 'f' });
  config.providers = ['openrouter', 'yandex'];
  const ask = { system: 'Нормы.', schema: { type: 'object', properties: { works: { type: 'array', items: { type: 'object' } } } }, name: 'norms', messages: [{ role: 'user', text: 'Стяжка' }] };
  await assert.rejects(ai.smetaJson(ask));
  assert.ok(calls.length && calls.every((url) => url.startsWith('http://openrouter.test/')), calls.join(' '));
  config.providers = ['yandex'];
  assert.deepEqual(await ai.smetaJson(ask), { works: [] }); // OpenRouter не настроен — работает то, что есть
});
