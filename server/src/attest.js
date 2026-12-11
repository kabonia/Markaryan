// App Attest: доступ к ИИ — только настоящему приложению на настоящем iPhone. Ключ живёт в Secure Enclave,
// Apple подтверждает, что ключ создан нашим приложением (команда и bundle id) на настоящем устройстве.
// Приложение аттестует ключ один раз, затем раз в несколько дней подтверждает его подписью — сервер выдаёт
// сессию на 7 дней (заголовок X-App-Session).
// ATTEST_MODE: off — не проверять; soft (по умолчанию) — проверять и записывать, но не мешать (старые версии
// приложения работают); strict — ИИ только с сессией (включать, когда новая версия разошлась).
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

/** Apple App Attestation Root CA (действует до 2045 г.), https://www.apple.com/certificateauthority/ */
export const APPLE_ATTEST_ROOT = `-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----`;
// Team ID + bundle ID. Через запятую — несколько (переезд на другой аккаунт разработчика: старые и новые сборки).
const APP_ID = () => String(process.env.APP_ATTEST_APP_ID || 'QFKA6588C4.com.sochiart.markaryan').split(',').map((s) => s.trim()).filter(Boolean);
/** Хэш приложения из authData совпадает с одним из разрешённых (appId — строка или список). */
const sameApp = (hash, appId) => [].concat(appId).some((id) => hash.equals(sha256(Buffer.from(id))));
const NONCE_OID = Buffer.from([0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x08, 0x02]); // 1.2.840.113635.100.8.2
const SESSION_DAYS = 7;
const CHALLENGE_MS = 5 * 60_000;

export const mode = () => ['off', 'soft', 'strict'].includes(process.env.ATTEST_MODE) ? process.env.ATTEST_MODE : 'soft';

const sha256 = (data) => crypto.createHash('sha256').update(data).digest();
const fail = (message) => new ApiError(400, `Проверка приложения не прошла: ${message}.`);

// MARK: CBOR (только то, что нужно для App Attest)

export function cbor(buf) {
  let pos = 0;
  const need = (n) => { if (pos + n > buf.length) throw fail('обрыв данных'); };
  const read = (depth = 0) => {
    if (depth > 16) throw fail('слишком глубоко');
    need(1);
    const head = buf[pos++], major = head >> 5, info = head & 31;
    const length = () => {
      if (info < 24) return info;
      if (info === 24) { need(1); return buf[pos++]; }
      if (info === 25) { need(2); const v = buf.readUInt16BE(pos); pos += 2; return v; }
      if (info === 26) { need(4); const v = buf.readUInt32BE(pos); pos += 4; return v; }
      throw fail('длина');
    };
    switch (major) {
      case 0: return length();
      case 1: return -1 - length();
      case 2: { const n = length(); need(n); const v = buf.subarray(pos, pos + n); pos += n; return v; }
      case 3: { const n = length(); need(n); const v = buf.toString('utf8', pos, pos + n); pos += n; return v; }
      case 4: { const n = length(); if (n > 64) throw fail('массив'); return Array.from({ length: n }, () => read(depth + 1)); }
      case 5: { const n = length(); if (n > 64) throw fail('словарь'); const m = new Map(); for (let i = 0; i < n; i++) { const k = read(depth + 1); m.set(k, read(depth + 1)); } return m; }
      case 6: length(); return read(depth + 1);
      case 7: if (info === 20) return false; if (info === 21) return true; if (info === 22) return null; throw fail('тип');
      default: throw fail('тип');
    }
  };
  return read();
}

// MARK: DER: одноразовое число (nonce) из расширения сертификата Apple

function tlv(buf, pos) {
  if (pos + 2 > buf.length) return null;
  const tag = buf[pos];
  let len = buf[pos + 1], head = 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n < 1 || n > 3 || pos + 2 + n > buf.length) return null;
    len = 0;
    for (let i = 0; i < n; i++) len = (len << 8) | buf[pos + 2 + i];
    head = 2 + n;
  }
  if (pos + head + len > buf.length) return null;
  return { tag, start: pos + head, end: pos + head + len };
}

export function certNonce(der) {
  const at = der.indexOf(NONCE_OID);
  if (at < 0) return null;
  let p = at + NONCE_OID.length;
  let t = tlv(der, p);
  if (t && t.tag === 0x01) { p = t.end; t = tlv(der, p); }           // critical: BOOLEAN
  if (!t || t.tag !== 0x04) return null;                             // OCTET STRING
  const seq = tlv(der, t.start);
  if (!seq || seq.tag !== 0x30) return null;
  for (let q = seq.start; q < seq.end;) {
    const item = tlv(der, q);
    if (!item) return null;
    if (item.tag === 0xa1) {
      const inner = tlv(der, item.start);
      return inner && inner.tag === 0x04 && inner.end - inner.start === 32 ? der.subarray(inner.start, inner.end) : null;
    }
    q = item.end;
  }
  return null;
}

// MARK: Проверка аттестации и подтверждений

/** Аттестация ключа: цепочка до корня Apple, nonce, ключ, приложение, счётчик. Возвращает открытый ключ и среду. */
export function verifyAttestation({ keyId, attestation, challenge }, { root = APPLE_ATTEST_ROOT, appId = APP_ID(), now = new Date() } = {}) {
  const obj = cbor(Buffer.from(String(attestation || ''), 'base64'));
  if (!(obj instanceof Map) || obj.get('fmt') !== 'apple-appattest') throw fail('не тот формат');
  const stmt = obj.get('attStmt'), authData = obj.get('authData');
  const x5c = stmt instanceof Map ? stmt.get('x5c') : null;
  if (!Array.isArray(x5c) || x5c.length < 2 || !Buffer.isBuffer(authData) || authData.length < 55) throw fail('нет сертификатов');
  const leaf = new crypto.X509Certificate(x5c[0]);
  const middle = new crypto.X509Certificate(x5c[1]);
  const apple = new crypto.X509Certificate(root);
  if (!leaf.verify(middle.publicKey) || !middle.verify(apple.publicKey)) throw fail('подпись не от Apple');
  for (const c of [leaf, middle]) if (now < new Date(c.validFrom) || now > new Date(c.validTo)) throw fail('сертификат просрочен');
  const nonce = sha256(Buffer.concat([authData, sha256(Buffer.from(String(challenge), 'base64'))]));
  const inCert = certNonce(leaf.raw);
  if (!inCert || !inCert.equals(nonce)) throw fail('не тот запрос');
  const key = Buffer.from(String(keyId || ''), 'base64');
  const spki = leaf.publicKey.export({ type: 'spki', format: 'der' });
  if (key.length !== 32 || !sha256(spki.subarray(spki.length - 65)).equals(key)) throw fail('не тот ключ');
  if (!sameApp(authData.subarray(0, 32), appId)) throw fail('другое приложение');
  if (authData.readUInt32BE(33) !== 0) throw fail('ключ уже использовался');
  const aaguid = authData.subarray(37, 53).toString('latin1');
  const env = aaguid === 'appattestdevelop' ? 'development' : aaguid === 'appattest\0\0\0\0\0\0\0' ? 'production' : null;
  if (!env) throw fail('неизвестная среда');
  const idLength = authData.readUInt16BE(53);
  if (!authData.subarray(55, 55 + idLength).equals(key)) throw fail('не тот ключ');
  return { publicKey: leaf.publicKey.export({ type: 'spki', format: 'pem' }), env };
}

/** Подтверждение подписью ранее аттестованного ключа; счётчик растёт — повтор старого подтверждения не пройдёт. */
export function verifyAssertion({ assertion, challenge }, stored, { appId = APP_ID() } = {}) {
  const obj = cbor(Buffer.from(String(assertion || ''), 'base64'));
  const signature = obj instanceof Map ? obj.get('signature') : null;
  const authData = obj instanceof Map ? obj.get('authenticatorData') : null;
  if (!Buffer.isBuffer(signature) || !Buffer.isBuffer(authData) || authData.length < 37) throw fail('нет подписи');
  const nonce = sha256(Buffer.concat([authData, sha256(Buffer.from(String(challenge), 'base64'))]));
  if (!crypto.verify('sha256', nonce, stored.publicKey, signature)) throw fail('подпись не сошлась');
  if (!sameApp(authData.subarray(0, 32), appId)) throw fail('другое приложение');
  const counter = authData.readUInt32BE(33);
  if (counter <= (stored.counter || 0)) throw fail('повтор');
  return counter;
}

// MARK: Ключи, вызовы и сессии

const file = () => path.join(config.dataDir, 'attest.json');
let state = null;
function load() {
  if (state) return state;
  try { state = JSON.parse(fs.readFileSync(file(), 'utf8')); } catch { state = { keys: {}, stats: {} }; }
  state.keys ||= {}; state.stats ||= {};
  return state;
}
function persist() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  // Атомарно: обрыв посреди записи не оставит обрезанный файл ключей (все установки пришлось бы проверять заново).
  fs.writeFileSync(`${file()}.tmp`, JSON.stringify(state), { mode: 0o600 });
  fs.renameSync(`${file()}.tmp`, file());
}
export function reset() { state = { keys: {}, stats: {} }; challenges.clear(); }

function secret() {
  if (process.env.ATTEST_SECRET) return process.env.ATTEST_SECRET;
  const f = path.join(config.dataDir, 'attest-secret');
  try { return fs.readFileSync(f, 'utf8').trim(); } catch {
    const value = crypto.randomBytes(32).toString('base64url');
    fs.mkdirSync(config.dataDir, { recursive: true });
    fs.writeFileSync(f, value, { mode: 0o600 });
    return value;
  }
}

const challenges = new Map();
export function challenge(installId) {
  const now = Date.now();
  if (challenges.size > 50_000) for (const [k, v] of challenges) if (v.exp < now) challenges.delete(k);
  const value = crypto.randomBytes(32).toString('base64');
  challenges.set(installId, { value, exp: now + CHALLENGE_MS });
  return { challenge: value };
}
function takeChallenge(installId) {
  const c = challenges.get(installId);
  challenges.delete(installId);
  if (!c || c.exp < Date.now()) throw fail('запрос устарел, повторите');
  return c.value;
}

function session(installId, keyId) {
  const exp = Math.floor(Date.now() / 1000) + SESSION_DAYS * 86_400;
  const body = `${installId}.${exp}.${sha256(Buffer.from(keyId)).toString('base64url').slice(0, 12)}`;
  const sig = crypto.createHmac('sha256', secret()).update(body).digest('base64url');
  return { session: `${body}.${sig}`, expiresAt: new Date(exp * 1000).toISOString() };
}

/** Сессия подлинная, не просрочена и выдана этой установке. */
export function validSession(installId, token) {
  const parts = String(token || '').split('.');
  if (parts.length !== 4 || parts[0] !== installId) return false;
  const body = parts.slice(0, 3).join('.');
  const expected = Buffer.from(crypto.createHmac('sha256', secret()).update(body).digest('base64url'));
  const given = Buffer.from(parts[3]);
  return given.length === expected.length && crypto.timingSafeEqual(given, expected) && Number(parts[1]) * 1000 > Date.now();
}

export function attest(installId, body, options) {
  const keyId = String(body?.keyId || '');
  const proof = verifyAttestation({ keyId, attestation: body?.attestation, challenge: takeChallenge(installId) }, options);
  load().keys[keyId] = { installId, publicKey: proof.publicKey, counter: 0, env: proof.env, createdAt: new Date().toISOString() };
  persist();
  return session(installId, keyId);
}

export function assert(installId, body, options) {
  const keyId = String(body?.keyId || '');
  const stored = load().keys[keyId];
  if (!stored || stored.installId !== installId) throw new ApiError(409, 'Ключ не найден — нужна новая проверка приложения.');
  stored.counter = verifyAssertion({ assertion: body?.assertion, challenge: takeChallenge(installId) }, stored, options);
  stored.lastAt = new Date().toISOString();
  persist();
  return session(installId, keyId);
}

/** Пропустить ли запрос к ИИ. В мягком режиме — всегда да, но считаем, сколько запросов без сессии. */
export function allow(installId, token) {
  if (mode() === 'off') return true;
  const ok = validSession(installId, token);
  const s = load().stats;
  const day = new Date().toISOString().slice(0, 10);
  s[day] ||= { ok: 0, missing: 0 };
  s[day][ok ? 'ok' : 'missing'] += 1;
  if ((s[day].ok + s[day].missing) % 50 === 1) persist();
  return ok || mode() === 'soft';
}

/** Удаление аккаунта: ключи App Attest установки (сессии без ключа больше не продлеваются). */
export function forget(installId) {
  const s = load();
  let n = 0;
  for (const [keyId, k] of Object.entries(s.keys)) if (k.installId === installId) { delete s.keys[keyId]; n += 1; }
  if (n) persist();
  return n;
}
