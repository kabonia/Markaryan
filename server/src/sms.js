// Код на номер телефона. Поставщик подключается настройками, без правок кода:
//   SMS_PROVIDER=none — поставщика нет: коды не отправляются, заявки мастеров подтверждает менеджер звонком, входа по номеру нет;
//   SMS_PROVIDER=log  — код пишется в журнал сервера (только для проверки);
//   SMS_PROVIDER=dexatel — dexatel.com, тот же ключ, что у писем: DEXATEL_KEY и DEXATEL_SENDER (dexatel.js);
//   SMS_PROVIDER=bulkgate — bulkgate.com, больше двухсот стран: BULKGATE_ID и BULKGATE_TOKEN — номер и ключ приложения из его кабинета,
//     BULKGATE_SENDER — своё имя отправителя, если оно там зарегистрировано (без него — номер сервиса);
//   SMS_PROVIDER=http — запрос к другому поставщику SMS. SMS_URL — адрес, в нём {phone} (79001234567), {code} и {text} (готовая фраза);
//     SMS_BODY — тело с теми же вставками (тогда запрос POST), SMS_CONTENT_TYPE — его вид (по умолчанию форма),
//     SMS_AUTH — заголовок Authorization, SMS_HEADER — любой другой («X-Api-Key: ключ»), SMS_OK — слово, которое есть в удачном ответе (без него хватает кода 200).
import { ApiError, request } from './util.js';
import { limiter } from './guard.js';
import { post } from './outbox.js';
import { APP } from './page-kit.js';
import * as dexatel from './dexatel.js';

export const provider = () => {
  const name = String(process.env.SMS_PROVIDER || 'none').trim().toLowerCase();
  const ready = { log: true, http: Boolean(process.env.SMS_URL), bulkgate: Boolean(process.env.BULKGATE_ID && process.env.BULKGATE_TOKEN), dexatel: dexatel.smsReady() };
  return ready[name] ? name : 'none';
};
export const available = () => provider() !== 'none';

/** SMS стоят денег: не больше SMS_PER_DAY (200) в сутки на всех. */
const daily = limiter({ max: () => Number(process.env.SMS_PER_DAY || 200), ms: 86_400_000 });
const failed = () => new ApiError(503, 'Код сейчас не отправляется. Попробуйте позже.', { retryable: true });
/** Телефон узнаёт код в сообщении и подставляет его сам: слово «код» и цифры — рядом. */
const TEXT = { ru: (code) => `Код ${APP.ru}: ${code}`, en: (code) => `${APP.en} code: ${code}`, es: (code) => `Código ${APP.es}: ${code}`, zh: (code) => `${APP.zh} 验证码：${code}` };

/** Одно сообщение через BulkGate. Не латиница — `unicode`, иначе вместо русских букв придут вопросительные знаки. */
async function bulkgate(number, text) {
  const name = String(process.env.BULKGATE_SENDER || '').trim();
  try {
    const response = await request(`${(process.env.BULKGATE_BASE || 'https://portal.bulkgate.com').replace(/\/$/, '')}/api/1.0/simple/transactional`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ application_id: process.env.BULKGATE_ID, application_token: process.env.BULKGATE_TOKEN, number, text, unicode: /[^\u0000-\u007f]/.test(text),
        ...(name ? { sender_id: 'gText', sender_id_value: name } : { sender_id: 'gSystem' }) }),
    }, 15_000);
    const answer = await response.json().catch(() => null);
    return { ok: response.ok && !answer?.error, status: response.status };
  } catch { return { ok: false, status: 0 }; }
}

export async function sendCode(phone, code, lang = 'ru') {
  if (provider() === 'log') { console.log(`[sms] код для +${phone}: ${code}`); return; }
  if (provider() === 'none') throw new ApiError(503, 'Подтверждение по SMS пока не подключено.');
  if (!daily.take('all')) { console.warn('[sms] предел сообщений за сутки (SMS_PER_DAY)'); throw failed(); }
  const text = (TEXT[lang] || TEXT.en)(code);
  const { ok, status, why } = provider() === 'dexatel' ? await dexatel.sms(phone, text) : provider() === 'bulkgate' ? await bulkgate(phone, text) : await post('SMS', { phone, code, text });
  if (ok) return;
  console.warn(`[sms] поставщик не принял сообщение (${status || 'нет связи'}${why ? `, ${why}` : ''})`);
  throw failed();
}
/** Для тестов. */
export const reset = () => daily.reset();
