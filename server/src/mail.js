// Письмо с кодом для входа. Поставщик подключается настройками, без правок кода:
//   MAIL_PROVIDER=none   — писем нет: входа по почте нет;
//   MAIL_PROVIDER=log    — код пишется в журнал сервера (только для проверки);
//   MAIL_PROVIDER=resend — resend.com: RESEND_API_KEY — ключ, MAIL_FROM — от кого («СтройПлан 3D <code@ваш-домен>»);
//   MAIL_PROVIDER=dexatel — dexatel.com, тот же ключ, что у СМС: DEXATEL_KEY и имя отправителя (dexatel.js), свой домен не нужен;
//   MAIL_PROVIDER=http   — другой поставщик: MAIL_URL, MAIL_BODY, MAIL_CONTENT_TYPE, MAIL_AUTH, MAIL_OK, вставки {to}, {from},
//     {code}, {subject}, {text}, {html} — как у SMS (sms.js).
import { ApiError, request } from './util.js';
import { limiter } from './guard.js';
import { post } from './outbox.js';
import { codeMail } from './login-texts.js';
import * as dexatel from './dexatel.js';

export const provider = () => {
  const name = String(process.env.MAIL_PROVIDER || 'none').trim().toLowerCase();
  const ready = { log: true, resend: Boolean(process.env.RESEND_API_KEY && process.env.MAIL_FROM), http: Boolean(process.env.MAIL_URL), dexatel: dexatel.mailReady() };
  return ready[name] ? name : 'none';
};
export const available = () => provider() !== 'none';

/** Бесплатно у Resend — сто писем в день: предел чуть ниже, чтобы он не выключил нас посреди дня. У Dexatel платное каждое письмо, дневного предела нет. */
const daily = limiter({ max: () => Number(process.env.MAIL_PER_DAY || (provider() === 'dexatel' ? 1000 : 95)), ms: 86_400_000 });
const failed = () => new ApiError(503, 'Письмо сейчас не отправляется. Попробуйте позже.', { retryable: true });

async function resend(to, letter) {
  const base = (process.env.RESEND_BASE || 'https://api.resend.com').replace(/\/$/, '');
  try {
    const response = await request(`${base}/emails`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${process.env.RESEND_API_KEY}` },
      body: JSON.stringify({ from: process.env.MAIL_FROM, to: [to], ...letter }),
    }, 15_000);
    await response.text();
    return { ok: response.ok, status: response.status };
  } catch { return { ok: false, status: 0 }; }
}

export async function sendCode(to, code, lang = 'ru') {
  if (provider() === 'log') { console.log(`[mail] код для ${to}: ${code}`); return; }
  if (provider() === 'none') throw new ApiError(503, 'Вход по почте пока не подключён.');
  if (!daily.take('all')) { console.warn('[mail] предел писем за сутки (MAIL_PER_DAY)'); throw failed(); }
  const letter = codeMail(code, lang);
  const { ok, status, why } = provider() === 'dexatel' ? await dexatel.mail(to, code) : provider() === 'resend' ? await resend(to, letter) : await post('MAIL', { to, from: process.env.MAIL_FROM || '', code, ...letter });
  if (ok) return;
  console.warn(`[mail] поставщик не принял письмо (${status || 'нет связи'}${why ? `, ${why}` : ''})`);
  throw failed();
}
/** Для тестов. */
export const reset = () => daily.reset();
