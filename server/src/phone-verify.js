// Подтверждение телефона кодом — для каталога «Проверено замерами» (152‑ФЗ: согласие даёт владелец номера, а не тот,
// кто вписал номер в форму). Код нужен только при включении, изменении (имя, компания) и удалении записи каталога;
// обычное предложение в тендере — без кода.
// Поставщик: SMS_PROVIDER (none — по умолчанию: кодов нет, запись ждёт; log — код в журнал сервера, для проверки).
// Лимиты: SMS_PER_NUMBER (3) отправки на номер и SMS_PER_IP (3) с адреса в сутки; 5 попыток ввода на код; код живёт 10 минут.
import crypto from 'node:crypto';
import { ApiError } from './util.js';

const DAY = 86_400_000;
const CODE_MS = 10 * 60_000;
const sentTo = new Map(); // номер или адрес → [время отправки]
const codes = new Map(); // id запроса → { phone, hash, at, tries, purpose }

const limit = (name, fallback) => Math.max(0, Math.floor(Number(process.env[name] ?? fallback) || 0));
export const provider = () => String(process.env.SMS_PROVIDER || 'none').trim().toLowerCase();
/** Можно ли сейчас подтверждать номера (есть поставщик). */
export const available = () => provider() !== 'none';

function within(key, max, now) {
  const recent = (sentTo.get(key) || []).filter((t) => now - t < DAY);
  sentTo.set(key, recent);
  if (sentTo.size > 50_000) sentTo.delete(sentTo.keys().next().value);
  return recent.length < max;
}
const hash = (code) => crypto.createHash('sha256').update(`phone-code:${code}`).digest('hex');

async function deliver(phone, code) {
  const p = provider();
  if (p === 'log') { console.log(`[sms] код для +${phone}: ${code}`); return; }
  // Сюда — настоящий поставщик (выбор с финдиректором): SMS или звонок‑сброс с кодом в последних цифрах номера.
  throw new ApiError(503, 'Подтверждение по SMS пока не подключено.');
}

/**
 * Отправить код на номер (цифры 7XXXXXXXXXX). Возвращает id запроса — его вместе с кодом присылают в confirm.
 * `purpose` — что подтверждаем (запись каталога); хранится до подтверждения.
 */
export async function send(phone, ip, purpose, now = Date.now()) {
  if (!available()) throw new ApiError(503, 'Подтверждение номера пока недоступно — запись в каталог появится, когда оно заработает.');
  if (!within(`n:${phone}`, limit('SMS_PER_NUMBER', 3), now) || (ip && !within(`ip:${ip}`, limit('SMS_PER_IP', 3), now))) {
    throw new ApiError(429, 'Слишком много кодов за сутки — попробуйте завтра.');
  }
  const code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
  const id = crypto.randomBytes(9).toString('base64url');
  await deliver(phone, code);
  sentTo.get(`n:${phone}`).push(now);
  if (ip) sentTo.get(`ip:${ip}`).push(now);
  codes.set(id, { phone, hash: hash(code), at: now, tries: 0, purpose });
  for (const [key, value] of codes) if (now - value.at > CODE_MS) codes.delete(key);
  return id;
}

/** Проверить код: верный — что подтверждали (`purpose`) и номер; иначе ошибка. Код одноразовый. */
export function confirm(id, code, now = Date.now()) {
  const entry = codes.get(String(id || ''));
  if (!entry || now - entry.at > CODE_MS) throw new ApiError(400, 'Код устарел — запросите новый.');
  entry.tries += 1;
  if (entry.tries > 5) { codes.delete(id); throw new ApiError(429, 'Слишком много попыток — запросите новый код.'); }
  if (hash(String(code || '').replace(/\D/g, '')) !== entry.hash) throw new ApiError(400, 'Неверный код.');
  codes.delete(id);
  return { phone: entry.phone, purpose: entry.purpose };
}

/** Для тестов. */
export function reset() { sentTo.clear(); codes.clear(); }
