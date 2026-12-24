// Dexatel: письмо и СМС с кодом — один сервис, один ключ, один баланс.
//   DEXATEL_KEY — ключ (кабинет → APIs → API Keys); DEXATEL_SENDER — имя отправителя СМС из раздела Senders;
//   DEXATEL_MAIL_SENDER — имя отправителя писем оттуда же (без него — то же, что у СМС). Письма уходят с общего адреса сервиса по его
//   образцу: имя, код и срок. Код везде наш: сервис его только доставляет, проверяет его login.js.
import { request } from './util.js';

const value = (name) => String(process.env[name] || '').trim();
const sender = () => value('DEXATEL_SENDER');
const mailSender = () => value('DEXATEL_MAIL_SENDER') || sender();
export const smsReady = () => Boolean(value('DEXATEL_KEY') && sender());
export const mailReady = () => Boolean(value('DEXATEL_KEY') && mailSender());

/** Частые причины отказа — понятно для журнала: по нему настраивают вход (deploy/login-setup.sh). Остальное — номером ошибки. */
const WHY = { 1503: 'не указан отправитель', 1504: 'неверное имя отправителя', 1505: 'такого отправителя нет в кабинете', 1595: 'неверное имя отправителя', 1620: 'не указан отправитель',
  1625: 'отправитель заблокирован', 1524: 'аккаунт ещё не включён', 1525: 'пробные сообщения закончились', 1531: 'страна закрыта в кабинете', 1588: 'предел сообщений в эту страну',
  1589: 'аккаунт готовится, повторите через минуту', 1590: 'предел сообщений на этот номер' };

/** { ok, status, why }: из ответа берём только номер ошибки — в тексте бывает номер или почта человека. */
async function send(path, data) {
  try {
    const response = await request(`${(value('DEXATEL_BASE') || 'https://api.dexatel.com').replace(/\/$/, '')}${path}`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Dexatel-Key': value('DEXATEL_KEY') }, body: JSON.stringify({ data }),
    }, 15_000);
    const answer = await response.text(), code = /"code"\s*:\s*"?(\d{4})\b/.exec(answer)?.[1];
    if (response.ok) return { ok: true, status: response.status };
    return { ok: false, status: response.status, why: response.status === 401 || response.status === 403 ? 'ключ не подошёл' : WHY[code] || (code ? `ошибка ${code}` : '') };
  } catch { return { ok: false, status: 0 }; }
}

export const sms = (phone, text) => send('/v1/messages', { channel: 'SMS', from: sender(), to: [phone], text });
/** Срок в письме — пять минут, дольше сервис не пишет; сам код у нас живёт десять. */
export const mail = (email, code) => send('/v1/verifications', { channel: 'EMAIL_OTP', email, sender: mailSender(), code, ttl_in_seconds: 300 });
