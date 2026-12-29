// Вход по номеру и почте: код, пределы, один аккаунт на нескольких телефонах, перенос сделанного гостем, выход и удаление.
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { startServer, install, freePort } from './with-server.js';
import { config } from '../src/config.js';

process.env.BILLING_ENABLED = '1';
const A = install(71), B = install(72), C = install(73), OTHER = install(74);
const ago = (days) => new Date(Date.now() - days * 86_400_000).toISOString();
const uuid = (n) => `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`;
const sha = (text) => crypto.createHash('sha256').update(text).digest('hex');
const jpeg = () => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000, 7)]);
const env = { BILLING_ENABLED: '1', ATTEST_MODE: 'off', SMS_PROVIDER: 'log', MAIL_PROVIDER: 'log', PUBLIC_URL: 'https://x.test', DISK_MIN_FREE_MB: '0', HOUSE_SCANS_WITHOUT_WORKER: '1', CAD_JOBS_WITHOUT_WORKER: '1', SMS_PER_NUMBER: '50', LOGIN_PER_IP: '100', MAIL_PER_ADDRESS: '50' };
const account = (code, credits, more) => ({ code, credits, createdAt: ago(40), welcomePending: false, netRub: 0, costRub: 0, freeRub: 65, ...more });

/** Все файлы папки данных, где есть `needle`. */
const holding = (dir, needle) => fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter((e) => e.isFile()).map((e) => path.join(e.parentPath, e.name))
  .filter((file) => fs.readFileSync(file, 'latin1').includes(needle)).map((file) => path.relative(dir, file));
/** Код из журнала сервера — последний. */
const lastCode = (server) => server.log.match(/код для [^\n]*: (\d{6})/g).at(-1).slice(-6);
async function ok(server, who, method, url, body) {
  const r = await server.api(who, method, url, body);
  assert.equal(r.status, 200, `${method} ${url}: ${JSON.stringify(r.body)}`);
  return r.body;
}
/** Войти: код на номер или почту и его ввод. */
async function signIn(server, who, to, more = {}) {
  const { id } = await ok(server, who, 'POST', '/v1/login/code', to);
  return ok(server, who, 'POST', '/v1/login/enter', { id, code: lastCode(server), ...more });
}
const credits = async (server, who) => (await ok(server, who, 'GET', '/v1/billing/me')).credits;

test('способы входа — только подключённые; без поставщика код не просят', async (t) => {
  const off = await startServer(t, { env: { ATTEST_MODE: 'off' } });
  assert.deepEqual(await ok(off, A, 'GET', '/v1/login'), { ways: { phone: false, email: false, apple: true }, me: null });
  const refused = await off.api(A, 'POST', '/v1/login/code', { phone: '+79001234567' });
  assert.deepEqual([refused.status, refused.body.code], [503, 'off']);
  // Почта без ключа или без адреса отправителя — не подключена.
  const half = await startServer(t, { env: { ATTEST_MODE: 'off', MAIL_PROVIDER: 'resend', RESEND_API_KEY: 'k' } });
  assert.equal((await ok(half, A, 'GET', '/v1/login')).ways.email, false);
});

test('код: неверный — сколько осталось, пять ошибок — новый код, чужой телефон чужим кодом не войдёт', async (t) => {
  const server = await startServer(t, { env });
  assert.deepEqual((await ok(server, A, 'GET', '/v1/login')).ways, { phone: true, email: true, apple: true });
  for (const [body, code] of [[{ phone: '+7 900 12' }, 'phone'], [{ phone: '+44 7700 90012' }, 'phone'], [{ phone: '+000 123456789' }, 'phone'], [{ email: 'anna@' }, 'email'], [{}, 'email']]) {
    const r = await server.api(A, 'POST', '/v1/login/code', body);
    assert.deepEqual([r.status, r.body.code], [400, code], JSON.stringify(body));
  }
  const sent = await ok(server, A, 'POST', '/v1/login/code', { phone: '8 (900) 123-45-67' });
  assert.deepEqual([sent.shown, sent.wait, sent.minutes], ['+7 900 ••• •• 67', 45, 10]);
  assert.match(server.log, /\[sms\] код для \+79001234567: \d{6}/);
  const again = await server.api(A, 'POST', '/v1/login/code', { phone: '+7 900 123 45 67' });
  assert.deepEqual([again.status, again.body.code], [429, 'wait']);

  const right = lastCode(server), wrong = right === '000000' ? '111111' : '000000';
  assert.equal((await server.api(B, 'POST', '/v1/login/enter', { id: sent.id, code: right })).body.code, 'old', 'код просил другой телефон');
  for (const left of [4, 3, 2, 1]) {
    const r = await server.api(A, 'POST', '/v1/login/enter', { id: sent.id, code: wrong });
    assert.deepEqual([r.status, r.body.code, r.body.left], [400, 'wrong', left]);
  }
  assert.deepEqual((({ status, body }) => [status, body.code, body.left])(await server.api(A, 'POST', '/v1/login/enter', { id: sent.id, code: wrong })), [429, 'tries', 0]);
  assert.equal((await server.api(A, 'POST', '/v1/login/enter', { id: sent.id, code: right })).body.code, 'tries', 'после пяти ошибок и верный не подходит');
  assert.equal((await ok(server, A, 'GET', '/v1/login')).me, null);
});

test('весь мир — или только страны из настроек; неподтверждённым приложениям СМС — не без счёта', async (t) => {
  const server = await startServer(t, { env: { ...env, SMS_UNVERIFIED_PER_DAY: '4' } });
  for (const [phone, shown] of [['+44 7700 900123', '+44 770 ••• •• 23'], ['+1 415 555-0132', '+1 415 ••• •• 32'], ['+971 50 123 4567', '+971 50 ••• •• 67'], ['+49 1512 3456789', '+49 151 ••• •• 89']]) {
    assert.equal((await ok(server, A, 'POST', '/v1/login/code', { phone })).shown, shown);
  }
  assert.equal((await server.api(B, 'POST', '/v1/login/code', { phone: '+33612345678' })).body.code, 'limit');
  assert.equal((await server.api(B, 'POST', '/v1/login/code', { email: 'b@x.test' })).status, 200, 'почта — отдельно');
  const near = await startServer(t, { env: { ...env, SMS_COUNTRIES: '7, 374, xx' } });
  assert.deepEqual((await ok(near, A, 'GET', '/v1/login')).ways.countries, ['7', '374']);
  assert.equal((await near.api(A, 'POST', '/v1/login/code', { phone: '+447700900123' })).body.code, 'country');
});

test('СМС через BulkGate: русские буквы, свой отправитель, отказ', async (t) => {
  const port = await freePort(), sent = [];
  let answer = [200, { data: { status: 'accepted' } }];
  const fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    sent.push({ url: req.url, ...JSON.parse(body) });
    res.writeHead(answer[0], { 'Content-Type': 'application/json' }); res.end(JSON.stringify(answer[1]));
  }).listen(port, '127.0.0.1');
  t.after(() => fake.close());
  const bulkgate = { ...env, SMS_PROVIDER: 'bulkgate', BULKGATE_ID: '77', BULKGATE_TOKEN: 'secret-token', BULKGATE_BASE: `http://127.0.0.1:${port}` };
  const server = await startServer(t, { env: bulkgate });
  const { id } = await ok(server, A, 'POST', '/v1/login/code', { phone: '+37491234567' });
  const [{ text, ...rest }] = sent;
  assert.deepEqual(rest, { url: '/api/1.0/simple/transactional', application_id: '77', application_token: 'secret-token', number: '37491234567', unicode: true, sender_id: 'gSystem' });
  assert.equal((await ok(server, A, 'POST', '/v1/login/enter', { id, code: text.slice(-6) })).status, 'new');
  answer = [401, { type: 'unknown_identity', code: 401, error: 'Unknown identity / unauthorized' }];
  assert.equal((await server.api(B, 'POST', '/v1/login/code', { phone: '+37491234568' })).status, 503);
  answer = [200, { error: 'no credit' }];
  assert.equal((await server.api(B, 'POST', '/v1/login/code', { phone: '+37491234568' })).status, 503, 'не приняли — можно просить сразу');
  assert.ok(!server.log.includes('secret-token') && !server.log.includes('37491234567'), server.log);
  await server.restart({ BULKGATE_SENDER: 'StroyPlan' });
  answer = [200, { data: { status: 'accepted' } }];
  await server.api(B, 'POST', '/v1/login/code', { phone: '+37491234568' }, { 'X-App-Language': 'en' });
  assert.deepEqual([sent.at(-1).sender_id, sent.at(-1).sender_id_value, sent.at(-1).unicode, sent.at(-1).text.slice(0, 18)], ['gText', 'StroyPlan', false, 'BuildPlan 3D code:']);
  const half = await startServer(t, { env: { ...env, SMS_PROVIDER: 'bulkgate', BULKGATE_ID: '77' } });
  assert.equal((await ok(half, A, 'GET', '/v1/login')).ways.phone, false, 'без ключа — не подключено');
});

test('Dexatel: письмо и СМС одним ключом, код наш, причина отказа — в журнале без номера и ключа', async (t) => {
  const port = await freePort(), sent = [];
  let answer = [201, { data: { message_id: 'm' } }];
  const fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    sent.push({ url: req.url, key: req.headers['x-dexatel-key'], ...JSON.parse(body).data });
    res.writeHead(answer[0], { 'Content-Type': 'application/json' }); res.end(JSON.stringify(answer[1]));
  }).listen(port, '127.0.0.1');
  t.after(() => fake.close());
  const dexatel = { ...env, SMS_PROVIDER: 'dexatel', MAIL_PROVIDER: 'dexatel', DEXATEL_KEY: 'secret-key', DEXATEL_SENDER: 'StroyPlan', DEXATEL_MAIL_SENDER: 'Stroy Plan', DEXATEL_BASE: `http://127.0.0.1:${port}/` };
  const server = await startServer(t, { env: dexatel });
  assert.deepEqual((await ok(server, A, 'GET', '/v1/login')).ways, { phone: true, email: true, apple: true });
  const byPhone = await ok(server, A, 'POST', '/v1/login/code', { phone: '+37491234567' });
  const [{ text, ...sms }] = sent;
  assert.deepEqual(sms, { url: '/v1/messages', key: 'secret-key', channel: 'SMS', from: 'StroyPlan', to: ['37491234567'] });
  assert.match(text, /^Код СтройПлан 3D: \d{6}$/);
  assert.equal((await ok(server, A, 'POST', '/v1/login/enter', { id: byPhone.id, code: text.slice(-6) })).status, 'new');
  const byMail = await ok(server, B, 'POST', '/v1/login/code', { email: 'anna@x.test' });
  const { code, ...mail } = sent.at(-1);
  assert.deepEqual(mail, { url: '/v1/verifications', key: 'secret-key', channel: 'EMAIL_OTP', email: 'anna@x.test', sender: 'Stroy Plan', ttl_in_seconds: 300 });
  assert.equal((await ok(server, B, 'POST', '/v1/login/enter', { id: byMail.id, code })).status, 'new');
  for (const [reply, line] of [[[400, { errors: [{ code: 1505, message: 'Message sender is not found' }] }], '(400, такого отправителя нет в кабинете)'],
    [[400, { errors: [{ code: '1523', message: 'Invalid 37491234599' }] }], '(400, ошибка 1523)'], [[401, {}], '(401, ключ не подошёл)']]) {
    answer = reply;
    assert.equal((await server.api(C, 'POST', '/v1/login/code', { phone: '+37491234599' })).status, 503);
    assert.ok(server.log.includes(line), server.log);
  }
  assert.ok(!/secret-key|37491234|anna@/.test(server.log), server.log);
  const half = await startServer(t, { env: { ...env, SMS_PROVIDER: 'dexatel', MAIL_PROVIDER: 'dexatel', DEXATEL_KEY: 'k', DEXATEL_MAIL_SENDER: 'Stroy Plan' } });
  assert.deepEqual((await ok(half, A, 'GET', '/v1/login')).ways, { phone: false, email: true, apple: true }, 'без отправителя СМС — только почта');
});

test('WhatsApp и Telegram: только подключённые, код один на всех, WhatsApp — когда утвердили текст', async (t) => {
  const port = await freePort(), sent = [];
  let templates = [{ id: 'sms-1', channel: 'SMS', status: 'COMPLETED', text: 'Code {code}' }], refuse = null;
  const fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    const reply = (status, data) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(data)); };
    if (req.method === 'GET' && req.url.startsWith('/v1/senders')) return reply(200, { data: [{ name: 'BuildPlan', code: '37400000000', channel: 'WHATSAPP', status: 'Available' }] });
    if (req.method === 'GET' && req.url.startsWith('/v1/templates')) return reply(200, { data: templates });
    const { data } = JSON.parse(body);
    sent.push({ url: req.url, ...data });
    if (req.url === '/v1/templates') templates = [...templates, { id: 'wa-1', channel: 'WHATSAPP', status: 'IN_PROCESS', text: data.text }];
    return refuse && req.url === '/v1/verifications' ? reply(400, refuse) : reply(201, { data: {} });
  }).listen(port, '127.0.0.1');
  t.after(() => fake.close());
  const base = { ...env, SMS_PROVIDER: 'none', MAIL_PROVIDER: 'none', DEXATEL_KEY: 'secret-key', DEXATEL_BASE: `http://127.0.0.1:${port}`, DEXATEL_TELEGRAM: '1', DEXATEL_WHATSAPP_SENDER: 'BuildPlan' };
  const server = await startServer(t, { env: base });
  const seen = async (text) => { for (let i = 0; i < 50 && !server.log.includes(text); i += 1) await new Promise((r) => { setTimeout(r, 40); }); assert.ok(server.log.includes(text), server.log); };
  await seen('[whatsapp] текст сообщения отправлен на проверку');
  assert.deepEqual([sent[0].url, sent[0].wa_sender_code, sent[0].wa_category], ['/v1/templates', '37400000000', 'AUTHENTICATION']);
  assert.deepEqual((await ok(server, A, 'GET', '/v1/login')).ways, { phone: true, email: false, apple: true, channels: ['telegram'] }, 'СМС нет, текст WhatsApp ещё не утверждён');
  templates = templates.map((one) => ({ ...one, status: 'COMPLETED' }));
  await server.restart({ SMS_PROVIDER: 'log' });
  await seen('[whatsapp] подключён');
  assert.deepEqual((await ok(server, A, 'GET', '/v1/login')).ways, { phone: true, email: false, apple: true, channels: ['telegram', 'whatsapp', 'sms'] });

  sent.length = 0;
  const first = await ok(server, A, 'POST', '/v1/login/code', { phone: '+37491234567', via: 'telegram' });
  assert.equal(first.via, 'telegram');
  const { code, ...telegram } = sent[0];
  assert.deepEqual(telegram, { url: '/v1/verifications', channel: 'TELEGRAM', phone: '37491234567', ttl_in_seconds: 300 });
  // Не дошло — другой способ сразу, без паузы: код тот же.
  const second = await ok(server, A, 'POST', '/v1/login/code', { phone: '+37491234567', via: 'whatsapp' });
  assert.deepEqual(sent[1], { url: '/v1/verifications', channel: 'WHATSAPP', sender: 'BuildPlan', phone: '37491234567', template: 'wa-1', code });
  const third = await ok(server, A, 'POST', '/v1/login/code', { phone: '+37491234567', via: 'sms' });
  assert.deepEqual([second.id, third.id, third.via, lastCode(server)], [first.id, first.id, 'sms', code]);
  assert.equal((await server.api(A, 'POST', '/v1/login/code', { phone: '+37491234567', via: 'telegram' })).body.code, 'wait', 'тем же способом — через паузу');
  assert.equal((await ok(server, A, 'POST', '/v1/login/enter', { id: first.id, code })).status, 'new');

  refuse = { errors: [{ code: '1523' }] };
  const no = await server.api(B, 'POST', '/v1/login/code', { phone: '+37491234568', via: 'telegram' });
  assert.deepEqual([no.status, no.body.code, no.body.error], [503, 'channel', 'Код в Telegram не отправился. Выберите другой способ.']);
  assert.ok(server.log.includes('[telegram] поставщик не принял сообщение (400, ошибка 1523)') && !/secret-key|37491234568/.test(server.log), server.log);
  refuse = null;
  assert.equal((await ok(server, B, 'POST', '/v1/login/code', { phone: '+37491234568', via: 'viber' })).via, 'telegram', 'незнакомый способ — первый из подключённых');
});

test('новый человек: сделанное гостем остаётся; второй телефон — тот же баланс; выход и повторный вход', async (t) => {
  const server = await startServer(t, { env, files: { 'billing.json': { accounts: { [A]: account('SP-AAAA-0001', 130, { netRub: 900 }) }, refs: {}, welcome: {} } } });
  const first = await signIn(server, A, { email: 'Anna@Mail.ru' }, { name: '  Анна  Иванова ' });
  assert.deepEqual([first.status, first.me.name, first.me.ways.map((w) => [w.kind, w.shown])], ['new', 'Анна Иванова', [['email', 'an•••@mail.ru']]]);
  assert.equal(await credits(server, A), 130);
  assert.deepEqual(holding(server.dir, 'anna@mail.ru'), [], 'почта целиком не хранится');

  const second = await signIn(server, B, { email: 'anna@mail.ru' });
  assert.deepEqual([second.status, second.me.name, second.me.phones], ['known', 'Анна Иванова', 2]);
  assert.equal(await credits(server, B), 130, 'подарок новичку второй раз не складывается');

  // Добавить номер; занятый чужой — нельзя.
  assert.equal((await signIn(server, B, { phone: '+37491234567' }, { link: true })).status, 'linked');
  await signIn(server, OTHER, { phone: '+79005550011' });
  const { id } = await ok(server, A, 'POST', '/v1/login/code', { phone: '+375291234567' });
  await ok(server, A, 'POST', '/v1/login/enter', { id, code: lastCode(server), link: true });
  assert.deepEqual((await ok(server, A, 'GET', '/v1/login')).me.ways.map((w) => w.shown).sort(), ['+375 29 ••• •• 67', 'an•••@mail.ru'], 'новый номер вместо прежнего');
  await server.restart();
  assert.equal((await ok(server, B, 'GET', '/v1/login')).me.name, 'Анна Иванова', 'после перезапуска — вошёл');

  await ok(server, A, 'POST', '/v1/login/leave', {});
  assert.equal((await ok(server, A, 'GET', '/v1/login')).me, null);
  assert.equal(await credits(server, A), 0, 'баланс остался в аккаунте');
  assert.equal(await credits(server, B), 130);
  assert.equal((await signIn(server, A, { phone: '+375291234567' })).status, 'known');
  assert.equal(await credits(server, A), 130);
  await ok(server, B, 'POST', '/v1/login/leave', { everywhere: true });
  assert.deepEqual([(await ok(server, A, 'GET', '/v1/login')).me, await credits(server, A), await credits(server, B)], [null, 0, 0]);
});

/** Сделанное гостем B: счёт с покупкой, подпиской и пакетом, задания и заявки, которые без ИИ и видеокарты не создать. */
const work = {
  'billing.json': {
    accounts: {
      [A]: account('SP-AAAA-0001', 100, { welcomeAt: ago(40), netRub: 1000 }),
      [B]: account('SP-BBBB-0002', 57, { netRub: 500, costRub: 40, packs: { imageEdit: 3 }, plan: { id: 'pro', product: 'pro_month', until: ago(-20), source: 'appstore', ref: 'as:1', chain: 'as:7' },
        packUses: [{ kind: 'smeta', used: {}, op: 'op-1', ref: 'x', charged: 12, at: Date.now() }] }),
      [OTHER]: account('SP-CCCC-0003', 5),
    },
    refs: { 'as:1': { installId: B, product: 'pro_month', source: 'appstore', at: ago(5), credits: 50, net: 500, chain: 'as:7' } }, chains: { 'as:7': { installId: B, installs: { [B]: 1 } } }, welcome: {},
  },
  'billing-ledger.log': `${JSON.stringify({ at: ago(5), installId: B, type: 'grant', product: 'pro_month', source: 'appstore', ref: 'as:1', credits: 50, net: 500, balance: 69 })}\n${JSON.stringify({ at: ago(0), installId: B, type: 'charge', kind: 'smeta', credits: -12, balance: 57, op: 'op-1', ref: 'x', title: 'Дом' })}\n`,
  [`smeta-jobs/${uuid(1)}.json`]: { id: uuid(1), installId: B, createdAt: ago(0), status: 'done', title: 'Дом', credits: 12, result: {} },
  [`photo3d/${uuid(3)}/job.json`]: { id: uuid(3), installId: B, createdAt: ago(0), status: 'done', images: 20 },
  [`media/${uuid(5)}/job.json`]: { id: uuid(5), installId: B, createdAt: ago(0), status: 'done', kind: 'walk', frames: 2, files: ['walk.mp4'] },
  'hh.json': { orders: { 'order-1': { vacancyId: '5', token: 't', installId: B, title: 'Плиточник' } }, perInstall: { [B]: 1 } },
  'avito.json': { orders: { 'order-3': { vacancyId: '7', token: 't', installId: B, title: 'Маляр' } }, perInstall: { [B]: 1 } },
  'crew/AAAAAAAAAAAAAAAAAAAAAA/link.json': { id: 'AAAAAAAAAAAAAAAAAAAAAA', owner: sha(`model-owner:${B}`).slice(0, 32), object: 'O', master: 'M', createdAt: ago(1), touchedAt: ago(1), content: { title: 'Дом', name: 'Иван' }, events: [], photos: {}, pictures: {}, last: 0, acked: 0, day: {} },
};

test('гость вошёл в прежний аккаунт: всё его — в аккаунте, и начатое тоже; удаление стирает оба номера', async (t) => {
  const server = await startServer(t, { env, files: work });
  await signIn(server, A, { phone: '+79001112233' }, { name: 'Анна' });
  const mine = await ok(server, B, 'POST', '/v1/objects', { workspace: { id: 'W1', name: 'Дом на Лесной' } });
  await ok(server, OTHER, 'GET', `/v1/objects/${mine.code}`);
  const theirs = await ok(server, OTHER, 'POST', '/v1/objects', { workspace: { id: 'W2', name: 'Квартира' } });
  await ok(server, B, 'GET', `/v1/objects/${theirs.code}`);
  await ok(server, A, 'GET', `/v1/objects/${theirs.code}`);
  const share = await ok(server, B, 'POST', '/v1/share', { title: 'Дом', text: 'Комнаты', images: [jpeg().toString('base64')] });
  await ok(server, B, 'POST', '/v1/share/walk', { title: 'Дом', frames: [1, 2].map(() => ({ image: jpeg().toString('base64'), room: 'Кухня' })) });
  const tender = await ok(server, B, 'POST', '/v1/tenders', { title: 'Дом', city: 'Сочи', lines: [{ name: 'Стяжка', unit: 'м²', quantity: 10 }] });
  await ok(server, B, 'POST', '/v1/support/tickets', { text: 'Не открывается план' });
  await ok(server, B, 'POST', '/v1/ai/house/scans', { bytes: 1000, manifest: { frames: 5, lidar: true } });
  const before = await ok(server, B, 'GET', '/v1/account/data');
  const had = await credits(server, B);

  const answer = await signIn(server, B, { phone: '+79001112233' });
  assert.deepEqual([answer.status, answer.joinedCredits], ['known', had]);
  assert.deepEqual([await credits(server, A), await credits(server, B)], [100 + had, 100 + had]);
  const me = await ok(server, A, 'GET', '/v1/billing/me');
  assert.deepEqual([me.code, me.plan.id, me.packs.imageEdit], ['SP-AAAA-0001', 'pro', 3]);
  // С любого из телефонов видно и открывается всё.
  const after = await ok(server, A, 'GET', '/v1/account/data'), count = (list) => Object.fromEntries(list.map((i) => [i.key, i.count]));
  assert.deepEqual(count(after.items), { ...count(before.items), account: 1 });
  assert.deepEqual((await ok(server, B, 'GET', '/v1/login/objects')).objects.map((o) => [o.name, o.owner, o.code]), [['Дом на Лесной', true, mine.code], ['Квартира', false, theirs.code]]);
  await ok(server, A, 'GET', `/v1/ai/smeta/${uuid(1)}`);
  await ok(server, A, 'GET', `/v1/tenders/${tender.id}`);
  const people = (await ok(server, OTHER, 'GET', `/v1/objects/${theirs.code}/people`)).people;
  assert.equal(people.length, 2, 'гость и аккаунт в одном объекте — один человек');
  const history = (await ok(server, A, 'GET', '/v1/billing/history')).operations;
  assert.ok(history.some((o) => o.title === 'Дом') && history.some((o) => o.kind === 'joined' && o.credits === had));
  assert.equal((await fetch(`${server.base}/s/${share.id}`)).status, 200);

  // Прежний номер счёта работает: по нему могли платить на сайте.
  await server.stop();
  config.dataDir = server.dir;
  const billing = await import('../src/billing.js');
  billing.reload();
  assert.equal(billing.findByCode('SP-BBBB-0002').installId, A);
  // Смету, начатую гостем, сервер возвращает уже аккаунту.
  const was = billing.account(A).credits;
  billing.refund(B, 'smeta', 12, { op: 'op-1' });
  assert.equal(billing.account(A).credits, was + 12);
  billing.flush();
  await server.restart();
  assert.equal(await credits(server, B), was + 12);

  await ok(server, B, 'POST', '/v1/account/delete', { confirm: true });
  await server.stop();
  for (const needle of [A, B, sha(`model-owner:${A}`).slice(0, 32), sha(`model-owner:${B}`).slice(0, 32), sha(`tender-owner:${B}`).slice(0, 16), 'Дом на Лесной', 'Анна', 'SP-BBBB-0002', '•• 33']) assert.deepEqual(holding(server.dir, needle), [], needle);
  await server.restart();
  assert.deepEqual([await credits(server, A), await credits(server, B), (await ok(server, A, 'GET', '/v1/login')).me], [0, 0, null], 'и подарка второй раз нет');
});

test('копии объектов в аккаунте: другой телефон видит их, версии и людей; без срока и до ста', async (t) => {
  const { default: fsp } = await import('node:fs/promises');
  const server = await startServer(t, { env });
  const guest = await ok(server, OTHER, 'POST', '/v1/objects', { workspace: { id: 'G1' } });
  await signIn(server, A, { email: 'a@x.test' });
  await signIn(server, B, { email: 'a@x.test' });
  const { code } = await ok(server, A, 'POST', '/v1/objects', { workspace: { id: 'W1', passport: { name: 'Дача' } } });
  const list = async (who) => (await ok(server, who, 'GET', '/v1/login/objects')).objects.map(({ updatedAt: _, ...o }) => o);
  assert.deepEqual(await list(B), [{ code, id: 'W1', name: 'Дача', version: 1, owner: true, members: 1 }]);
  await ok(server, B, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace: { id: 'W1', passport: { name: 'Дом' } } });
  assert.deepEqual((await list(A)).map((o) => [o.name, o.version]), [['Дом', 2]]);
  assert.equal((await ok(server, A, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace: { id: 'W1' } })).conflict, true);
  for (let i = 0; i < 31; i += 1) await ok(server, A, 'POST', '/v1/objects', { workspace: { id: `M${i}` } });
  assert.equal((await list(B)).length, 32);
  assert.deepEqual(await list(OTHER), [], 'гостю списка нет');
  // «Выйти на всех телефонах»: по коду, который помнит потерянный, в объект больше не войти; участник работает дальше.
  await ok(server, OTHER, 'GET', `/v1/objects/${code}`);
  await ok(server, A, 'POST', '/v1/login/leave', { everywhere: true });
  for (const who of [A, B]) assert.deepEqual([(await server.api(who, 'GET', `/v1/objects/${code}`)).body.code, (await server.api(who, 'PUT', `/v1/objects/${code}`, { baseVersion: 2, workspace: { id: 'W1' } })).status], ['code_changed', 403]);
  const moved = (await ok(server, OTHER, 'GET', `/v1/objects/${code}/people`)).code;
  assert.notEqual(moved, code);
  for (const who of [A, B]) await signIn(server, who, { email: 'a@x.test' });
  assert.equal((await list(A)).find((o) => o.id === 'W1').code, moved);
  // Год никто не открывал: копия в аккаунте остаётся, чужая — удаляется.
  const old = new Date(Date.now() - 400 * 86_400_000);
  for (const one of [moved, guest.code]) await fsp.utimes(path.join(server.dir, 'objects', `${one}.json`), old, old);
  await server.stop();
  config.dataDir = server.dir;
  const [objects, people] = [await import('../src/object-sync.js'), await import('../src/people.js')];
  assert.equal(objects.cleanup(Date.now(), people.isWallet), 1);
  assert.deepEqual([moved, guest.code].map((one) => fs.existsSync(path.join(server.dir, 'objects', `${one}.json`))), [true, false]);
});

test('ссылка гостя после входа в аккаунт: видна в «Кто видит объект» и закрывается', async (t) => {
  const server = await startServer(t, { env, files: work });
  await signIn(server, A, { email: 'a@x.test' });
  const object = '0A0A0A0A-0000-4000-8000-000000000001';
  const { url } = (await server.api(B, 'POST', '/v1/share', { title: 'Дача', text: 'КОМНАТЫ\nКухня' }, { 'X-Object-ID': object })).body;
  const list = async (who) => (await ok(server, who, 'GET', `/v1/share/links?object=${object}`)).links;
  assert.equal((await list(B)).length, 1);
  await signIn(server, B, { email: 'a@x.test' });
  const [link] = await list(A);
  assert.equal(link.mine, true);
  assert.equal((await ok(server, A, 'POST', '/v1/share/links/close', { key: link.key })).closed, 1);
  assert.equal((await server.api(null, 'GET', new URL(url).pathname)).status, 410);
});

test('сервер упал посреди переноса: счёт гостя сливается при запуске', async (t) => {
  const server = await startServer(t, { env, files: { ...work, 'aliases.json': { [B]: A } } });
  assert.deepEqual([await credits(server, A), await credits(server, B)], [157, 157]);
  await server.restart();
  assert.equal(await credits(server, A), 157, 'второй раз не складывается');
});

test('письмо через Resend: тема с кодом, четыре языка; не принял — код можно просить сразу', async (t) => {
  const port = await freePort(), letters = [];
  let status = 200;
  const fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    letters.push({ auth: req.headers.authorization, ...JSON.parse(body) });
    res.writeHead(status, { 'Content-Type': 'application/json' }); res.end('{"id":"1"}');
  }).listen(port, '127.0.0.1');
  t.after(() => fake.close());
  const server = await startServer(t, { env: { ...env, MAIL_PROVIDER: 'resend', RESEND_API_KEY: 'key', MAIL_FROM: 'СтройПлан 3D <code@x.test>', RESEND_BASE: `http://127.0.0.1:${port}` } });
  const sent = await ok(server, C, 'POST', '/v1/login/code', { email: 'c@x.test' });
  const [letter] = letters, code = letter.subject.slice(0, 6);
  assert.match(letter.subject, /^\d{6} — код для входа$/);
  assert.deepEqual([letter.auth, letter.from, letter.to], ['Bearer key', 'СтройПлан 3D <code@x.test>', ['c@x.test']]);
  assert.ok(letter.text.includes(code) && letter.html.includes(`>${code}<`));
  assert.ok(!server.log.includes(code), 'кода в журнале нет');
  assert.equal((await ok(server, C, 'POST', '/v1/login/enter', { id: sent.id, code })).status, 'new');
  assert.equal((await ok(server, C, 'POST', '/v1/login/enter', { id: sent.id, code })).status, 'new', 'ответ потерялся — повтор отвечает то же');
  status = 422;
  for (let i = 0; i < 2; i += 1) {
    const r = await server.api(A, 'POST', '/v1/login/code', { email: 'bad@x.test' });
    assert.deepEqual([r.status, r.body.retryable], [503, true]);
  }
});
