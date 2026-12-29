// Общие предохранители маршрутов: разбор адреса, размер и память запросов, место на диске, число попыток,
// имена «из языка» вместо номеров, пределы на адрес, состав ответов.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const big = (bytes) => 'x'.repeat(bytes);
/** Запрос с адресом, который fetch поправил бы сам. */
const raw = (server, address) => new Promise((resolve, reject) => {
  const { port } = new URL(server.base);
  http.get({ port, host: '127.0.0.1', path: address }, (r) => { r.resume(); resolve(r.statusCode); }).on('error', reject);
});
const from = (n) => ({ 'X-Forwarded-For': `203.0.113.${n}` });

test('кривой адрес, номер установки «как имя в языке» — отказ, а не ошибка сервера', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1' } });
  for (const address of ['//', '/\\', '//[']) assert.ok([400, 404].includes(await raw(server, address)), address);
  assert.equal((await server.api('propertyIsEnumerable', 'GET', '/v1/billing/me')).status, 400);
  assert.doesNotMatch(server.log, /TypeError/);
  assert.equal((await server.api(install(1), 'POST', '/v1/media', { kind: 'constructor', plan: {} })).status, 400);
  const ticket = (await server.api(install(1), 'POST', '/v1/support/tickets', { topic: 'constructor', text: 'проверка темы' })).body;
  assert.equal(ticket.topic, 'other');
  assert.equal((await server.api(install(1), 'GET', '/v1/hh/orders/constructor/responses')).status, 404);
  assert.equal((await server.api(install(1), 'GET', '/v1/avito/orders/__proto__/responses')).status, 404);
});

test('свободное соединение живёт дольше, чем держит его прокси (Caddy — 120 с)', async (t) => {
  const server = await startServer(t);
  const { headers } = await server.api(null, 'GET', '/health');
  assert.ok(Number(/timeout=(\d+)/.exec(headers.get('keep-alive'))?.[1]) > 120, String(headers.get('keep-alive')));
});

test('открытые адреса не принимают больших тел', async (t) => {
  const server = await startServer(t);
  for (const [address, bytes] of [['/v1/house/estimate', 1_000_000], ['/v1/metal/estimate', 1_000_000], ['/v1/report', 200_000], ['/v1/partners/some-partner/events', 20_000]]) {
    assert.equal((await server.api(null, 'POST', address, { note: big(bytes) })).status, 413, address);
  }
});

test('память под запросы — общая: один адрес не занимает больше четверти, после ответа она свободна', async (t) => {
  const server = await startServer(t, { env: { BODIES_MAX_MB: '4' } });
  const send = (bytes, n) => server.api(install(2), 'POST', '/v1/share', { title: 'Объект', text: 'текст', note: big(bytes) }, from(n));
  const refused = await send(1_500_000, 1);
  assert.equal(refused.status, 503);
  assert.equal(refused.body.code, 'busy');
  assert.equal(refused.body.retryable, true);
  for (let i = 0; i < 12; i += 1) assert.equal((await send(700_000, 1)).status, 200, `запрос ${i}`);
});

test('диск почти полон: загрузки ждут, остальное работает', async (t) => {
  const server = await startServer(t, { env: { DISK_MIN_FREE_MB: '1000000000', BILLING_ENABLED: '1', ATTEST_MODE: 'off' } });
  const usdz = Buffer.concat([Buffer.from('PK'), Buffer.alloc(300_000, 1)]);
  const model = await server.api(install(3), 'PUT', '/v1/share/model?title=x', usdz);
  assert.equal(model.status, 503);
  assert.equal(model.body.code, 'busy');
  assert.equal((await server.api(install(3), 'POST', '/v1/objects', { workspace: { id: 'a', note: big(300_000) } })).status, 503);
  const tender = (await server.api(install(3), 'POST', '/v1/tenders', { title: 'Т', lines: [{ name: 'Пол', unit: 'м²', quantity: 1 }] })).body.id;
  assert.ok(tender);
  assert.equal((await server.api(install(3), 'PUT', `/v1/tenders/${tender}/pictures/1`, Buffer.alloc(300_000, 1))).status, 503);
  assert.equal((await server.api(install(3), 'GET', '/v1/billing/me')).status, 200);
  assert.equal((await server.api(install(3), 'POST', '/v1/support/tickets', { text: 'Не грузится' })).status, 200);
});

test('неверный ключ владельца и код объекта: попытки считаются, верный с другого адреса работает', async (t) => {
  const server = await startServer(t, { env: { HH_ADMIN_KEY: 'owner-key-for-tests', PARTNERS_ADMIN_KEY: 'owner-key-for-tests' } });
  const key = (value, n) => server.api(null, 'GET', '/v1/market/owner', undefined, { 'X-Admin-Key': value, ...from(n) });
  const answers = [];
  for (let i = 0; i < 14; i += 1) answers.push((await key(`guess-${i}`, 5)).status);
  assert.equal(answers[0], 403);
  assert.equal(answers.at(-1), 429);
  assert.equal((await server.api(null, 'GET', '/v1/admin/partners', undefined, { 'X-Admin-Key': 'x', ...from(5) })).status, 429);
  assert.equal((await key('owner-key-for-tests', 6)).status, 200);

  const { code } = (await server.api(install(4), 'POST', '/v1/objects', { workspace: { id: 'w1' } }, from(7))).body;
  const codes = [];
  for (let i = 0; i < 45; i += 1) codes.push((await server.api(install(5), 'GET', `/v1/objects/AAAA${String(2222 + i).replace(/[01]/g, '9')}`, undefined, from(8))).status);
  assert.equal(codes[0], 404);
  assert.equal(codes.at(-1), 429);
  assert.equal((await server.api(install(4), 'GET', `/v1/objects/${code}`, undefined, from(7))).status, 200);
});

test('новые обращения и ссылки считаются и на установку, и на адрес; отказ — не новая запись', async (t) => {
  const server = await startServer(t, { env: { NEW_PER_ADDRESS_PER_DAY: '20', ATTEST_MODE: 'off' } });
  const tickets = [], links = [];
  for (let i = 0; i < 25; i += 1) assert.equal((await server.api(install(600 + i), 'POST', '/v1/support/tickets', { text: '' }, from(9))).status, 400);
  for (let i = 0; i < 21; i += 1) tickets.push((await server.api(install(700 + i), 'POST', '/v1/support/tickets', { text: 'сообщение' }, from(9))).status);
  assert.deepEqual([tickets[0], tickets[19], tickets[20]], [200, 200, 429]);
  for (let i = 0; i < 21; i += 1) links.push((await server.api(install(800 + i), 'POST', '/v1/share', { title: 'x', text: 'текст' }, from(9))).status);
  assert.deepEqual([links[0], links[19], links[20]], [200, 200, 429]);
  const prices = [];
  for (let i = 0; i < 21; i += 1) prices.push((await server.api(install(900 + i), 'POST', '/v1/tenders', { title: 'x', lines: [{ name: 'Пол', unit: 'м²', quantity: 1 }] }, from(9))).status);
  assert.deepEqual([prices[0], prices[19], prices[20]], [200, 200, 429]);
  assert.equal((await server.api(install(999), 'POST', '/v1/support/tickets', { text: 'с другого адреса' }, from(10))).status, 200);
});

test('в ответах — только то, что нужно приложению; «перерисовать бесплатно» не обещаем, когда сегодня уже нельзя', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', FREE_REDRAWS_PER_DAY: '0' } });
  const { pricing } = (await server.api(install(6), 'GET', '/v1/billing/me', undefined, { 'X-App-Pricing': '2' })).body;
  assert.ok(pricing.frames);
  for (const field of ['markup', 'netRubPerCredit']) assert.ok(!(field in pricing), field);
  assert.equal(pricing.redrawsFree, false);
  assert.equal(pricing.userRedraw, false);
});

test('города без цен: список не растёт от выдуманных названий', async (t) => {
  const server = await startServer(t);
  const ask = (city, n) => server.api(null, 'GET', `/v1/market/price-book?city=${encodeURIComponent(city)}&lat=1&lon=1`, undefined, from(n));
  for (let i = 0; i < 60; i += 1) await ask(`Город ${'абвгдежзиклмнопрстуфхцчшщэюя'[i % 28]}${i}`, 11);
  await ask('<script>', 12);
  await ask('Нарьян‑Мар', 12);
  await ask('Нарьян‑Мар', 12);
  await new Promise((r) => setTimeout(r, 2_500)); // список пишется в фоне
  const list = JSON.parse(fs.readFileSync(path.join(server.dir, 'requested-cities.json'), 'utf8'));
  assert.ok(Object.keys(list).length <= 32, `городов ${Object.keys(list).length}`);
  assert.ok(!Object.values(list).some((c) => c.city.includes('<')));
  assert.equal(Object.values(list).find((c) => c.city === 'Нарьян‑Мар')?.count, 1);
});

test('страницы подключения вакансий: свои заголовки безопасности', async (t) => {
  const server = await startServer(t);
  const r = await fetch(`${server.base}/v1/auth/hh/callback?error=1`);
  assert.match(r.headers.get('content-security-policy') || '', /frame-ancestors 'none'/);
  assert.equal(r.headers.get('x-content-type-options'), 'nosniff');
});
