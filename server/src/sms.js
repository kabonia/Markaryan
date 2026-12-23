// Код на номер телефона. Поставщик подключается настройками, без правок кода:
//   SMS_PROVIDER=none — поставщика нет: коды не отправляются, заявки мастеров подтверждает менеджер звонком;
//   SMS_PROVIDER=log  — код пишется в журнал сервера (только для проверки);
//   SMS_PROVIDER=http — запрос к поставщику SMS. SMS_URL — адрес, в нём {phone} (79001234567), {code} и {text} (готовая фраза);
//     SMS_BODY — тело с теми же вставками (тогда запрос POST), SMS_CONTENT_TYPE — его вид (по умолчанию форма),
//     SMS_AUTH — заголовок Authorization, SMS_OK — слово, которое есть в удачном ответе (без него хватает кода 200).
import { ApiError, request } from './util.js';
import { limiter } from './guard.js';

export const provider = () => {
  const name = String(process.env.SMS_PROVIDER || 'none').trim().toLowerCase();
  return name === 'log' || (name === 'http' && process.env.SMS_URL) ? name : 'none';
};
export const available = () => provider() !== 'none';

/** SMS стоят денег: не больше SMS_PER_DAY (200) в сутки на всех. */
const daily = limiter({ max: () => Number(process.env.SMS_PER_DAY || 200), ms: 86_400_000 });
const failed = () => new ApiError(503, 'Код сейчас не отправляется. Попробуйте позже.', { retryable: true });

export async function sendCode(phone, code) {
  if (provider() === 'log') { console.log(`[sms] код для +${phone}: ${code}`); return; }
  if (provider() !== 'http') throw new ApiError(503, 'Подтверждение по SMS пока не подключено.');
  if (!daily.take('all')) { console.warn('[sms] предел сообщений за сутки (SMS_PER_DAY)'); throw failed(); }
  const values = { phone, code, text: `Код СтройПлан 3D: ${code}` };
  const type = process.env.SMS_CONTENT_TYPE || 'application/x-www-form-urlencoded';
  const fill = (template, safe) => String(template).replace(/\{(phone|code|text)\}/g, (_, name) => safe(values[name]));
  const body = process.env.SMS_BODY ? fill(process.env.SMS_BODY, type.includes('json') ? (v) => JSON.stringify(v).slice(1, -1) : encodeURIComponent) : undefined;
  let status = 0, answer = '';
  try {
    const response = await request(fill(process.env.SMS_URL, encodeURIComponent), {
      method: body ? 'POST' : 'GET', body, headers: { ...(body ? { 'Content-Type': type } : {}), ...(process.env.SMS_AUTH ? { Authorization: process.env.SMS_AUTH } : {}) },
    }, 15_000);
    status = response.status;
    answer = await response.text();
  } catch (error) { answer = error.message; }
  if (status >= 200 && status < 300 && (!process.env.SMS_OK || answer.includes(process.env.SMS_OK))) return;
  // В журнал — только код ответа: в адресе запроса ключ, в ответе бывает номер.
  console.warn(`[sms] поставщик не принял сообщение (${status || 'нет связи'})`);
  throw failed();
}
/** Для тестов. */
export const reset = () => daily.reset();
