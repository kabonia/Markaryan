// Dexatel: код письмом, СМС, в WhatsApp и в Telegram — один сервис, один ключ, один баланс.
//   DEXATEL_KEY — ключ (кабинет → APIs → API Keys); DEXATEL_SENDER — имя отправителя СМС из раздела Senders;
//   DEXATEL_MAIL_SENDER — имя отправителя писем оттуда же (без него — то же, что у СМС). Письма уходят с общего адреса сервиса по его
//   образцу: имя, код и срок. Код везде наш: сервис его только доставляет, проверяет его login.js.
//   DEXATEL_TELEGRAM=1 — код в Telegram: отправитель не нужен, пишет «Verification Codes», за недоставленное не берут;
//   DEXATEL_WHATSAPP_SENDER — имя отправителя WhatsApp из Senders (у сервиса — плата за месяц). Текст сообщения там утверждает WhatsApp:
//   находим утверждённый сами, а нет его — подаём на проверку; одобрят — кнопка в приложении появится сама.
import { request } from './util.js';
import { limiter } from './guard.js';

const value = (name) => String(process.env[name] || '').trim();
const sender = () => value('DEXATEL_SENDER');
const mailSender = () => value('DEXATEL_MAIL_SENDER') || sender();
export const smsReady = () => Boolean(value('DEXATEL_KEY') && sender());
export const mailReady = () => Boolean(value('DEXATEL_KEY') && mailSender());

/** Частые причины отказа — понятно для журнала: по нему настраивают вход (deploy/login-setup.sh). Остальное — номером ошибки. */
const WHY = { 1503: 'не указан отправитель', 1504: 'неверное имя отправителя', 1505: 'такого отправителя нет в кабинете', 1595: 'неверное имя отправителя', 1620: 'не указан отправитель',
  1625: 'отправитель заблокирован', 1524: 'аккаунт ещё не включён', 1525: 'пробные сообщения закончились', 1531: 'страна закрыта в кабинете', 1588: 'предел сообщений в эту страну',
  1589: 'аккаунт готовится, повторите через минуту', 1590: 'предел сообщений на этот номер' };

const base = () => (value('DEXATEL_BASE') || 'https://api.dexatel.com').replace(/\/$/, '');

/** { ok, status, why }: из ответа берём только номер ошибки — в тексте бывает номер или почта человека. */
async function send(path, data) {
  try {
    const response = await request(`${base()}${path}`, {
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

// ---------- WhatsApp и Telegram ----------

export const telegramReady = () => Boolean(value('DEXATEL_KEY') && value('DEXATEL_TELEGRAM') === '1');
const whatsappSender = () => (value('DEXATEL_KEY') ? value('DEXATEL_WHATSAPP_SENDER') : '');
/** Утверждённый WhatsApp текст: { sender, id }. */
let template = null, looked = 0, looking = null;
export const whatsappReady = () => Boolean(whatsappSender() && template?.sender === whatsappSender());

const list = async (path) => {
  const response = await request(`${base()}${path}`, { headers: { 'X-Dexatel-Key': value('DEXATEL_KEY') } }, 15_000);
  if (!response.ok) throw new Error(`ответ ${response.status}`);
  return (await response.json())?.data || [];
};
const LOOK_MS = 10 * 60_000;
/** Найти утверждённый текст или подать его на проверку. Не чаще раза в десять минут; `now` — для тестов. */
export function look(now = Date.now()) {
  if (!whatsappSender() || whatsappReady() || looking || (looked && now - looked < LOOK_MS)) return looking;
  looked = now;
  looking = (async () => {
    const name = whatsappSender();
    const own = (await list('/v1/senders?page_size=100')).find((s) => String(s.channel).toUpperCase() === 'WHATSAPP' && s.name === name);
    if (!own) { console.warn('[whatsapp] такого отправителя нет в кабинете'); return; }
    if (String(own.status).toLowerCase() !== 'available') { console.warn('[whatsapp] отправитель ещё на проверке'); return; }
    const texts = (await list('/v1/templates?page_size=100')).filter((t) => String(t.channel).toUpperCase() === 'WHATSAPP' && String(t.text).includes('{code}'));
    const ready = texts.find((t) => t.status === 'COMPLETED');
    if (ready) { template = { sender: name, id: ready.id }; console.log('[whatsapp] подключён'); return; }
    if (texts.length) { console.warn('[whatsapp] текст сообщения ещё на проверке'); return; }
    const { ok, status, why } = await send('/v1/templates', { name: 'login_code', channel: 'WHATSAPP', type: 'text', wa_category: 'AUTHENTICATION', wa_sender_code: own.code,
      text: '{code} is your verification code', button_type: 'copy_code', button_text: 'Copy' });
    console.warn(ok ? '[whatsapp] текст сообщения отправлен на проверку' : `[whatsapp] текст сообщения не принят (${status || 'нет связи'}${why ? `, ${why}` : ''})`);
  })().catch((error) => console.warn('[whatsapp] не проверить:', error.message)).finally(() => { looking = null; });
  return looking;
}

/** Предел в сутки на всех — как у СМС (sms.js). */
const daily = limiter({ max: () => Number(process.env.MESSENGER_PER_DAY || 500), ms: 86_400_000 });
/** Код в мессенджер: `via` — whatsapp или telegram. */
export async function messenger(via, phone, code) {
  if (!daily.take('all')) return { ok: false, status: 0, why: 'предел сообщений за сутки (MESSENGER_PER_DAY)' };
  return send('/v1/verifications', via === 'whatsapp' ? { channel: 'WHATSAPP', sender: whatsappSender(), phone, template: template?.id, code } : { channel: 'TELEGRAM', phone, code, ttl_in_seconds: 300 });
}
/** Для тестов. */
export const reset = () => { template = null; looked = 0; daily.reset(); };
