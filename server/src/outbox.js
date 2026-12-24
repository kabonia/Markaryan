// Сообщение через поставщика, у которого есть адрес для запросов: сам запрос описан настройками, без правок кода (sms.js, mail.js).
import { request } from './util.js';

const setting = (prefix, name) => process.env[`${prefix}_${name}`];

/**
 * Запрос по настройкам `<prefix>_URL`, `_BODY`, `_CONTENT_TYPE`, `_AUTH` (заголовок Authorization), `_HEADER` (любой другой:
 * «X-Api-Key: ключ»), `_OK`. В адресе и теле `{имя}` заменяется на значение.
 * Возвращает { ok, status }: в журнал идёт только код ответа — в адресе бывает ключ, а в ответе — номер человека.
 */
export async function post(prefix, values) {
  const type = setting(prefix, 'CONTENT_TYPE') || 'application/x-www-form-urlencoded';
  const fill = (template, safe) => String(template).replace(/\{(\w+)\}/g, (whole, name) => (Object.hasOwn(values, name) ? safe(String(values[name])) : whole));
  const body = setting(prefix, 'BODY') ? fill(setting(prefix, 'BODY'), type.includes('json') ? (v) => JSON.stringify(v).slice(1, -1) : encodeURIComponent) : undefined;
  const auth = setting(prefix, 'AUTH'), word = setting(prefix, 'OK');
  const [, name, value] = /^\s*([\w-]+)\s*:\s*(.+?)\s*$/.exec(setting(prefix, 'HEADER') || '') || [];
  let status = 0, answer = '';
  try {
    const response = await request(fill(setting(prefix, 'URL'), encodeURIComponent), {
      method: body ? 'POST' : 'GET', body, headers: { ...(body ? { 'Content-Type': type } : {}), ...(auth ? { Authorization: auth } : {}), ...(name ? { [name]: value } : {}) },
    }, 15_000);
    status = response.status;
    answer = await response.text();
  } catch (error) { answer = error.message; }
  return { ok: status >= 200 && status < 300 && (!word || answer.includes(word)), status };
}
