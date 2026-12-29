// Вход через Apple и Google: подпись, адресат, срок и одноразовость ответа, один аккаунт с входом по коду, отзыв при удалении.
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import http from 'node:http';
import { startServer, install } from './with-server.js';

const A = install(81), B = install(82), C = install(83);
const GOOGLE = '123-abc.apps.googleusercontent.com', BUNDLE = 'com.sochiart.markaryan';
const pair = () => crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const ours = pair(), alien = pair();
const part = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const sha = (text) => crypto.createHash('sha256').update(text).digest('hex');

/** Подписанный ответ компании; `more` — поправить поля, `key` — подписать чужим ключом. */
function token(kind, sub, more = {}, { key = ours.privateKey, kid = 'k1', alg = 'RS256' } = {}) {
  const now = Math.floor(Date.now() / 1000);
  const base = kind === 'apple' ? { iss: 'https://appleid.apple.com', aud: BUNDLE } : { iss: 'https://accounts.google.com', aud: GOOGLE };
  const text = `${part({ alg, kid })}.${part({ ...base, sub, iat: now, exp: now + 600, nonce: sha('n'), jti: crypto.randomUUID(), ...more })}`;
  return `${text}.${crypto.sign('RSA-SHA256', Buffer.from(text), key).toString('base64url')}`;
}

/** Открытые ключи и адреса Apple — поддельные. */
async function company(t) {
  const calls = [];
  const fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    calls.push({ url: req.url, form: Object.fromEntries(new URLSearchParams(body)) });
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify(req.url === '/keys' ? { keys: [{ ...ours.publicKey.export({ format: 'jwk' }), kid: 'k1', use: 'sig', alg: 'RS256' }] } : req.url === '/auth/token' ? { refresh_token: 'r-1' } : {}));
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => fake.close());
  const base = `http://127.0.0.1:${fake.address().port}`;
  return { calls, env: { ATTEST_MODE: 'off', MAIL_PROVIDER: 'log', LOGIN_PER_PHONE: '100', LOGIN_PER_IP: '1000', APPLE_KEYS_URL: `${base}/keys`, GOOGLE_KEYS_URL: `${base}/keys`, APPLE_ID_URL: base, GOOGLE_CLIENT_ID: GOOGLE } };
}
const enter = (server, who, kind, jwt, more) => server.api(who, 'POST', '/v1/login/partner', { kind, token: jwt, nonce: 'n', ...more });
const codeFor = (server) => server.log.match(/код для [^\n]*: (\d{6})/g).at(-1).slice(-6);

test('Apple и Google входят своим подписанным ответом, а поддельный, чужой и старый — нет', async (t) => {
  const { env } = await company(t), server = await startServer(t, { env });
  assert.deepEqual((await server.api(A, 'GET', '/v1/login')).body.ways, { phone: false, email: true, apple: true, google: GOOGLE });
  const past = Math.floor(Date.now() / 1000) - 3600;
  for (const [what, bad] of [['чужой ключ', token('apple', '1', {}, { key: alien.privateKey })], ['незнакомый ключ', token('apple', '1', {}, { kid: 'k9' })],
    ['другое приложение', token('apple', '1', { aud: 'com.other' })], ['другая компания', token('google', '1')], ['истёк', token('apple', '1', { exp: past })],
    ['чужой запрос', token('apple', '1', { nonce: sha('m') })], ['без подписи', token('apple', '1', {}, { alg: 'none' })], ['никто', token('apple', '')], ['не ответ', 'x'], ['пусто', undefined]]) {
    const r = await enter(server, A, 'apple', bad);
    assert.deepEqual([r.status, r.body.code], [400, 'partner'], what);
  }
  const good = token('apple', 'a-1', { email: 'x9@privaterelay.appleid.com', email_verified: 'true', is_private_email: 'true' });
  const first = await enter(server, A, 'apple', good, { name: 'Анна' });
  assert.equal(first.status, 200, JSON.stringify(first.body));
  assert.deepEqual([first.body.status, first.body.me.name, first.body.me.ways.map((w) => [w.kind, w.shown])], ['new', 'Анна', [['apple', '']]], 'скрытую почту не показываем');
  assert.equal((await enter(server, B, 'apple', good)).body.code, 'partner', 'второй раз тот же ответ не войдёт');
  assert.equal((await enter(server, B, 'apple', token('apple', 'a-1'))).body.status, 'known');
  assert.equal((await server.api(A, 'GET', '/v1/login')).body.me.phones, 2);
  assert.equal((await enter(server, C, 'google', token('google', 'g-1', { given_name: 'Мария' }))).body.me.name, 'Мария');
});

test('один человек — один аккаунт, чем бы он ни вошёл', async (t) => {
  const { env } = await company(t), server = await startServer(t, { env });
  const byCode = async (who, email) => {
    const { body } = await server.api(who, 'POST', '/v1/login/code', { email });
    return (await server.api(who, 'POST', '/v1/login/enter', { id: body.id, code: codeFor(server) })).body;
  };
  assert.equal((await byCode(A, 'anna@gmail.com')).status, 'new');
  const google = token('google', 'g-1', { email: 'Anna@gmail.com', email_verified: true });
  assert.equal((await enter(server, B, 'google', google)).body.status, 'known', 'тот же адрес, подтверждённый Google');
  // Сначала Apple, потом код на ту же почту.
  assert.equal((await enter(server, C, 'apple', token('apple', 'a-2', { email: 'oleg@mail.ru', email_verified: true }))).body.status, 'new');
  assert.equal((await byCode(install(84), 'oleg@mail.ru')).status, 'known');
  // Google за чужой домен не отвечает: по такой почте в чужой аккаунт не попасть.
  assert.equal((await enter(server, install(85), 'google', token('google', 'g-3', { email: 'oleg@mail.ru', email_verified: true }))).body.status, 'new');
  assert.equal((await enter(server, install(86), 'google', token('google', 'g-4', { email: 'anna@gmail.com', email_verified: false }))).body.status, 'new', 'неподтверждённая не считается');
  // Добавить способ к своему аккаунту; занятый другим — отказ.
  const linked = await enter(server, C, 'google', token('google', 'g-5'), { link: true });
  assert.deepEqual([linked.body.status, linked.body.me.ways.map((w) => w.kind).sort()], ['linked', ['apple', 'email', 'google']]);
  const taken = await enter(server, C, 'google', token('google', 'g-1'), { link: true });
  assert.deepEqual([taken.status, taken.body.code], [409, 'taken']);
});

test('не подключено — так и сказано; ключи недоступны — просим повторить; удалили аккаунт — вход Apple отозван', async (t) => {
  const { calls, env } = await company(t);
  const off = await startServer(t, { env: { ...env, GOOGLE_CLIENT_ID: '', APPLE_SIGNIN: '0' } });
  assert.deepEqual((await off.api(A, 'GET', '/v1/login')).body.ways, { phone: false, email: true });
  for (const kind of ['apple', 'google', 'vk']) assert.deepEqual((({ status, body }) => [status, body.code])(await enter(off, A, kind, token('apple', '1'))), [503, 'off'], kind);
  const blind = await startServer(t, { env: { ...env, APPLE_KEYS_URL: 'http://127.0.0.1:9/keys' } });
  assert.deepEqual((({ status, body }) => [status, body.code])(await enter(blind, A, 'apple', token('apple', '1'))), [503, 'busy']);

  const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const server = await startServer(t, { env: { ...env, APPLE_SIGNIN_KEY: privateKey.export({ type: 'pkcs8', format: 'pem' }), APPLE_SIGNIN_KEY_ID: 'KEY1234567', APPLE_TEAM_ID: 'TEAM123456' } });
  assert.equal((await enter(server, A, 'apple', token('apple', 'a-9'), { code: 'once' })).body.status, 'new');
  const asked = calls.find((c) => c.url === '/auth/token').form;
  assert.deepEqual([asked.client_id, asked.code, asked.grant_type], [BUNDLE, 'once', 'authorization_code']);
  const [head, body, sign] = asked.client_secret.split('.');
  assert.ok(crypto.verify('SHA256', Buffer.from(`${head}.${body}`), { key: crypto.createPublicKey(privateKey), dsaEncoding: 'ieee-p1363' }, Buffer.from(sign, 'base64url')));
  assert.ok(!JSON.stringify((await server.api(A, 'GET', '/v1/login')).body).includes('r-1'), 'ключ отзыва приложению не отдаём');
  assert.equal((await server.api(A, 'POST', '/v1/account/delete', { confirm: true })).status, 200);
  for (let i = 0; i < 100 && !calls.some((c) => c.url === '/auth/revoke'); i += 1) await new Promise((r) => setTimeout(r, 20));
  assert.equal(calls.find((c) => c.url === '/auth/revoke')?.form.token, 'r-1');
});
