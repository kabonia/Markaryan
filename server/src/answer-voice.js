// Голос входит в вопрос. У каждого ответа Ники и помощника поддержки — бесплатного или за кредит — есть запас знаков на
// озвучку: из него звучат сам ответ, доклад о сделанном и переспрос. Фраза из запаса не тратит ни вопросы дня, ни
// кредиты. Фразы без вопроса (ролики‑подсказки, «Послушать» в настройках) — тоже бесплатно, в дневном лимите озвучки
// (limits.js, LIMIT_TTS); «Секунду…», «Готово.» и повтор уже озвученной — вне счёта (free-phrases.js). Запасы живут в
// памяти: после перезапуска сервера фраза просто идёт в дневной лимит.

/** Знаков на один ответ: ответ и доклад — до 700 каждый (tts.MAX_TEXT), остальное — переспрос и «готово». */
export const ANSWER_CHARS = Math.max(700, Number(process.env.ANSWER_VOICE_CHARS || 2_400) || 2_400);
/** Сколько после ответа его ещё озвучивают. */
const KEEP_MS = 10 * 60_000;
const rooms = new Map();

function fresh(installId, now) {
  const room = rooms.get(installId);
  if (room && room.until > now) return room;
  if (room) rooms.delete(installId);
  return null;
}

/** Ответ готов: запас на его голос. `paid` — за вопрос заплатили кредитом или пакетом. */
export function open(installId, { paid = false, now = Date.now() } = {}) {
  // Перебили и спросили ещё раз — недосказанное не копится без конца: не больше двух ответов.
  const room = fresh(installId, now) ?? { paid: 0, free: 0 };
  const from = paid ? 'paid' : 'free';
  room[from] = Math.min(2 * ANSWER_CHARS, room[from] + ANSWER_CHARS);
  room.until = now + KEEP_MS;
  rooms.set(installId, room);
  if (rooms.size > 20_000) for (const [id, r] of rooms) if (r.until <= now) rooms.delete(id);
}

/** Взять фразу из запаса ответа: {paid, chars} или null — запаса нет, это фраза без вопроса. */
export function take(installId, chars, { now = Date.now() } = {}) {
  const room = fresh(installId, now);
  const n = Math.max(1, Math.round(Number(chars) || 0));
  const from = room ? ['paid', 'free'].find((k) => room[k] >= n) : null;
  if (!from) return null;
  room[from] -= n;
  return { paid: from === 'paid', chars: n };
}

/** Фраза не озвучилась — вернуть её знаки. */
export function giveBack(installId, taken, { now = Date.now() } = {}) {
  const room = taken ? fresh(installId, now) : null;
  if (room) room[taken.paid ? 'paid' : 'free'] += taken.chars;
}

/** Установка удалила свои данные. */
export const forgetInstall = (installId) => rooms.delete(installId);

/** For tests. */
export const reset = () => rooms.clear();
