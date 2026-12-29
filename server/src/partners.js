// Вход через Apple и Google. Приложение присылает их подписанный ответ (JWT) — подпись, срок и адресат сверяются здесь.
//   Apple  — работает без настройки: ответ должен быть выдан нашему приложению (APPLE_BUNDLE_ID). Выключить — APPLE_SIGNIN=0.
//            С ключом (APPLE_SIGNIN_KEY, APPLE_SIGNIN_KEY_ID, APPLE_TEAM_ID) вход отзывается, когда аккаунт удаляют: этого требует App Store.
//   Google — когда задан GOOGLE_CLIENT_ID: console.cloud.google.com → Google Auth Platform → Clients → iOS.
import crypto from 'node:crypto';
import fs from 'node:fs';
import { ApiError, readJSON, request } from './util.js';
import { bundleIds } from './payments.js';
import { emailOf } from './login.js';

const PARTNERS = {
  apple: {
    title: 'Apple', issuers: ['https://appleid.apple.com'],
    keys: () => process.env.APPLE_KEYS_URL || 'https://appleid.apple.com/auth/keys',
    apps: () => (process.env.APPLE_SIGNIN === '0' ? [] : bundleIds()),
  },
  google: {
    title: 'Google', issuers: ['https://accounts.google.com', 'accounts.google.com'],
    keys: () => process.env.GOOGLE_KEYS_URL || 'https://www.googleapis.com/oauth2/v3/certs',
    apps: () => [process.env.GOOGLE_CLIENT_ID].map((id) => String(id || '').trim()).filter(Boolean),
  },
};

/** Подключённые способы — приложению: у Google оно спрашивает от этого имени. */
export function ways() {
  const google = PARTNERS.google.apps()[0];
  return { ...(PARTNERS.apple.apps().length ? { apple: true } : {}), ...(google ? { google } : {}) };
}

// ---------- открытые ключи ----------

const DAY = 86_400_000;
const shelf = new Map(); // способ → { at, tried, keys }

/** Ключи меняются раз в месяцы. Незнакомый номер ключа — спросить заново, но не чаще раза в минуту. */
async function keyFor(kind, kid, now) {
  const kept = shelf.get(kind);
  const known = kept?.keys.find((key) => key.kid === kid);
  if (known && now - kept.at < DAY) return known;
  if (kept && now - kept.tried < 60_000) return known;
  if (kept) kept.tried = now;
  const response = await request(PARTNERS[kind].keys(), {}, 10_000).catch(() => null);
  const keys = response?.ok ? (await readJSON(response)).keys : null;
  if (!Array.isArray(keys)) {
    if (known) return known;
    throw new ApiError(503, 'Проверить вход не получилось. Попробуйте ещё раз.', { code: 'busy', retryable: true });
  }
  shelf.set(kind, { at: now, tried: now, keys });
  return keys.find((key) => key.kid === kid);
}

const part = (text) => JSON.parse(Buffer.from(text, 'base64url').toString('utf8'));
const refuse = (title) => new ApiError(400, `Вход через ${title} не подтвердился. Попробуйте ещё раз.`, { code: 'partner' });

const used = new Map(); // отпечаток ответа → когда он истечёт

/**
 * Кто вошёл: { value, shown, mail, name }. `mail` — почта, которой человек точно владеет: по ней узнаём аккаунт, заведённый
 * раньше по коду.
 */
export async function check(kind, { token, nonce } = {}, now = Date.now()) {
  const partner = PARTNERS[kind], apps = partner?.apps() ?? [];
  if (!apps.length) throw new ApiError(503, 'Этот способ входа пока не подключён.', { code: 'off' });
  const [head, body, sign, more] = String(token ?? '').slice(0, 8192).split('.');
  let header, claims;
  try { header = part(head); claims = part(body); } catch { throw refuse(partner.title); }
  if (header.alg !== 'RS256' || !sign || more !== undefined) throw refuse(partner.title);
  const key = await keyFor(kind, String(header.kid || ''), now);
  if (!key || !signed(key, `${head}.${body}`, sign)) throw refuse(partner.title);
  const fresh = Number(claims.exp) * 1000 > now - 60_000;
  const ours = [].concat(claims.aud).some((app) => apps.includes(app));
  const asked = claims.nonce === crypto.createHash('sha256').update(String(nonce ?? '')).digest('hex');
  if (!partner.issuers.includes(claims.iss) || !ours || !fresh || !asked || !claims.sub) throw refuse(partner.title);
  // Ответ одноразовый: перехваченный второй раз не войдёт.
  for (const [mark, until] of used) if (until < now) used.delete(mark);
  const mark = crypto.createHash('sha256').update(sign).digest('base64');
  if (used.has(mark)) throw refuse(partner.title);
  used.set(mark, Number(claims.exp) * 1000 + 60_000);
  return { value: String(claims.sub), ...mailOf(kind, claims), name: String(claims.given_name || claims.name || '') };
}

function signed(key, text, sign) {
  try { return crypto.verify('RSA-SHA256', Buffer.from(text), crypto.createPublicKey({ key, format: 'jwk' }), Buffer.from(sign, 'base64url')); } catch { return false; }
}

/** Почта из ответа. Apple проверяет её сама; Google отвечает за свои адреса, а чужой когда-то проверенный мог сменить хозяина. */
function mailOf(kind, claims) {
  const hidden = kind === 'apple' && [true, 'true'].includes(claims.is_private_email);
  if (!claims.email || hidden) return { shown: '', mail: null };
  let mail;
  try { mail = emailOf(claims.email); } catch { return { shown: '', mail: null }; }
  const own = kind === 'apple' || Boolean(claims.hd) || /@(gmail|googlemail)\.com$/.test(mail.value);
  return { shown: mail.shown, mail: own && [true, 'true'].includes(claims.email_verified) ? mail : null };
}

// ---------- отзыв входа Apple ----------

const appleKey = () => {
  const { APPLE_SIGNIN_KEY: key, APPLE_SIGNIN_KEY_ID: id, APPLE_TEAM_ID: team } = process.env;
  if (!key || !id || !team) return null;
  return { id, team, text: key.includes('BEGIN') ? key.replaceAll('\\n', '\n') : fs.readFileSync(key, 'utf8') };
};
const APPLE = () => process.env.APPLE_ID_URL || 'https://appleid.apple.com';

async function askApple(path, fields, now = Date.now()) {
  const key = appleKey(), app = bundleIds()[0], text = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const iat = Math.floor(now / 1000);
  const claim = `${text({ alg: 'ES256', kid: key.id })}.${text({ iss: key.team, iat, exp: iat + 300, aud: 'https://appleid.apple.com', sub: app })}`;
  const sign = crypto.sign('SHA256', Buffer.from(claim), { key: key.text, dsaEncoding: 'ieee-p1363' }).toString('base64url');
  return request(`${APPLE()}${path}`, { method: 'POST', body: new URLSearchParams({ client_id: app, client_secret: `${claim}.${sign}`, ...fields }) }, 10_000);
}

/** Обменять одноразовый код входа на ключ отзыва. Не вышло — вход всё равно состоялся. */
export async function keepsake(code) {
  if (!code) return null;
  try {
    if (!appleKey()) return null;
    const response = await askApple('/auth/token', { grant_type: 'authorization_code', code: String(code).slice(0, 2048) });
    if (response.ok) return (await readJSON(response)).refresh_token || null;
    console.warn(`[login] Apple не обменяла код входа (${response.status})`);
  } catch (error) { console.warn(`[login] Apple не обменяла код входа: ${error.message}`); }
  return null;
}

/** Аккаунт удалили — приложение больше не числится в «Вход с Apple» у человека. */
export async function revoke(keepsake) {
  try {
    if (!keepsake || !appleKey()) return;
    const response = await askApple('/auth/revoke', { token: keepsake, token_type_hint: 'refresh_token' });
    if (!response.ok) console.warn(`[login] Apple не отозвала вход (${response.status})`);
  } catch (error) { console.warn(`[login] Apple не отозвала вход: ${error.message}`); }
}

/** Для тестов. */
export function reset() { shelf.clear(); used.clear(); }
