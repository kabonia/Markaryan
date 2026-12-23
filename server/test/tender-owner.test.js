// Хозяин запроса цен закрывает его, удаляет и снимает выбор; заявки мастеров в каталог — через менеджера; поставщик SMS — настройками.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const [ME, OTHER, THIRD] = [install(71), install(72), install(73)];
const LINES = [{ name: 'Плитка', unit: 'м²', quantity: 20 }, { name: 'Затирка', unit: 'м²', quantity: 20 }];
const ago = (days) => new Date(Date.now() - days * 86_400_000).toISOString();

async function start(t, env = {}) {
  const server = await startServer(t, { env: { ATTEST_MODE: 'off', PUBLIC_URL: 'https://x.test', SUPPORT_ADMIN_KEY: 'admin-key-for-catalog', ...env } });
  let address = 1;
  const ok = async (id, method, url, body) => { const r = await server.api(id, method, url, body); assert.equal(r.status, 200, `${url}: ${JSON.stringify(r.body)}`); return r.body; };
  /** Мастер отправляет цены из браузера; возвращает страницу и его cookie. */
  const bid = async (id, fields, cookie) => {
    const r = await fetch(`${server.base}/t/${id}`, { method: 'POST', redirect: 'manual', body: new URLSearchParams({ name: 'Иван', phone: '+79990000001', p0: '1000', p1: '100', ...fields }), headers: { 'X-Forwarded-For': `203.0.113.${address += 1}`, ...(cookie ? { cookie } : {}) } });
    return { status: r.status, text: await r.text(), cookie: (r.headers.get('set-cookie') || '').split(';')[0] };
  };
  const open = async (id, cookie) => { const r = await fetch(`${server.base}/t/${id}`, { headers: cookie ? { cookie } : {} }); return { status: r.status, text: await r.text() }; };
  const admin = async (url, form) => {
    const r = await fetch(server.base + url, { method: form ? 'POST' : 'GET', body: form && new URLSearchParams(form), headers: { authorization: `Basic ${Buffer.from('Ольга:admin-key-for-catalog').toString('base64')}` } });
    return { status: r.status, text: await r.text() };
  };
  const file = (name) => fs.readFileSync(path.join(server.dir, name), 'utf8');
  /** Работу приняли: выбор — восемь дней назад, проверки — списком. */
  const accept = async (id, tenderId, publish = true) => {
    const view = await ok(id, 'GET', `/v1/tenders/${tenderId}`);
    await ok(id, 'POST', `/v1/tenders/${tenderId}/choose`, { bidId: view.bids[0].id });
    const f = path.join(server.dir, 'tenders', `${tenderId}.json`);
    fs.writeFileSync(f, fs.readFileSync(f, 'utf8').replace(/"chosenAt":"[^"]+"/, `"chosenAt":"${ago(8)}"`));
    return ok(id, 'POST', `/v1/tenders/${tenderId}/review`, { items: Array(4).fill({ kind: 'flatness_wall_tile', deviationMm: 1, toleranceMm: 3 }), publish });
  };
  return { server, ok, bid, open, admin, file, accept };
}

test('закрыть и удалить: только хозяин; полученные цены остаются до удаления, мастер видит, что запрос закрыт', async (t) => {
  const { server, ok, bid, open } = await start(t);
  const { id } = await ok(ME, 'POST', '/v1/tenders', { title: 'Ванная', city: 'Сочи', lines: LINES });
  const sent = await bid(id, { comment: 'Секретный комментарий' });
  assert.equal(sent.status, 200);
  for (const [method, url] of [['POST', `/v1/tenders/${id}/close`], ['DELETE', `/v1/tenders/${id}`]]) assert.equal((await server.api(OTHER, method, url, method === 'POST' ? {} : undefined)).status, 404);

  const closed = await ok(ME, 'POST', `/v1/tenders/${id}/close`, {});
  assert.ok(closed.stoppedAt);
  assert.equal(closed.bids.length, 1);
  assert.equal((await ok(ME, 'POST', `/v1/tenders/${id}/close`, {})).stoppedAt, closed.stoppedAt, 'повтор ничего не меняет');
  const stranger = await open(id);
  assert.equal(stranger.status, 410);
  assert.match(stranger.text, /Запрос закрыт/);
  const late = await bid(id, { name: 'Пётр', phone: '+79990000002' });
  assert.deepEqual([late.status, /закрыл этот запрос/.test(late.text)], [410, true]);
  // Свои цены мастер видит и после закрытия — и может убрать; заказчик — выбрать.
  const mine = await open(id, sent.cookie);
  assert.equal(mine.status, 200);
  assert.match(mine.text, /Заказчик закрыл этот запрос\./);
  assert.match(mine.text, /Убрать моё предложение/);
  assert.equal((await ok(ME, 'POST', `/v1/tenders/${id}/choose`, { bidId: closed.bids[0].id })).winner, closed.bids[0].id);

  assert.deepEqual(await ok(ME, 'DELETE', `/v1/tenders/${id}`), { id, deleted: true });
  assert.equal((await server.api(ME, 'GET', `/v1/tenders/${id}`)).status, 404);
  assert.deepEqual((await ok(ME, 'GET', '/v1/tenders')).tenders, []);
  assert.equal((await open(id)).status, 410);
  assert.equal((await open(id, sent.cookie)).status, 410);
  const left = fs.readdirSync(server.dir, { recursive: true, withFileTypes: true }).filter((e) => e.isFile()).map((e) => fs.readFileSync(path.join(e.parentPath, e.name), 'utf8')).join('\n');
  assert.doesNotMatch(left, /79990000001|Секретный комментарий|Ванная/);
  await server.restart();
  assert.equal((await open(id)).status, 410, 'и после перезапуска');
});

test('снять выбор: мастера снова присылают цены; после приёмки — нельзя, а удаление рейтинг не меняет', async (t) => {
  const { server, ok, bid, open, accept } = await start(t);
  const { id } = await ok(ME, 'POST', '/v1/tenders', { title: 'Ванная', city: 'Сочи', lines: LINES });
  await bid(id, {});
  const [first] = (await ok(ME, 'GET', `/v1/tenders/${id}`)).bids;
  await ok(ME, 'POST', `/v1/tenders/${id}/choose`, { bidId: first.id });
  assert.equal((await bid(id, { name: 'Пётр', phone: '+79990000002' })).status, 409);
  assert.equal((await server.api(ME, 'POST', `/v1/tenders/${id}/choose`, {})).status, 400, 'пустой запрос — не «передумал»');
  const back = await ok(ME, 'POST', `/v1/tenders/${id}/choose`, { bidId: null });
  assert.deepEqual([back.winner, back.closed, back.chosenAt], [null, false, null]);
  assert.equal((await bid(id, { name: 'Пётр', phone: '+79990000002' })).status, 200);
  const { rating, contractorUrl } = await accept(ME, id);
  assert.equal(rating.checks, 4);
  assert.equal((await server.api(ME, 'POST', `/v1/tenders/${id}/choose`, { bidId: '' })).status, 409);
  await ok(ME, 'DELETE', `/v1/tenders/${id}`);
  const page = await (await fetch(server.base + new URL(contractorUrl).pathname)).text();
  assert.match(page, /100 % проверок в норме/);
  assert.equal((await open(id)).status, 410);
});

test('заявка в каталог без SMS: менеджер позвонил и подтвердил — мастер виден в городе после приёмок у двух заказчиков', async (t) => {
  const { server, ok, bid, admin, file, accept } = await start(t);
  const ask = async (who, fields = {}) => {
    const { id } = await ok(who, 'POST', '/v1/tenders', { title: 'Ванная', city: 'Сочи', lines: LINES });
    return { id, page: await bid(id, { listed: '1', trade: 'tiler', company: 'Плитка+', ...fields }) };
  };
  const catalog = async () => (await ok(ME, 'GET', `/v1/contractors?city=${encodeURIComponent('Сочи')}`)).contractors;
  const first = await ask(ME), second = await ask(OTHER);
  assert.match(first.page.text, /Заявка в каталог принята/);
  assert.match(first.page.text, /Позвоним по номеру \+7 999 000‑00‑01/);
  await accept(ME, first.id); await accept(OTHER, second.id);
  assert.deepEqual(await catalog(), [], 'без подтверждения — не виден');

  assert.match((await admin('/support/admin')).text, /Заявки в каталог мастеров: 1</);
  const list = (await admin('/support/admin/catalog')).text;
  for (const text of ['Иван', 'Плитка\\+', 'tel:\\+79990000001', 'Сочи', 'Плитка', 'заказчиков 2']) assert.match(list, new RegExp(text));
  const field = (name) => new RegExp(`name="${name}" value="([^"]+)"`).exec(list)[1];
  const form = { cid: field('cid'), action: 'list', token: field('token'), answer: 'yes' };
  assert.match((await admin('/support/admin/catalog', { ...form, token: 'чужой' })).text, /Страница устарела/);
  assert.deepEqual(await catalog(), []);
  assert.match((await admin('/support/admin/catalog', form)).text, /Иван: подтверждено/);
  const [shown] = await catalog();
  assert.deepEqual([shown.name, shown.company, shown.phone, shown.trades], ['Иван', 'Плитка+', '+79990000001', ['tiler']]);
  const consent = Object.values(JSON.parse(file('contractors.json')))[0].listed.consent;
  assert.deepEqual([consent.by, consent.who], ['call', 'Ольга']);
  const journal = JSON.parse(file('catalog.log').trim());
  assert.deepEqual([journal.who, journal.action, journal.yes], ['Ольга', 'list', true]);
  assert.match((await admin('/support/admin/catalog', form)).text, /уже разобрана/);

  // Кто‑то вписал тот же номер с другим именем: каталог не меняется, пока менеджер не позвонит; отказ — всё как было.
  await ask(THIRD, { name: 'Самозванец', company: '' });
  assert.equal((await catalog())[0].name, 'Иван');
  assert.match((await admin('/support/admin/catalog')).text, /уже в каталоге, меняет запись/);
  assert.match((await admin('/support/admin/catalog', { ...form, answer: 'no' })).text, /Самозванец: отказано/);
  assert.equal((await catalog())[0].name, 'Иван');

  // Мастер просит убрать себя — тоже звонком; чужой номер не подойдёт.
  const leave = (phone) => fetch(`${server.base}/c/${form.cid}/unlist`, { method: 'POST', body: new URLSearchParams({ phone }) }).then(async (r) => ({ status: r.status, text: await r.text() }));
  assert.equal((await leave('+79990000009')).status, 400);
  assert.match((await leave('8 999 000-00-01')).text, /Просьба принята\. Позвоним/);
  assert.equal((await catalog()).length, 1);
  assert.match((await admin('/support/admin/catalog')).text, /Просит убрать: Иван/);
  assert.match((await admin('/support/admin/catalog', { ...form, action: 'unlist' })).text, /убран из каталога/);
  assert.deepEqual(await catalog(), []);
});

test('заявка, на которую полгода не ответили, удаляется; без пароля страница закрыта', async (t) => {
  const { server, ok, bid } = await start(t);
  const { id } = await ok(ME, 'POST', '/v1/tenders', { title: 'Ванная', city: 'Сочи', lines: LINES });
  await bid(id, { listed: '1' });
  assert.equal((await fetch(`${server.base}/support/admin/catalog`)).status, 401);
  const { config } = await import('../src/config.js');
  config.dataDir = server.dir;
  const tenders = await import('../src/tenders.js');
  assert.equal(tenders.applications().length, 1);
  tenders.cleanup(Date.now() + 179 * 86_400_000);
  assert.equal(tenders.applications().length, 1);
  tenders.cleanup(Date.now() + 181 * 86_400_000);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(server.dir, 'contractors.json'), 'utf8')), {});
});

test('поставщик SMS — настройками: адрес, тело, признак успеха; ключ и номер в журнал не попадают', async (t) => {
  const seen = [];
  let answer = '{"status":"OK"}';
  const fake = http.createServer(async (req, res) => { let body = ''; for await (const c of req) body += c; seen.push({ method: req.method, url: req.url, auth: req.headers.authorization, body }); res.end(answer); });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${fake.address().port}`;
  const sms = await import('../src/sms.js');
  const env = { SMS_PROVIDER: 'http', SMS_URL: `${base}/send?key=SECRET&to={phone}&msg={text}`, SMS_OK: '"OK"', SMS_PER_DAY: '4' };
  const warnings = [], warn = console.warn;
  console.warn = (...a) => warnings.push(a.join(' '));
  t.after(() => { console.warn = warn; fake.closeAllConnections(); fake.close(); for (const name of [...Object.keys(env), 'SMS_BODY', 'SMS_CONTENT_TYPE', 'SMS_AUTH']) delete process.env[name]; sms.reset(); });
  assert.equal(sms.available(), false, 'по умолчанию поставщика нет');
  process.env.SMS_PROVIDER = 'http';
  assert.equal(sms.available(), false, 'без адреса — тоже');
  Object.assign(process.env, env);
  await sms.sendCode('79001234567', '012345');
  assert.deepEqual([seen[0].method, new URL(seen[0].url, base).searchParams.get('to'), new URL(seen[0].url, base).searchParams.get('msg')], ['GET', '79001234567', 'Код СтройПлан 3D: 012345']);
  Object.assign(process.env, { SMS_URL: `${base}/v2`, SMS_BODY: '{"to":"{phone}","text":"{text}"}', SMS_CONTENT_TYPE: 'application/json', SMS_AUTH: 'Bearer SECRET' });
  await sms.sendCode('79001234567', '012345');
  assert.deepEqual([seen[1].method, seen[1].auth, JSON.parse(seen[1].body)], ['POST', 'Bearer SECRET', { to: '79001234567', text: 'Код СтройПлан 3D: 012345' }]);
  answer = '{"status":"ERROR","phone":"79001234567"}';
  await assert.rejects(sms.sendCode('79001234567', '1'), (e) => e.status === 503 && /не отправляется/.test(e.message));
  process.env.SMS_URL = 'http://127.0.0.1:1/x';
  await assert.rejects(sms.sendCode('79001234567', '1'), /не отправляется/);
  await assert.rejects(sms.sendCode('79001234567', '1'), /не отправляется/);
  assert.match(warnings.at(-1), /предел сообщений/);
  assert.doesNotMatch(warnings.join('\n'), /SECRET|79001234567/);
});
