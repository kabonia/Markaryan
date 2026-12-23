// Дождаться долгого задания одним запросом. Смета и макет дома считаются до 15 минут, а новый запрос из свёрнутого приложения
// iOS откладывает — поэтому приложение спрашивает один раз и ждёт до конца. Код 200 и заголовки уходят сразу, раз в 50 секунд
// — пробел: молчащую связь закрыл бы прокси. В конце — обычный JSON; ошибка — полем в нём (`httpStatus` — какой был бы код).
import { ApiError, errorBody } from './util.js';
import { jsonText } from './guard.js';

export const TO_THE_END_MS = 15 * 60_000;
const PING_MS = () => Number(process.env.WAIT_PING_MS || 50_000);
const PER_INSTALL = 4, TOTAL = 2_000;
const open = new Map(); // установка → сколько её запросов сейчас ждут
let total = 0;

/** `wait(ms, signal)` — само ожидание; связь оборвалась — `signal` его прекращает. */
export async function toTheEnd(res, installId, wait) {
  const mine = open.get(installId) || 0;
  if (mine >= PER_INSTALL || total >= TOTAL) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy', retryable: true });
  open.set(installId, mine + 1); total += 1;
  const gone = new AbortController();
  res.once('close', () => gone.abort());
  res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Accel-Buffering': 'no' });
  res.write(' ');
  const ping = setInterval(() => res.write(' '), PING_MS());
  let body;
  try { body = await wait(TO_THE_END_MS, gone.signal); } catch (error) {
    if (!(error instanceof ApiError)) console.error(error);
    body = { ...errorBody(error), httpStatus: error.status || 500 };
  } finally {
    clearInterval(ping);
    total -= 1;
    if (open.get(installId) > 1) open.set(installId, open.get(installId) - 1); else open.delete(installId);
  }
  if (!gone.signal.aborted) res.end(jsonText(body));
}
export const waitingNow = () => total;

/** Кто ждёт конца заданий: `wait` — до `ring` этого задания, срока или обрыва связи. */
export function bell() {
  const waiting = new Map();
  return {
    wait: (id, ms, signal) => new Promise((resolve) => {
      const list = waiting.get(id) ?? new Set();
      const done = () => {
        clearTimeout(timer);
        signal?.removeEventListener('abort', done);
        list.delete(done);
        if (!list.size) waiting.delete(id);
        resolve();
      };
      const timer = setTimeout(done, ms);
      waiting.set(id, list.add(done));
      signal?.addEventListener('abort', done);
      if (signal?.aborted) done();
    }),
    ring(id) { for (const done of [...waiting.get(id) || []]) done(); },
    size: () => waiting.size,
  };
}
