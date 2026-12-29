import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'billing-'));
process.env.BILLING_ENABLED = '1';
const billing = await import('../src/billing.js');
const payments = await import('../src/payments.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('цены функций и пакетов: правило пересчёта соблюдается на сайте и в App Store, пакеты дешевле кредитов', () => {
  // Средний расход по видам функций, ₽.
  const cost = { chat: 6, vision: 9.58, json: 27, imageEdit: 12.7, image: 12.7, houseScan: 26 };
  for (const [kind, rub] of Object.entries(cost)) {
    const markup = (billing.PRICES[kind] * 10) / rub - 1;
    assert.ok(markup >= 1.5 && markup <= 2.4, `${kind}: ${Math.round(markup * 100)} %`);
  }
  for (const [kind, rub] of Object.entries({ smeta: 90, smetaPage: 40 })) {
    const markup = (billing.PRICES[kind] * 10) / rub - 1;
    assert.ok(markup >= 1.0 && markup <= 1.3, `${kind}: ${Math.round(markup * 100)} %`);
  }
  assert.ok((billing.price('priceEstimate', { items: 25 }) * 10) / 27 - 1 >= 1.5, 'цены по рынку: лист 25 строк ≈ 27 ₽');
  // Видеокарта.
  for (const [kind, rub, units] of [['photo3d', 17, {}], ['walk', 5.5, { frames: 8 }], ['walk', 3.5, { frames: 4 }]]) {
    const markup = (billing.price(kind, units) * 10) / rub - 1;
    assert.ok(markup >= 1.5, `${kind}: ${Math.round(markup * 100)} %`);
  }
  const unit = { ...cost, smeta: 90, smetaPage: 40, material: 2.5, helper: 0.05, priceEstimateItem: 27 / 25 };
  const credits = { ...billing.PRICES, priceEstimateItem: billing.PRICES.priceEstimate25 / 25 };
  assert.ok(billing.PACKS.length <= 2, 'на продаже не больше двух пакетов');
  // Пакет — по среднему расходу; и если весь пакет уйдёт на самую дорогую модель дизайна, правило держится (состав пакета
  // закреплён описанием в App Store).
  const average = { ...unit, json: 11.9 };
  for (const pack of billing.PACKS) {
    const margins = (costs) => {
      const packCost = Object.entries(pack.grants).reduce((sum, [kind, n]) => sum + costs[kind] * n, 0);
      return [(pack.rub * 0.905) / packCost - 1, (pack.usd * 82.13 * 0.85 * 0.94) / packCost - 1];
    };
    const [site, apple] = margins(average);
    for (const m of [site, apple]) assert.ok(m >= 0.95 && m <= 2.0, `${pack.id}: ${Math.round(site * 100)} % / ${Math.round(apple * 100)} %`);
    for (const m of margins(unit)) assert.ok(m >= 0.8, `${pack.id} (дорогая модель): ${Math.round(m * 100)} %`);
    // Те же функции за кредиты (пакет 100 кредитов: 1 190 ₽ / $14,99) — дороже пакета.
    // Цены рынка за кредиты считаются листами по 25 строк.
    const asCredits = Object.entries(pack.grants).reduce((sum, [kind, n]) =>
      sum + (kind === 'priceEstimateItem' ? Math.ceil(n / 25) * billing.PRICES.priceEstimate25 : credits[kind] * n), 0);
    assert.ok(pack.rub < asCredits * 11.9 && pack.usd < asCredits * 0.1499, `${pack.id}: в пакете не дешевле (${asCredits} кр.)`);
  }
  // Снятые с продажи пакеты не продаются, но покупка по ним засчитывается.
  for (const old of billing.RETIRED_PACKS) {
    assert.ok(!billing.PRODUCTS.some((p) => p.id === old.id), `${old.id} в продаже`);
    assert.equal(billing.product(old.apple)?.id, old.id);
  }
});

test('estimates from documents are paid per sheet and per 6 000 characters; 100 sheets max', () => {
  assert.equal(billing.price('smeta', { pages: 2 }), 18);
  assert.equal(billing.price('smeta', { pages: 100 }), 18 + 98 * 8);
  assert.equal(billing.price('smeta', { pages: 500 }), 18 + 98 * 8);
  assert.equal(billing.price('smeta', { textChars: 60_000 }), 18 + 8 * 8);
  // Цены по рынку: лист до 25 строк — 7 кредитов (≈ 70 ₽), следующий лист — ещё 7.
  assert.equal(billing.price('priceEstimate', { items: 20 }), 7);
  assert.equal(billing.price('priceEstimate', { items: 25 }), 7);
  assert.equal(billing.price('priceEstimate', { items: 26 }), 14);
  assert.equal(billing.price('priceEstimate', { items: 0 }), 7);
});

test('credits are taken before the work; a short balance stops it with 402; a failure gives them back', () => {
  billing.reset();
  const id = ID(1);
  billing.account(id, '1.1.1.1', { attested: true });
  assert.equal(billing.account(id).credits, 10);
  assert.equal(billing.charge(id, 'json'), 7);
  assert.throws(() => billing.charge(id, 'json'), (e) => e.status === 402 && /Недостаточно кредитов/.test(e.message));
  billing.refund(id, 'json', 7);
  assert.equal(billing.account(id).credits, 10);
});

test('the helper is free 20 times a day, then 1 credit', () => {
  billing.reset();
  const id = ID(2);
  billing.account(id, '2.2.2.2', { attested: true });
  for (let i = 0; i < 20; i += 1) assert.equal(billing.charge(id, 'helper'), 0);
  assert.equal(billing.charge(id, 'helper'), 1);
  assert.equal(billing.account(id).credits, 9);
});

test('баланс: freeUsed — сколько бесплатных вопросов ушло сегодня, вчерашние не в счёт', () => {
  billing.reset();
  const id = ID(3);
  billing.account(id, '3.3.3.3', { attested: true });
  assert.deepEqual(billing.me(id).freeUsed, {});
  for (let i = 0; i < 3; i += 1) billing.charge(id, 'helper');
  assert.deepEqual(billing.me(id).freeUsed, { helper: 3 });
  // Ответ — копия: правка снаружи счётчик не меняет.
  billing.me(id).freeUsed.helper = 0;
  assert.equal(billing.me(id).freeUsed.helper, 3);
  for (let i = 0; i < 18; i += 1) billing.charge(id, 'helper');
  assert.equal(billing.me(id).freeUsed.helper, 20, 'платный вопрос в бесплатные не идёт');
  billing.account(id).freeDay = '2000-01-01';
  assert.deepEqual(billing.me(id).freeUsed, {}, 'новый день — счёт с нуля');
});

test('подарочные кредиты: только подлинному приложению (App Attest), не больше 10 установок с адреса за 30 дней', () => {
  billing.reset();
  // Без подтверждения подлинности подарок ждёт; с ним — приходит.
  assert.equal(billing.account(ID(100), '9.9.9.9').credits, 0);
  assert.equal(billing.account(ID(100)).welcomePending, true);
  assert.equal(billing.account(ID(100), '9.9.9.9', { attested: true }).credits, 10);
  assert.equal(billing.account(ID(100), '9.9.9.9', { attested: true }).credits, 10); // второй раз не даётся
  const gifts = Array.from({ length: 11 }, (_, n) => billing.account(ID(101 + n), '9.9.9.9', { attested: true }).credits);
  assert.deepEqual(gifts, [10, 10, 10, 10, 10, 10, 10, 10, 10, 0, 0]); // 10 с одного адреса (вместе с первым)
});

test('подарки в сутки ограничены на всех: сверх лимита — на следующий день', () => {
  billing.reset();
  const cap = billing.welcomeCap();
  for (let n = 0; n < cap; n += 1) assert.equal(billing.account(ID(1000 + n), `10.0.${n >> 8}.${n & 255}`, { attested: true }).credits, 10);
  const late = billing.account(ID(5000), '10.9.9.9', { attested: true });
  assert.equal(late.credits, 0);
  assert.equal(late.welcomePending, true);
});

test('a purchase counts once (repeated webhook / sync); a refund takes the credits back even below zero', () => {
  billing.reset();
  const id = ID(3);
  billing.account(id, '3.3.3.3', { attested: true });
  assert.equal(billing.grant(id, 'credits_100', 'yookassa', 'yk:1').duplicate, false);
  assert.equal(billing.grant(id, 'credits_100', 'yookassa', 'yk:1').duplicate, true);
  assert.equal(billing.account(id).credits, 110);
  assert.throws(() => billing.charge(id, 'smeta', { pages: 100 }), (e) => e.status === 402); // 802 > 110
});

test('refund below zero blocks further use', () => {
  billing.reset();
  const id = ID(4);
  billing.account(id, '4.4.4.4', { attested: true });
  billing.grant(id, 'credits_100', 'yookassa', 'yk:2');
  // 10 приветственных + 100 − смета на 7 листов (18 + 5 × 8 = 58) = 52.
  billing.charge(id, 'smeta', { pages: 7 });
  assert.equal(billing.account(id).credits, 52);
  billing.revoke('yk:2', 'yookassa');
  assert.equal(billing.account(id).credits, -48);
  assert.throws(() => billing.charge(id, 'material'), (e) => e.status === 402);
});

test('plans: credits at once, the plan until its end; yearly plans top up monthly', () => {
  billing.reset();
  const id = ID(5);
  billing.account(id, '5.5.5.5', { attested: true });
  billing.grant(id, 'pro_year', 'yookassa', 'yk:3');
  const acc = billing.account(id);
  assert.equal(acc.credits, 90);
  assert.equal(acc.plan.id, 'pro');
  acc.plan.monthly.next = new Date(Date.now() - 1000).toISOString();
  billing.monthlyTopUp(id);
  assert.equal(billing.account(id).credits, 170);
});

test('ЮKassa: payment by account number, credits only after ЮKassa itself confirms the payment', async () => {
  billing.reset();
  process.env.YOOKASSA_SHOP_ID = '1'; process.env.YOOKASSA_SECRET_KEY = 'k';
  const id = ID(6);
  const code = billing.account(id, '6.6.6.6', { attested: true }).code;
  const calls = [];
  payments.setFetch(async (url, options) => {
    calls.push({ url, body: options.body && JSON.parse(options.body) });
    if (url.endsWith('/payments')) return new Response(JSON.stringify({ id: '2f1e4c5d-000f-5000-9000-1a2b3c4d5e6f', confirmation: { confirmation_url: 'https://yoomoney.ru/pay' } }), { status: 200 });
    return new Response(JSON.stringify({ id: '2f1e4c5d-000f-5000-9000-1a2b3c4d5e6f', status: 'succeeded', paid: true, metadata: { installId: id, product: 'credits_500' } }), { status: 200 });
  });
  const created = await payments.createYookassa({ code, email: 'a@b.ru', product: 'credits_500', method: 'sbp', origin: 'https://x' });
  assert.equal(created.url, 'https://yoomoney.ru/pay');
  assert.equal(calls[0].body.amount.value, '5490.00');
  assert.equal(calls[0].body.payment_method_data.type, 'sbp');
  assert.equal(calls[0].body.receipt.customer.email, 'a@b.ru');
  await payments.yookassaWebhook({ event: 'payment.succeeded', object: { id: '2f1e4c5d-000f-5000-9000-1a2b3c4d5e6f', status: 'succeeded', metadata: { installId: id, product: 'credits_1500' } } });
  await payments.yookassaWebhook({ event: 'payment.succeeded', object: { id: '2f1e4c5d-000f-5000-9000-1a2b3c4d5e6f' } });
  assert.equal(billing.account(id).credits, 510); // 10 welcome + 500 — the forged body (1500) is ignored, the repeat is not paid twice
  await assert.rejects(payments.createYookassa({ code: 'SP-0000-0000', email: 'a@b.ru', product: 'credits_100' }), (e) => e.status === 404);
  payments.setFetch();
});

test('App Store: only transactions signed by the Apple chain count; forged ones are rejected', () => {
  billing.reset();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ca-'));
  const sh = (args) => execFileSync('openssl', args, { cwd: dir, stdio: 'pipe' });
  const ec = (name) => sh(['ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', `${name}.key`]);
  ec('root'); ec('mid'); ec('leaf');
  sh(['req', '-new', '-x509', '-key', 'root.key', '-subj', '/CN=Root', '-days', '30', '-out', 'root.pem']);
  fs.writeFileSync(path.join(dir, 'ca.ext'), 'basicConstraints=critical,CA:TRUE\n1.2.840.113635.100.6.2.1=DER:05:00\n');
  fs.writeFileSync(path.join(dir, 'leaf.ext'), 'basicConstraints=critical,CA:FALSE\n1.2.840.113635.100.6.11.1=DER:05:00\n');
  sh(['req', '-new', '-key', 'mid.key', '-subj', '/CN=Mid', '-out', 'mid.csr']);
  sh(['x509', '-req', '-in', 'mid.csr', '-CA', 'root.pem', '-CAkey', 'root.key', '-CAcreateserial', '-days', '30', '-extfile', 'ca.ext', '-out', 'mid.pem']);
  sh(['req', '-new', '-key', 'leaf.key', '-subj', '/CN=Leaf', '-out', 'leaf.csr']);
  sh(['x509', '-req', '-in', 'leaf.csr', '-CA', 'mid.pem', '-CAkey', 'mid.key', '-CAcreateserial', '-days', '30', '-extfile', 'leaf.ext', '-out', 'leaf.pem']);
  const der = (name) => new crypto.X509Certificate(fs.readFileSync(path.join(dir, `${name}.pem`))).raw.toString('base64');
  const root = new crypto.X509Certificate(fs.readFileSync(path.join(dir, 'root.pem')));
  const sign = (payload, key = 'leaf', cert = 'leaf') => {
    const head = Buffer.from(JSON.stringify({ alg: 'ES256', x5c: [der(cert), der('mid'), der('root')] })).toString('base64url');
    const body = Buffer.from(JSON.stringify(payload)).toString('base64url');
    const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key: fs.readFileSync(path.join(dir, `${key}.key`)), dsaEncoding: 'ieee-p1363' }).toString('base64url');
    return `${head}.${body}.${sig}`;
  };
  const id = ID(7);
  const tx = { bundleId: 'com.sochiart.markaryan', productId: 'smetapro.credits.100', transactionId: '2000001', appAccountToken: id.toLowerCase() };
  const payload = payments.verifyAppleJWS(sign(tx), { rootFingerprint: root.fingerprint256 });
  assert.equal(payload.transactionId, '2000001');
  assert.throws(() => payments.verifyAppleJWS(sign(tx)), /не от Apple/); // the real Apple root is required by default
  assert.throws(() => payments.verifyAppleJWS(sign(tx, 'mid'), { rootFingerprint: root.fingerprint256 }), /не сходится/);
  // Лист той же цепочки, но выданный не для подписи покупок, — не подходит.
  sh(['x509', '-req', '-in', 'leaf.csr', '-CA', 'mid.pem', '-CAkey', 'mid.key', '-CAcreateserial', '-days', '30', '-out', 'other.pem']);
  assert.throws(() => payments.verifyAppleJWS(sign(tx, 'leaf', 'other'), { rootFingerprint: root.fingerprint256 }), /не от Apple/);
  billing.account(id, '7.7.7.7', { attested: true });
  assert.equal(payments.applyAppleTransaction(id, payload).status, 'ok');
  assert.equal(payments.applyAppleTransaction(id, payload).duplicate, true);
  assert.equal(billing.account(id).credits, 110);
  assert.throws(() => payments.applyAppleTransaction(ID(8), payload), (e) => e.status === 403); // another person's purchase
});

test('пакеты функций: сначала пакет, потом кредиты; возврат единицы при сбое; остаток листов сметы — кредитами', () => {
  billing.reset();
  const id = ID(9);
  billing.account(id, '9.9.9.9', { attested: true });
  billing.grant(id, 'pack_room', 'yookassa', 'yk:pack1');
  const acc = billing.account(id);
  assert.equal(acc.packs.json, 3);
  assert.equal(billing.charge(id, 'json'), 0);
  assert.equal(acc.packs.json, 2);
  assert.equal(acc.credits, 10); // кредиты не тронуты
  billing.refund(id, 'json', 0);
  assert.equal(acc.packs.json, 3); // ИИ не справился — единица вернулась
  assert.equal(billing.charge(id, 'priceEstimate', { items: 35 }), 7); // 30 из пакета + 5 строк = лист, 7 кредитов
  assert.equal(acc.packs.priceEstimateItem, 0);
  billing.grant(id, 'pack_smeta', 'yookassa', 'yk:pack2');
  // 12 листов: 2 входят в смету, 8 — листы пакета, 2 сверх — 28 кредитов, а на балансе 2 → отказ, пакет не тронут.
  assert.throws(() => billing.charge(id, 'smeta', { pages: 12 }), (e) => e.status === 402);
  assert.equal(billing.account(id).packs.smeta, 1);
  assert.equal(billing.charge(id, 'smeta', { pages: 10 }), 0);
  assert.equal(billing.account(id).packs.smeta, 0);
});

test('бюджет вызова: у любого товара кредит — не меньше опоры, от которой считается потолок вызова', () => {
  for (const p of billing.PRODUCTS.filter((x) => x.credits > 0 || x.grants)) {
    // Единица пакета расходует не больше своего потолка (PACK_UNIT_CREDITS — кадры по цене 01.12).
    const credits = p.grants ? Object.entries(p.grants).reduce((t, [kind, n]) => t + n * (kind === 'priceEstimateItem' ? billing.PRICES.priceEstimate25 / 25 : (billing.PACK_UNIT_CREDITS[kind] ?? billing.PRICES[kind]) || 0), 0)
      : p.monthly ? p.credits * 12 : p.credits;
    const apple = (p.usd * billing.RUB_PER_USD_INCOME * 0.7 * 0.94) / credits;
    const site = (p.rub * 0.965 * 0.94) / credits;
    assert.ok(apple >= billing.CREDIT_FLOOR_RUB, `${p.id}: App Store ${apple.toFixed(2)} ₽ за кредит`);
    assert.ok(site >= billing.CREDIT_FLOOR_RUB, `${p.id}: сайт ${site.toFixed(2)} ₽ за кредит`);
  }
  // Подписка выгоднее пакетов кредитов: за кредит дешевле, чем 100 и 500 кредитов отдельно.
  const perCredit = (id) => { const p = billing.product(id); return p.usd / (p.monthly ? p.credits * 12 : p.credits); };
  for (const plan of ['pro_month', 'pro_year', 'business_month']) {
    assert.ok(perCredit(plan) < perCredit('credits_100') && perCredit(plan) < perCredit('credits_500'), plan);
  }
});

test('бюджет вызова: кредиты × худшая цена кредита; дороже цены — доплата из запаса; сбой — возврат за вычетом потраченного', () => {
  billing.reset();
  const id = ID(20);
  billing.account(id, '20.0.0.1', { attested: true });
  billing.grant(id, 'credits_100', 'appstore', 'as:budget1');
  const call = billing.chargeCall(id, 'json');
  assert.equal(call.credits, 7);
  assert.equal(call.extraCredits, 7);
  assert.ok(Math.abs(call.budgetUsd - (14 * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST) < 1e-9);
  // Ответ обошёлся в 10 кредитов по худшей цене — дописано 3 сверх цены, не больше запаса.
  const usd10 = (10 * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST;
  assert.equal(billing.settle(id, 'json', undefined, usd10, call.extraCredits), 3);
  assert.equal(billing.account(id).credits, 110 - 7 - 3);
  // Дешевле цены — ничего не дописывается.
  billing.chargeCall(id, 'json');
  assert.equal(billing.settle(id, 'json', undefined, 0.01, 7), 0);
  // Сбой после траты на 1 кредит: вернулся 1 из 2.
  billing.chargeCall(id, 'chat');
  assert.equal(billing.refund(id, 'chat', 2, { costUsd: (0.5 * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST }), 1);
  // Бесплатный вызов помощника — маленький бюджет, без доплаты.
  const free = billing.chargeCall(id, 'helper');
  assert.equal(free.free, true);
  assert.equal(free.extraCredits, 0);
  assert.ok(free.budgetUsd * billing.RUB_PER_USD_COST <= 2.0001);
});

test('сбой после оплаты кредитами не возвращает единицу пакета прошлого вызова', () => {
  billing.reset();
  const id = ID(21);
  billing.account(id, '21.0.0.1', { attested: true });
  billing.grant(id, 'pack_smeta', 'yookassa', 'yk:p21');
  billing.grant(id, 'credits_100', 'yookassa', 'yk:c21');
  assert.equal(billing.charge(id, 'smeta', { pages: 2 }), 0); // из пакета
  assert.equal(billing.account(id).packs.smeta, 0);
  assert.equal(billing.charge(id, 'smeta', { pages: 2 }), 18); // пакета больше нет — кредитами
  billing.refund(id, 'smeta', 18);
  assert.equal(billing.account(id).packs.smeta, 0); // единица первой (удачной) сметы не возвращается
  assert.equal(billing.account(id).credits, 110);
});

test('пробный период: 20 кредитов на пробу один раз, полный пакет — с первой оплатой', () => {
  billing.reset();
  const id = ID(22);
  billing.account(id, '22.0.0.1', { attested: true });
  const week = Date.now() + 7 * 86_400_000;
  const trial = { bundleId: 'com.sochiart.markaryan', productId: 'smetapro.pro.monthly2', transactionId: 't1', appAccountToken: id.toLowerCase(), offerType: 1, offerDiscountType: 'FREE_TRIAL', price: 0, expiresDate: week };
  assert.equal(payments.applyAppleTransaction(id, trial).status, 'ok');
  let acc = billing.account(id);
  assert.equal(acc.credits, 10 + billing.TRIAL_CREDITS);
  assert.equal(acc.plan.trial, true);
  assert.equal(acc.netRub, 0);
  // Второй пробный период на этом аккаунте кредитов не даёт.
  payments.applyAppleTransaction(id, { ...trial, transactionId: 't2' });
  assert.equal(billing.account(id).credits, 10 + billing.TRIAL_CREDITS);
  // Первая оплата после пробного периода — полный пакет месяца.
  payments.applyAppleTransaction(id, { ...trial, transactionId: 't3', offerType: undefined, offerDiscountType: undefined, price: 12990, expiresDate: week + 30 * 86_400_000 });
  acc = billing.account(id);
  assert.equal(acc.credits, 10 + billing.TRIAL_CREDITS + 100);
  assert.ok(acc.netRub > 600);
  assert.equal(acc.plan.trial, undefined);
});

test('годовая подписка: 12 раз по 80 кредитов, не больше; возврат денег забирает все выданные', () => {
  billing.reset();
  const id = ID(23);
  billing.account(id, '23.0.0.1', { attested: true });
  billing.grant(id, 'pro_year', 'appstore', 'as:year1', { until: new Date(Date.now() + 366 * 86_400_000).toISOString() });
  for (let i = 0; i < 14; i += 1) {
    billing.account(id).plan.monthly && (billing.account(id).plan.monthly.next = new Date(Date.now() - 1000).toISOString());
    billing.monthlyTopUp(id);
  }
  assert.equal(billing.account(id).credits, 10 + 80 * 12);
  billing.revoke('as:year1', 'appstore');
  assert.equal(billing.account(id).credits, 10);
  assert.ok(Date.parse(billing.account(id).plan.until) <= Date.now());
});

test('переход на подписку выше: неиспользованная часть старой забирается', () => {
  billing.reset();
  const id = ID(24);
  billing.account(id, '24.0.0.1', { attested: true });
  const now = Date.now();
  const old = { bundleId: 'com.sochiart.markaryan', productId: 'smetapro.pro.monthly2', transactionId: 'u1', appAccountToken: id.toLowerCase(), purchaseDate: now - 10 * 86_400_000, expiresDate: now + 20 * 86_400_000, price: 12990 };
  payments.applyAppleTransaction(id, old);
  assert.equal(billing.account(id).credits, 110);
  payments.applyAppleTransaction(id, { ...old, revocationDate: now, isUpgraded: true });
  assert.equal(billing.account(id).credits, 110 - Math.round(100 * (20 / 30)));
});

test('аккаунт, который потратил больше, чем принёс (возврат денег после траты), останавливается', () => {
  billing.reset();
  const id = ID(25);
  billing.account(id, '25.0.0.1', { attested: true });
  billing.grant(id, 'credits_100', 'appstore', 'as:r25');
  billing.spent(id, 600 / billing.RUB_PER_USD_COST); // потратили на ИИ 600 ₽
  assert.equal(billing.charge(id, 'chat'), 2);
  billing.revoke('as:r25', 'appstore'); // Apple вернул деньги
  billing.account(id).credits = 50; // даже с кредитами на балансе
  assert.throws(() => billing.charge(id, 'chat'), (e) => e.status === 402 && /приостановлены/.test(e.message));
});

test('кадр из пакета — потолок по цене пакета, за кредиты — по новой цене', () => {
  const saved = process.env.BILLING_ENABLED;
  process.env.BILLING_ENABLED = '1';
  try {
    billing.reset();
    const id = ID(777);
    billing.account(id, '7.7.7.7', { attested: true });
    billing.grant(id, 'pack_renovation', 'yookassa', 'yk:pack-budget');
    const acc = billing.account(id);
    acc.credits = 0;
    const fromPack = billing.chargeCall(id, 'imageEdit');
    assert.equal(fromPack.pack, true);
    assert.equal(fromPack.credits, 0);
    // 2 × 6,5 ₽ / 90 ≈ $0,144 — кадр Nano Banana Pro ($0,14) помещается, а выше выручки пакета не уходит.
    assert.ok(Math.abs(fromPack.budgetUsd - (2 * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST) < 1e-9);
    // Картинка по словам — тот же кадр пакета.
    const left = acc.packs.imageEdit;
    assert.equal(billing.chargeCall(id, 'image').pack, true);
    assert.equal(acc.packs.imageEdit, left - 1);
    acc.packs.imageEdit = 0;
    acc.credits = 10;
    const paid = billing.chargeCall(id, 'imageEdit');
    assert.equal(paid.credits, billing.PRICES.imageEdit);
    assert.ok(paid.budgetUsd >= (billing.PRICES.imageEdit * billing.CREDIT_FLOOR_RUB) / billing.RUB_PER_USD_COST);
  } finally {
    if (saved === undefined) delete process.env.BILLING_ENABLED; else process.env.BILLING_ENABLED = saved;
  }
});

test('срочная запись: фоновая, начатая раньше со старым состоянием, поверх неё не ложится', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'save-order-')), before = config.dataDir, write = fs.promises.writeFile;
  const id = '00000000-0000-4000-8000-0000000009a1', file = path.join(dir, 'billing.json');
  const started = [];
  const opened = async (n) => { for (let i = 0; i < 500 && started.length < n; i += 1) await new Promise((r) => setTimeout(r, 10)); return started[n - 1]; };
  // Диск «думает»: каждая фоновая запись ждёт, пока её отпустят.
  fs.promises.writeFile = (...args) => new Promise((resolve) => { started.push(resolve); }).then(() => write(...args));
  try {
    config.dataDir = dir;
    billing.reset();
    billing.account(id).credits = 7;
    billing.chargeCall(id, 'helper');
    const first = await opened(1);
    assert.ok(first, 'фоновая запись началась');
    billing.forgetInstall(id);
    billing.erasureDone(id);
    assert.ok(!fs.readFileSync(file, 'utf8').includes(id), 'срочная запись — сразу на диске');
    first();
    await new Promise((r) => setTimeout(r, 100));
    assert.ok(!fs.readFileSync(file, 'utf8').includes(id), 'опоздавшая запись файла не тронула');
  } finally {
    fs.promises.writeFile = write;
    for (const go of started) go();
    await new Promise((r) => setTimeout(r, 50));
    billing.reset();
    config.dataDir = before;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
