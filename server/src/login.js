// Вход в приложение: код на номер телефона или на почту, Apple и Google (partners.js). Паролей нет; номер и почта новые — аккаунт заводится сам, знакомые —
// открывается прежний (people.js). Приложение показывает только те способы, что здесь подключены (GET /v1/login).
//   GET  /v1/login            — способы входа и кто вошёл на этом телефоне
//   POST /v1/login/code       — {phone, via?} или {email}: отправить код → {id, wait, shown, via}; via — sms, whatsapp или telegram
//   POST /v1/login/enter      — {id, code, name?, link?}: войти или (`link`) добавить способ к своему аккаунту
//   POST /v1/login/partner    — {kind: apple | google, token, nonce, name?, code?, link?}: войти их подписанным ответом
//   POST /v1/login/name       — {name}
//   POST /v1/login/leave      — {everywhere?}: выйти на этом телефоне или на всех
//   GET  /v1/login/objects    — объекты аккаунта на сервере: новый телефон открывает их по коду
import crypto from 'node:crypto';
import { ApiError } from './util.js';
import { limiter } from './guard.js';
import { PHONE_CODES } from './phone-codes.js';
import * as sms from './sms.js';
import * as mail from './mail.js';
import * as dexatel from './dexatel.js';
import * as partners from './partners.js';
import * as people from './people.js';
import * as objectSync from './object-sync.js';

const DAY = 86_400_000;
const CODE_MS = 10 * 60_000, PAUSE_MS = 45_000, TRIES = 5;
const setting = (name, fallback) => () => Math.max(0, Math.floor(Number(process.env[name] ?? fallback) || 0));

/** Куда шлём: весь мир или только коды из SMS_COUNTRIES («7,374,995»); null — весь мир. */
const countries = () => {
  const only = String(process.env.SMS_COUNTRIES || '').split(',').map((c) => c.replace(/\D/g, '')).filter((c) => PHONE_CODES[c]);
  return only.length ? only : null;
};
/** Куда прислать код на номер: первый — тот, что приложение предложит само. Сообщение в мессенджере в разы дешевле СМС. */
const channels = () => [dexatel.telegramReady() && 'telegram', dexatel.whatsappReady() && 'whatsapp', sms.available() && 'sms'].filter(Boolean);
export const ways = () => { const by = channels(); return { phone: by.length > 0, email: mail.available(), ...partners.ways(), ...(by.length && countries() ? { countries: countries() } : {}), ...(by.length && by.join() !== 'sms' ? { channels: by } : {}) }; };
const NAMES = { telegram: 'Telegram', whatsapp: 'WhatsApp' };
async function sendTo(via, phone, code, lang) {
  if (via === 'sms') return sms.sendCode(phone, code, lang);
  const { ok, status, why } = await dexatel.messenger(via, phone, code);
  if (ok) return undefined;
  console.warn(`[${via}] поставщик не принял сообщение (${status || 'нет связи'}${why ? `, ${why}` : ''})`);
  throw new ApiError(503, `Код в ${NAMES[via]} не отправился. Выберите другой способ.`, { code: 'channel', retryable: true });
}

/** Номер с кодом страны, цифрами; привычное «8 900…» — это +7. */
export function phoneOf(value) {
  let digits = String(value ?? '').replace(/\D/g, '');
  if (digits.length === 11 && digits.startsWith('8')) digits = `7${digits.slice(1)}`;
  // Ни один код страны не начинается с другого: подойдёт только один — в одну, две или три цифры.
  const country = [1, 2, 3].map((n) => digits.slice(0, n)).find((c) => PHONE_CODES[c]);
  if (country && countries() && !countries().includes(country)) throw new ApiError(400, 'Сообщения в эту страну пока не отправляем. Войдите по почте.', { code: 'country' });
  const rest = digits.slice(country?.length || 0), [least, most] = PHONE_CODES[country] || [];
  if (!country || rest.length < least || rest.length > most) throw new ApiError(400, 'Проверьте номер телефона.', { code: 'phone' });
  return { value: digits, shown: `+${country} ${rest.slice(0, rest.length > 9 ? 3 : 2)} ••• •• ${rest.slice(-2)}` };
}
export function emailOf(value) {
  const email = String(value ?? '').trim().toLowerCase();
  if (email.length > 120 || !/^[^@\s,;<>"]+@[^@\s,;<>"]+\.[^@\s,;<>".]{2,}$/.test(email)) throw new ApiError(400, 'Проверьте адрес почты.', { code: 'email' });
  const [name, domain] = email.split('@');
  return { value: email, shown: `${name.slice(0, name.length > 3 ? 2 : 1)}•••@${domain}` };
}

// ---------- коды ----------

/** Код живёт 10 минут; «Отправить ещё раз» шлёт тот же — какое бы сообщение ни дошло первым, оно подойдёт. */
const codes = new Map(); // id → { kind, value, shown, code, at, tries, phone, status }
const resent = limiter({ max: 1, ms: PAUSE_MS });
const perNumber = limiter({ max: setting('SMS_PER_NUMBER', 3), ms: DAY }), perMail = limiter({ max: setting('MAIL_PER_ADDRESS', 5), ms: DAY });
const perPhone = limiter({ max: setting('LOGIN_PER_PHONE', 10), ms: DAY });
/** У мобильного оператора за одним адресом — сотни людей: подтверждённым приложениям предел впятеро больше. */
const perPlace = limiter({ max: setting('LOGIN_PER_IP', 10), ms: DAY }), perPlaceGenuine = limiter({ max: () => setting('LOGIN_PER_IP', 10)() * 5, ms: DAY });
/** СМС стоят денег: всем, чью подлинность Apple не подтвердила, вместе — не больше стольких в сутки, чтобы чужая программа не выбрала предел
 * и не оставила без входа настоящих людей. */
const strangers = limiter({ max: setting('SMS_UNVERIFIED_PER_DAY', 60), ms: DAY });
const tooMany = () => new ApiError(429, 'Кодов на сегодня достаточно. Попробуйте завтра или войдите другим способом.', { code: 'limit' });

export async function start(phone, body, { ip = '', genuine = false, lang = 'ru', now = Date.now() } = {}) {
  const kind = body?.phone !== undefined ? 'phone' : 'email', by = channels();
  if (kind === 'phone' ? !by.length : !mail.available()) throw new ApiError(503, kind === 'phone' ? 'Вход по номеру пока не подключён.' : 'Вход по почте пока не подключён.', { code: 'off' });
  const { value, shown } = kind === 'phone' ? phoneOf(body.phone) : emailOf(body?.email);
  // Прежнее приложение о способе не говорит — ему СМС; выбранный способ успели выключить — первый из оставшихся.
  const asked = body?.via === undefined ? 'sms' : String(body.via), via = kind === 'phone' ? (by.includes(asked) ? asked : by[0]) : 'email';
  const target = `${kind}:${value}:${via}`, place = genuine ? perPlaceGenuine : perPlace, own = kind === 'phone' ? perNumber : perMail;
  if (resent.full(target, now)) throw new ApiError(429, 'Код уже отправлен. Новый можно запросить через минуту.', { code: 'wait', retryable: true });
  if (own.full(target, now) || perPhone.full(phone, now) || (ip && place.full(ip, now)) || (kind === 'phone' && !genuine && strangers.full('all', now))) throw tooMany();
  for (const [id, entry] of codes) if (now - entry.at > CODE_MS) codes.delete(id);
  let [id, entry] = [...codes].find(([, e]) => e.phone === phone && e.kind === kind && e.value === value && !e.status && e.tries < TRIES) || [];
  // Пауза — с начала отправки: второе касание, пока сообщение уходит, второго не шлёт.
  resent.add(target, now);
  if (!entry) {
    id = crypto.randomBytes(12).toString('base64url');
    entry = { kind, value, shown, code: String(crypto.randomInt(0, 1_000_000)).padStart(6, '0'), at: now, tries: 0, phone, status: null };
  }
  try { await (kind === 'phone' ? sendTo(via, value, entry.code, lang) : mail.sendCode(value, entry.code, lang)); } catch (error) { resent.forget(target); throw error; }
  own.add(target, now); perPhone.add(phone, now); if (ip) place.add(ip, now);
  if (kind === 'phone' && !genuine) strangers.add('all', now);
  entry.at = now;
  codes.set(id, entry);
  return { id, shown, wait: PAUSE_MS / 1000, minutes: CODE_MS / 60_000, ...(kind === 'phone' ? { via } : {}) };
}

const same = (a, b) => { const x = crypto.createHash('sha256').update(a).digest(), y = crypto.createHash('sha256').update(b).digest(); return crypto.timingSafeEqual(x, y); };

export function enter(phone, body, now = Date.now()) {
  const entry = codes.get(String(body?.id ?? ''));
  if (!entry || entry.phone !== phone || now - entry.at > CODE_MS) throw new ApiError(400, 'Код устарел. Запросите новый.', { code: 'old' });
  if (entry.tries >= TRIES) throw new ApiError(429, 'Пять ошибок подряд. Запросите новый код.', { code: 'tries' });
  if (!same(String(body?.code ?? '').replace(/\D/g, ''), entry.code)) {
    entry.tries += 1;
    const left = TRIES - entry.tries;
    throw Object.assign(left ? new ApiError(400, 'Код не подошёл.', { code: 'wrong' }) : new ApiError(429, 'Пять ошибок подряд. Запросите новый код.', { code: 'tries' }), { left });
  }
  // Ответ мог не дойти: тот же верный код на том же телефоне отвечает то же самое.
  const result = entry.status || people.enter(phone, entry, { link: body?.link === true, name: body?.name });
  // Код использован: войти на другом телефоне можно сразу, не выжидая паузы.
  if (!entry.status) for (const via of ['email', 'sms', 'whatsapp', 'telegram']) resent.forget(`${entry.kind}:${entry.value}:${via}`);
  entry.status = result;
  return { status: result.status, joinedCredits: result.joined?.credits || 0, me: people.look(phone) };
}

/** Вход через Apple или Google. Имя Apple называет приложению один раз, поэтому оно приходит рядом с ответом. */
export async function partner(phone, body, { ip = '', genuine = false, now = Date.now() } = {}) {
  const place = genuine ? perPlaceGenuine : perPlace;
  if (perPhone.full(phone, now) || (ip && place.full(ip, now))) throw tooMany();
  perPhone.add(phone, now); if (ip) place.add(ip, now);
  const kind = String(body?.kind ?? ''), who = await partners.check(kind, body, now);
  const keepsake = kind === 'apple' ? await partners.keepsake(body?.code) : null;
  const result = people.enter(phone, { kind, ...who, keepsake }, { link: body?.link === true, name: body?.name || who.name });
  return { status: result.status, joinedCredits: result.joined?.credits || 0, me: people.look(phone) };
}

// ---------- маршруты ----------

export async function route(req, res, url, { phone, installId, ip, genuine, lang, send, readBody }) {
  const at = `${req.method} ${url.pathname}`;
  if (at === 'GET /v1/login') { dexatel.look(); return send(res, 200, { ways: ways(), me: people.look(phone) }); }
  if (at === 'GET /v1/login/objects') return send(res, 200, { objects: people.look(phone) ? objectSync.listOf(installId) : [] });
  if (at === 'POST /v1/login/code') return send(res, 200, await start(phone, await readBody(req, 4096), { ip, genuine, lang }));
  if (at === 'POST /v1/login/enter') {
    try { return send(res, 200, enter(phone, await readBody(req, 4096))); } catch (error) {
      if (!(error instanceof ApiError) || error.left === undefined) throw error;
      return send(res, error.status, { error: error.message, code: error.code, left: error.left });
    }
  }
  if (at === 'POST /v1/login/partner') return send(res, 200, await partner(phone, await readBody(req, 16_384), { ip, genuine }));
  if (at === 'POST /v1/login/name') { people.rename(phone, (await readBody(req, 4096)).name); return send(res, 200, { me: people.look(phone) }); }
  if (at === 'POST /v1/login/leave') {
    const everywhere = (await readBody(req, 4096)).everywhere === true, inside = people.look(phone);
    people.leave(phone, { everywhere });
    if (everywhere && inside) await objectSync.renewAll(installId);
    return send(res, 200, { me: null });
  }
  return send(res, 404, { error: 'Не найдено' });
}

/** Для тестов. */
export function reset() { codes.clear(); for (const one of [resent, perNumber, perMail, perPhone, perPlace, perPlaceGenuine, strangers]) one.reset(); sms.reset(); mail.reset(); dexatel.reset(); partners.reset(); }
