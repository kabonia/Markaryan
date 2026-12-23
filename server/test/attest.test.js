import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'attest-'));
const attest = await import('../src/attest.js');

const APP = 'TEAMID1234.com.example.app';
const sha256 = (d) => crypto.createHash('sha256').update(d).digest();
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'attest-pki-'));
const ssl = (...args) => execFileSync('openssl', args, { cwd: dir, stdio: 'pipe' });

// Тестовая «Apple»: корень → промежуточный → сертификат ключа (с nonce в расширении 1.2.840.113635.100.8.2).
ssl('ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', 'root.key');
ssl('req', '-x509', '-new', '-key', 'root.key', '-subj', '/CN=Test Attestation Root', '-days', '3650', '-out', 'root.pem');
ssl('ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', 'ca.key');
ssl('req', '-new', '-key', 'ca.key', '-subj', '/CN=Test Attestation CA', '-out', 'ca.csr');
fs.writeFileSync(path.join(dir, 'ca.ext'), 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n');
ssl('x509', '-req', '-in', 'ca.csr', '-CA', 'root.pem', '-CAkey', 'root.key', '-CAcreateserial', '-days', '3650', '-extfile', 'ca.ext', '-out', 'ca.pem');
const root = fs.readFileSync(path.join(dir, 'root.pem'), 'utf8');

const cbor = (v) => {
  const head = (major, n) => n < 24 ? Buffer.from([(major << 5) | n]) : n < 256 ? Buffer.from([(major << 5) | 24, n]) : n < 65536 ? Buffer.from([(major << 5) | 25, n >> 8, n & 255]) : Buffer.concat([Buffer.from([(major << 5) | 26]), Buffer.from([(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255])]);
  if (Buffer.isBuffer(v)) return Buffer.concat([head(2, v.length), v]);
  if (typeof v === 'string') { const b = Buffer.from(v); return Buffer.concat([head(3, b.length), b]); }
  if (Array.isArray(v)) return Buffer.concat([head(4, v.length), ...v.map(cbor)]);
  const entries = Object.entries(v);
  return Buffer.concat([head(5, entries.length), ...entries.flatMap(([k, x]) => [cbor(k), cbor(x)])]);
};

/** Аттестация как от iPhone: новый ключ, authData, сертификат с nonce. */
function makeAttestation(challenge, { appId = APP, counter = 0, env = 'appattestdevelop' } = {}) {
  const name = crypto.randomBytes(4).toString('hex');
  ssl('ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', `${name}.key`);
  const priv = crypto.createPrivateKey(fs.readFileSync(path.join(dir, `${name}.key`)));
  const spki = crypto.createPublicKey(priv).export({ type: 'spki', format: 'der' });
  const keyId = sha256(spki.subarray(spki.length - 65));
  const counterBuf = Buffer.alloc(4); counterBuf.writeUInt32BE(counter);
  const idLength = Buffer.from([0, 32]);
  const authData = Buffer.concat([sha256(Buffer.from(appId)), Buffer.from([0x40]), counterBuf, Buffer.from(env.padEnd(16, '\0'), 'latin1'), idLength, keyId, Buffer.from([0xa5])]);
  const nonce = sha256(Buffer.concat([authData, sha256(Buffer.from(challenge, 'base64'))]));
  ssl('req', '-new', '-key', `${name}.key`, '-subj', '/CN=key', '-out', `${name}.csr`);
  fs.writeFileSync(path.join(dir, `${name}.ext`), `1.2.840.113635.100.8.2=DER:3024A1220420${nonce.toString('hex').toUpperCase()}\n`);
  ssl('x509', '-req', '-in', `${name}.csr`, '-CA', 'ca.pem', '-CAkey', 'ca.key', '-CAcreateserial', '-days', '30', '-extfile', `${name}.ext`, '-out', `${name}.pem`);
  const leaf = new crypto.X509Certificate(fs.readFileSync(path.join(dir, `${name}.pem`))).raw;
  const middle = new crypto.X509Certificate(fs.readFileSync(path.join(dir, 'ca.pem'))).raw;
  const object = cbor({ fmt: 'apple-appattest', attStmt: { x5c: [leaf, middle], receipt: Buffer.from('r') }, authData });
  return { keyId: keyId.toString('base64'), attestation: object.toString('base64'), priv };
}

function makeAssertion(priv, challenge, counter, appId = APP) {
  const c = Buffer.alloc(4); c.writeUInt32BE(counter);
  const authenticatorData = Buffer.concat([sha256(Buffer.from(appId)), Buffer.from([0x40]), c]);
  const nonce = sha256(Buffer.concat([authenticatorData, sha256(Buffer.from(challenge, 'base64'))]));
  const signature = crypto.sign('sha256', nonce, priv);
  return cbor({ signature, authenticatorData }).toString('base64');
}

const options = { root, appId: APP };

test('аттестация: цепочка до корня, nonce, ключ и приложение сходятся — выдаётся сессия', () => {
  attest.reset();
  const ID = 'install-attest-0001';
  const { challenge } = attest.challenge(ID);
  const a = makeAttestation(challenge);
  const s = attest.attest(ID, { keyId: a.keyId, attestation: a.attestation }, options);
  assert.ok(attest.validSession(ID, s.session));
  assert.equal(attest.validSession('install-attest-other', s.session), false);
  assert.equal(attest.validSession(ID, s.session.replace(/.$/, (c) => (c === 'A' ? 'B' : 'A'))), false);
  // Подтверждение подписью: счётчик растёт; повтор того же счётчика — отказ.
  const ch2 = attest.challenge(ID).challenge;
  assert.ok(attest.validSession(ID, attest.assert(ID, { keyId: a.keyId, assertion: makeAssertion(a.priv, ch2, 1) }, options).session));
  const ch3 = attest.challenge(ID).challenge;
  assert.throws(() => attest.assert(ID, { keyId: a.keyId, assertion: makeAssertion(a.priv, ch3, 1) }, options), /повтор/);
});

test('подделки не проходят: чужой вызов, другое приложение, чужой корень, ненулевой счётчик, чужой ключ', () => {
  const challenge = crypto.randomBytes(32).toString('base64');
  const a = makeAttestation(challenge);
  assert.ok(attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, options));
  assert.throws(() => attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge: crypto.randomBytes(32).toString('base64') }, options), /не тот запрос/);
  assert.throws(() => attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, { root, appId: 'OTHER.app' }), /другое приложение/);
  assert.throws(() => attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, { root: attest.APPLE_ATTEST_ROOT, appId: APP }), /не от Apple/);
  assert.throws(() => attest.verifyAttestation({ keyId: crypto.randomBytes(32).toString('base64'), attestation: a.attestation, challenge }, options), /не тот ключ/);
  const used = makeAttestation(challenge, { counter: 3 });
  assert.throws(() => attest.verifyAttestation({ keyId: used.keyId, attestation: used.attestation, challenge }, options), /уже использовался/);
  assert.throws(() => attest.verifyAttestation({ keyId: a.keyId, attestation: Buffer.from('мусор').toString('base64'), challenge }, options), /Проверка приложения не прошла/);
  // Вызов одноразовый: второй раз тем же не аттестовать.
  attest.reset();
  const ID = 'install-attest-0002';
  const ch = attest.challenge(ID).challenge;
  const b = makeAttestation(ch);
  attest.attest(ID, { keyId: b.keyId, attestation: b.attestation }, options);
  assert.throws(() => attest.attest(ID, { keyId: b.keyId, attestation: b.attestation }, options), /устарел/);
});

test('режимы: мягкий пропускает без сессии, строгий — только с сессией, выключенный — всех', () => {
  attest.reset();
  const ID = 'install-attest-0003';
  const saved = process.env.ATTEST_MODE;
  try {
    process.env.ATTEST_MODE = 'soft';
    assert.equal(attest.allow(ID, ''), true);
    process.env.ATTEST_MODE = 'strict';
    assert.equal(attest.allow(ID, ''), false);
    const ch = attest.challenge(ID).challenge;
    const a = makeAttestation(ch);
    const s = attest.attest(ID, { keyId: a.keyId, attestation: a.attestation }, options);
    assert.equal(attest.allow(ID, s.session), true);
    process.env.ATTEST_MODE = 'off';
    assert.equal(attest.allow(ID, 'что угодно'), true);
  } finally {
    if (saved === undefined) delete process.env.ATTEST_MODE; else process.env.ATTEST_MODE = saved;
  }
});

test('корень Apple в коде — настоящий сертификат App Attestation Root CA', () => {
  const apple = new crypto.X509Certificate(attest.APPLE_ATTEST_ROOT);
  assert.match(apple.subject, /Apple App Attestation Root CA/);
  assert.equal(apple.fingerprint256, '1C:B9:82:3B:A2:8B:A6:AD:2D:33:A0:06:94:1D:E2:AE:4F:51:3E:F1:D4:E8:31:B9:F7:E0:FA:7B:62:42:C9:32');
});

test('переезд на другой аккаунт разработчика: APP_ATTEST_APP_ID списком — проходят старые и новые сборки', () => {
  const challenge = crypto.randomBytes(32).toString('base64');
  const a = makeAttestation(challenge);
  assert.ok(attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, { root, appId: ['OLDTEAM123.com.old.app', APP] }));
  assert.throws(() => attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, { root, appId: ['OLDTEAM123.com.old.app', 'NEWTEAM456.com.new.app'] }), /другое приложение/);
  const before = process.env.APP_ATTEST_APP_ID;
  process.env.APP_ATTEST_APP_ID = ` OLDTEAM123.com.old.app , ${APP} `;
  try {
    assert.ok(attest.verifyAttestation({ keyId: a.keyId, attestation: a.attestation, challenge }, { root }));
  } finally {
    if (before === undefined) delete process.env.APP_ATTEST_APP_ID; else process.env.APP_ATTEST_APP_ID = before;
  }
});

test('счёт без подтверждения: по дням, телефонам и сборкам; мягкий режим никому не мешает, строгий — включается настройкой', () => {
  attest.reset();
  const saved = { mode: process.env.ATTEST_MODE, from: process.env.ATTEST_STRICT_FROM_BUILD };
  const lines = [], log = console.log, warn = console.warn;
  console.log = (x) => lines.push(x); console.warn = (x) => lines.push(x);
  const DAY = 86_400_000, start = Date.parse('2026-12-01T10:00:00Z');
  const phone = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  try {
    delete process.env.ATTEST_MODE; delete process.env.ATTEST_STRICT_FROM_BUILD;
    assert.equal(attest.mode(), 'soft', 'по умолчанию — мягкий режим');
    for (let i = 0; i < 3; i += 1) assert.equal(attest.allow(phone(1), 'нет', { build: 101, now: start }), true);
    assert.equal(attest.allow(phone(2), undefined, { now: start }), true);
    assert.equal(lines.filter((l) => /без подтверждения/.test(l)).length, 2, 'в журнале — раз в сутки на сборку');
    // Назавтра — итог дня одной строкой.
    attest.allow(phone(1), 'нет', { build: 101, now: start + DAY });
    const total = lines.find((l) => l.startsWith('[attest] 2026-12-01'));
    assert.match(total, /запросов 4, без подтверждения 4 \(100,0 %\), телефонов без него 2 из 2; сборки: 101 — 3, неизвестная — 1\. До строгого режима: 0 из 7/);

    // Строгий: старая сборка без подтверждения не проходит; с ATTEST_STRICT_FROM_BUILD — как раньше.
    process.env.ATTEST_MODE = ' Strict ';
    assert.equal(attest.mode(), 'strict');
    assert.equal(attest.allow(phone(1), 'нет', { build: 101, now: start + DAY }), false);
    process.env.ATTEST_STRICT_FROM_BUILD = '200';
    assert.equal(attest.allow(phone(1), 'нет', { build: 101, now: start + DAY }), true);
    assert.equal(attest.allow(phone(3), 'нет', { build: 240, now: start + DAY }), false);
    // Опечатка не включает строгий режим и видна в журнале при запуске.
    process.env.ATTEST_MODE = 'strikt';
    assert.equal(attest.mode(), 'soft');
    assert.match(attest.startupLine(), /режим soft.*ATTEST_MODE=strikt не понят/);
  } finally {
    console.log = log; console.warn = warn;
    for (const [name, value] of [['ATTEST_MODE', saved.mode], ['ATTEST_STRICT_FROM_BUILD', saved.from]]) if (value === undefined) delete process.env[name]; else process.env[name] = value;
  }
});

test('когда включать строгий режим: семь спокойных дней подряд', () => {
  const now = Date.parse('2026-12-20T10:00:00Z');
  const day = (n) => new Date(now - n * 86_400_000).toISOString().slice(0, 10);
  const calm = Object.fromEntries(Array.from({ length: 8 }, (_, i) => [day(i + 1), { ok: 990, missing: 5 }]));
  assert.equal(attest.calmDays(calm, now), 8);
  assert.match(attest.summary(day(1), calm, now), /Можно включать строгий режим: ATTEST_MODE=strict/);
  assert.equal(attest.calmDays({ ...calm, [day(3)]: { ok: 900, missing: 100 } }, now), 2);
  assert.equal(attest.calmDays({}, now), 0);
});

test('ключи, которыми полгода не пользовались, убираются; счёт хранится 60 дней', () => {
  attest.reset();
  const dirBefore = config.dataDir;
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'attest-old-'));
  const at = (days) => new Date(Date.now() - days * 86_400_000).toISOString();
  fs.writeFileSync(path.join(config.dataDir, 'attest.json'), JSON.stringify({ keys: { a: { installId: 'x', createdAt: at(300) }, b: { installId: 'y', createdAt: at(300), lastAt: at(10) } }, stats: { '2020-01-01': { ok: 1, missing: 1 } } }));
  try {
    assert.equal(attest.cleanup(), 1);
    attest.allow('00000000-0000-4000-8000-000000000009', 'нет');
    attest.cleanup(Date.now() + 200 * 86_400_000);
    const saved = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'attest.json'), 'utf8'));
    assert.deepEqual(Object.keys(saved.keys), []);
    assert.ok(!saved.stats['2020-01-01']);
  } finally { config.dataDir = dirBefore; attest.reset(); }
});
