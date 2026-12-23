// Подтверждение телефона кодом — для каталога «Проверено замерами» (152‑ФЗ: согласие даёт владелец номера, а не тот,
// кто вписал номер в форму). Код нужен только при включении, изменении (имя, компания) и удалении записи каталога;
// обычное предложение в тендере — без кода.
// Поставщик — sms.js (SMS_PROVIDER). Нет его — заявку мастера подтверждает менеджер звонком (tenders.js, applications).
// Лимиты: SMS_PER_NUMBER (3) отправки на номер и SMS_PER_IP (3) с адреса в сутки; 5 попыток ввода на код; код живёт 10 минут.
import crypto from 'node:crypto';
import { ApiError } from './util.js';
import * as sms from './sms.js';
import { TEXTS } from './tender-texts.js';

const DAY = 86_400_000;
const CODE_MS = 10 * 60_000;
const sentTo = new Map(); // номер или адрес → [время отправки]
const codes = new Map(); // id запроса → { phone, hash, at, tries, purpose }

const limit = (name, fallback) => Math.max(0, Math.floor(Number(process.env[name] ?? fallback) || 0));
/** Можно ли сейчас подтверждать номера кодом (есть поставщик). */
export const { available } = sms;

function within(key, max, now) {
  const recent = (sentTo.get(key) || []).filter((t) => now - t < DAY);
  sentTo.set(key, recent);
  if (sentTo.size > 50_000) sentTo.delete(sentTo.keys().next().value);
  return recent.length < max;
}
/** Отказ со словами страницы (tender-texts.js, errors) — она скажет их на своём языке. */
const refuse = (status, key) => Object.assign(new ApiError(status, TEXTS.ru.errors[key]), { page: { key, args: [] } });
const hash = (code) => crypto.createHash('sha256').update(`phone-code:${code}`).digest('hex');

/**
 * Отправить код на номер (цифры 7XXXXXXXXXX). Возвращает id запроса — его вместе с кодом присылают в confirm.
 * `purpose` — что подтверждаем (запись каталога); хранится до подтверждения.
 */
export async function send(phone, ip, purpose, now = Date.now()) {
  if (!available()) throw refuse(503, 'codeOff');
  if (!within(`n:${phone}`, limit('SMS_PER_NUMBER', 3), now) || (ip && !within(`ip:${ip}`, limit('SMS_PER_IP', 3), now))) {
    throw refuse(429, 'codeOften');
  }
  const code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
  const id = crypto.randomBytes(9).toString('base64url');
  try { await sms.sendCode(phone, code); } catch (error) { throw Object.assign(error, { page: { key: 'codeOff', args: [] } }); }
  sentTo.get(`n:${phone}`).push(now);
  if (ip) sentTo.get(`ip:${ip}`).push(now);
  codes.set(id, { phone, hash: hash(code), at: now, tries: 0, purpose });
  for (const [key, value] of codes) if (now - value.at > CODE_MS) codes.delete(key);
  return id;
}

/** Проверить код: верный — что подтверждали (`purpose`) и номер; иначе ошибка. Код одноразовый. */
export function confirm(id, code, now = Date.now()) {
  const entry = codes.get(String(id || ''));
  if (!entry || now - entry.at > CODE_MS) throw refuse(400, 'codeOld');
  entry.tries += 1;
  if (entry.tries > 5) { codes.delete(id); throw refuse(429, 'codeTries'); }
  if (hash(String(code || '').replace(/\D/g, '')) !== entry.hash) throw refuse(400, 'codeWrong');
  codes.delete(id);
  return { phone: entry.phone, purpose: entry.purpose };
}

/** Для тестов. */
export function reset() { sentTo.clear(); codes.clear(); sms.reset(); }
