// Оплата на сайте: страница, возврат из банка с любым исходом, оплата не настроена.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const fake = new URL('./fake-yookassa.mjs', import.meta.url).href;
const page = (server, address) => fetch(server.base + address).then(async (r) => ({ status: r.status, text: await r.text() }));
/** Сервер с подключённой оплатой; `bank` — что сейчас говорит ЮKassa. */
async function shop(t, env = {}) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'yk-')), 'state.json');
  t.after(() => fs.rmSync(path.dirname(file), { recursive: true, force: true }));
  const read = () => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return {}; } };
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', YOOKASSA_SHOP_ID: '1', YOOKASSA_SECRET_KEY: 'k', PAY_PAGE_URL: 'https://pay.example/pay', NODE_OPTIONS: `--import ${fake}`, FAKE_YOOKASSA: file, ...env } });
  return { server, read, bank: (state) => fs.writeFileSync(file, JSON.stringify({ ...read(), ...state })) };
}
const order = (server, code, more = {}) => server.api(null, 'POST', '/v1/pay/yookassa/create', { code, email: 'a@example.ru', product: 'credits_100', method: 'sbp', ...more });

test('после банка страница говорит, что с платежом: ждём, не прошёл, оплачен', async (t) => {
  const { server, bank, read } = await shop(t);
  const mine = install(611), before = (await server.api(mine, 'GET', '/v1/billing/me')).body;
  const made = await order(server, before.code);
  assert.match(made.body.url, /^https:\/\/bank\.invalid\/pay\//);
  const back = new URL(read().made[0].confirmation.return_url);
  assert.equal(back.origin + back.pathname, 'https://pay.example/pay/done');
  assert.match(back.search, /^\?p=[\w-]{12}$/);

  const waiting = await page(server, `/pay/done${back.search}`);
  assert.match(waiting.text, /Проверяем оплату/);
  assert.doesNotMatch(waiting.text, /Спасибо|отправлен на почту/);
  assert.equal((await server.api(null, 'GET', `/v1/pay/state${back.search}`)).body.state, 'pending');

  // Банк подтвердил — кредиты приходят и без уведомления от ЮKassa, причём один раз.
  bank({ status: 'succeeded', paid: true });
  await new Promise((r) => setTimeout(r, 3_100));
  assert.equal((await server.api(null, 'GET', `/v1/pay/state${back.search}`)).body.state, 'paid');
  const paid = await page(server, `/pay/done${back.search}`);
  assert.match(paid.text, /Оплачено/);
  assert.match(paid.text, /100 кредитов/);
  await server.api(null, 'POST', '/v1/pay/yookassa/webhook', { event: 'payment.succeeded', object: { id: read().made[0].id } });
  assert.equal((await server.api(mine, 'GET', '/v1/billing/me')).body.credits, before.credits + 100);

  // Отменил в банке: деньги не списаны, можно попробовать ещё раз — номер и покупка уже вписаны.
  bank({ status: 'canceled', paid: false, cancellation_details: { reason: 'insufficient_funds' } });
  await order(server, before.code, { product: 'pack_smeta' });
  const second = new URL(read().made[1].confirmation.return_url).search;
  const failed = await page(server, `/pay/done${second}`);
  assert.match(failed.text, /Оплата не прошла/);
  assert.match(failed.text, /не хватило денег/);
  assert.match(failed.text, new RegExp(`href="/pay\\?code=${before.code}&amp;product=pack_smeta"`));

  // Перезапуск сервера: метка в адресе по‑прежнему узнаёт свой платёж.
  await server.restart();
  assert.match((await page(server, `/pay/done${second}`)).text, /Оплата не прошла/);
});

test('выключенный автоплатёж не включают ни повторное уведомление, ни страница «Оплачено»', async (t) => {
  const { server, bank, read } = await shop(t, { YOOKASSA_RECURRING: '1', BILLING_HIDDEN: '' });
  const mine = install(613), { code } = (await server.api(mine, 'GET', '/v1/billing/me')).body;
  assert.equal((await order(server, code, { product: 'pro_month', method: 'card' })).status, 200);
  bank({ status: 'succeeded', paid: true, payment_method: { id: 'pm-1', saved: true, card: { card_type: 'Visa', last4: '4242' } } });
  const { id, confirmation } = read().made[0], { search } = new URL(confirmation.return_url);
  const notice = () => server.api(null, 'POST', '/v1/pay/yookassa/webhook', { event: 'payment.succeeded', object: { id } });
  const autopay = async () => (await server.api(mine, 'GET', '/v1/billing/me')).body.autopay?.on;
  await notice();
  assert.equal(await autopay(), true);
  await server.api(mine, 'POST', '/v1/billing/autopay', { on: false });
  await notice();
  assert.equal(await autopay(), false);
  await server.restart();
  assert.match((await page(server, `/pay/done${search}`)).text, /Оплачено/);
  assert.equal(await autopay(), false);
});

test('ЮKassa спрашивают не чаще раза в 3 секунды на платёж; чужая и старая метка — общий ответ', async (t) => {
  const { server, read } = await shop(t);
  const { code } = (await server.api(install(612), 'GET', '/v1/billing/me')).body;
  await order(server, code);
  const { search } = new URL(read().made[0].confirmation.return_url);
  for (let i = 0; i < 10; i += 1) await server.api(null, 'GET', `/v1/pay/state${search}`);
  assert.equal(read().asked, 1);
  assert.equal((await server.api(null, 'GET', '/v1/pay/state?p=AAAAAAAAAAAA')).body.state, 'unknown');
  const odd = await page(server, '/pay/done');
  assert.equal(odd.status, 200);
  assert.doesNotMatch(odd.text, /Чек отправлен/);
});

test('оплата на сайте не настроена — страница говорит об этом сразу, без формы', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1' } });
  const closed = await page(server, '/pay');
  assert.equal(closed.status, 200);
  assert.doesNotMatch(closed.text, /<form/);
  assert.match(closed.text, /не работает/);
  assert.match(closed.text, /«Кредиты»/);
});

test('номера аккаунтов со страницы оплаты не подбираются', async (t) => {
  const { server } = await shop(t);
  const answers = [];
  for (let i = 0; i < 25; i += 1) answers.push((await order(server, `SP-0000-${String(i).padStart(4, '0')}`)).status);
  assert.equal(answers[0], 404);
  assert.equal(answers.at(-1), 429);
});
