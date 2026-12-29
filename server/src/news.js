// «Что нового» одним запросом — для фонового обновления приложения: iOS даёт на него секунды. Только эта установка: ответы
// поддержки, цены и ответы мастеров, открытые и подписанные предложения, готовые и неудачные сметы, макеты дома, файлы IFC и STEP, 3D предметов, ролики. Коротко: вид, номер,
// название, время — остальное приложение спросит у самого раздела. Новый раздел — строкой в SOURCES.
import { ApiError } from './util.js';
import { limiter } from './guard.js';
import * as support from './support.js';
import * as tenders from './tenders.js';
import * as crew from './crew.js';
import * as smeta from './smeta.js';
import * as houseScans from './house-scans.js';
import * as cad from './cad.js';
import * as photo3d from './photo3d.js';
import * as media from './media.js';
import * as proposals from './proposals.js';

/** Каждый: (установка, время) → что появилось позже этого времени, [{ kind, id, title, at, … }]. */
const SOURCES = [support.news, tenders.news, crew.news, smeta.news, houseScans.news, cad.news, photo3d.news, media.news, proposals.news];
const KEEP_MS = 30 * 86_400_000, MAX_ITEMS = 50;
const asks = limiter({ max: 60, ms: 10 * 60_000 });

/**
 * Что появилось после метки `mark` (её вернул прошлый ответ), старые — первыми, не больше 50 последних. Ничего не отмечается
 * на сервере: тот же запрос — тот же ответ. Без метки — точка отсчёта «с этого дня», а не всё прошлое разом.
 */
export function since(installId, mark, now = Date.now()) {
  if (!asks.take(installId, now)) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy', retryable: true });
  const from = Math.min(Date.parse(mark ?? ''), now);
  if (!(from > 0)) return { mark: new Date(now).toISOString(), items: [] };
  const time = Math.max(from, now - KEEP_MS);
  const items = SOURCES.flatMap((news) => news(installId, time)).sort((a, b) => a.at.localeCompare(b.at)).slice(-MAX_ITEMS);
  return { mark: items.at(-1)?.at ?? new Date(from).toISOString(), items };
}
