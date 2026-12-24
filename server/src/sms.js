// Код на номер телефона. Поставщик подключается настройками, без правок кода:
//   SMS_PROVIDER=none — поставщика нет: коды не отправляются, заявки мастеров подтверждает менеджер звонком, входа по номеру нет;
//   SMS_PROVIDER=log  — код пишется в журнал сервера (только для проверки);
//   SMS_PROVIDER=http — запрос к поставщику SMS. SMS_URL — адрес, в нём {phone} (79001234567), {code} и {text} (готовая фраза);
//     SMS_BODY — тело с теми же вставками (тогда запрос POST), SMS_CONTENT_TYPE — его вид (по умолчанию форма),
//     SMS_AUTH — заголовок Authorization, SMS_HEADER — любой другой («X-Api-Key: ключ»), SMS_OK — слово, которое есть в удачном ответе (без него хватает кода 200).
import { ApiError } from './util.js';
import { limiter } from './guard.js';
import { post } from './outbox.js';

export const provider = () => {
  const name = String(process.env.SMS_PROVIDER || 'none').trim().toLowerCase();
  return name === 'log' || (name === 'http' && process.env.SMS_URL) ? name : 'none';
};
export const available = () => provider() !== 'none';

/** SMS стоят денег: не больше SMS_PER_DAY (200) в сутки на всех. */
const daily = limiter({ max: () => Number(process.env.SMS_PER_DAY || 200), ms: 86_400_000 });
const failed = () => new ApiError(503, 'Код сейчас не отправляется. Попробуйте позже.', { retryable: true });
/** Телефон узнаёт код в сообщении и подставляет его сам: слово «код» и цифры — рядом. */
const TEXT = { ru: (code) => `Код СтройПлан 3D: ${code}`, en: (code) => `BuildPlan 3D code: ${code}`, es: (code) => `Código BuildPlan 3D: ${code}`, zh: (code) => `BuildPlan 3D 验证码：${code}` };

export async function sendCode(phone, code, lang = 'ru') {
  if (provider() === 'log') { console.log(`[sms] код для +${phone}: ${code}`); return; }
  if (provider() !== 'http') throw new ApiError(503, 'Подтверждение по SMS пока не подключено.');
  if (!daily.take('all')) { console.warn('[sms] предел сообщений за сутки (SMS_PER_DAY)'); throw failed(); }
  const { ok, status } = await post('SMS', { phone, code, text: (TEXT[lang] || TEXT.en)(code) });
  if (ok) return;
  console.warn(`[sms] поставщик не принял сообщение (${status || 'нет связи'})`);
  throw failed();
}
/** Для тестов. */
export const reset = () => daily.reset();
