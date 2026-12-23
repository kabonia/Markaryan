// Согласия в приложении (например, на отправку данных ИИ): пока только счётчик — сколько установок за день согласились
// или отказались, по виду и версии текста. Номера установок не хранятся нигде: чтобы не считать дважды, сервер помнит
// только в памяти хэши сегодняшних ответов с солью, случайной на этот день (её нет на диске — хэш не сверить с номером).
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

const KEEP_DAYS = 400;
let state = null;
// Кто уже ответил сегодня — только в памяти. Перезапуск сервера посреди дня может посчитать ответ ещё раз: это счётчик,
// а не учёт людей.
let seen = { day: '', salt: null, ids: new Set() };
const file = () => path.join(config.dataDir, 'consent.json');
function load() {
  if (state) return state;
  let saved = {};
  try { saved = JSON.parse(fs.readFileSync(file(), 'utf8')); } catch { /* первый запуск */ }
  // Только счётчики по дням: хэши ответов (их хранила прежняя версия) на диск больше не попадают.
  state = { days: saved && typeof saved.days === 'object' && saved.days ? saved.days : {} };
  return state;
}
function save() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(`${file()}.tmp`, JSON.stringify({ days: state.days }));
  fs.renameSync(`${file()}.tmp`, file());
}
/** For tests. */
export function reset() { state = { days: {} }; seen = { day: '', salt: null, ids: new Set() }; }

export function record(installId, body, now = new Date()) {
  const kind = String(body?.kind ?? 'ai').trim();
  if (!/^[a-z][a-z0-9_-]{0,31}$/.test(kind)) throw new ApiError(400, 'Неизвестный вид согласия.');
  const version = Number.isInteger(body?.version) && body.version >= 0 && body.version < 10_000 ? body.version : 0;
  // Приложение шлёт {version, granted, at}; accepted — то же самое (первая версия счётчика).
  const accepted = typeof body?.granted === 'boolean' ? body.granted : body?.accepted;
  if (typeof accepted !== 'boolean') throw new ApiError(400, 'Нет ответа: granted.');
  const s = load();
  const day = now.toISOString().slice(0, 10);
  if (seen.day !== day) seen = { day, salt: crypto.randomBytes(16).toString('hex'), ids: new Set() };
  const id = crypto.createHash('sha256').update(`${seen.salt}:${installId}:${kind}:${version}:${accepted}`).digest('hex').slice(0, 20);
  if (!seen.ids.has(id)) {
    seen.ids.add(id);
    const key = `${kind}:v${version}:${accepted ? 'yes' : 'no'}`;
    const counts = (s.days[day] ||= {});
    if (!Object.hasOwn(counts, key) && Object.keys(counts).length >= 40) return { ok: true }; // столько видов и версий сразу не бывает
    counts[key] = (counts[key] || 0) + 1;
    for (const old of Object.keys(s.days)) if (Date.parse(day) - Date.parse(old) > KEEP_DAYS * 86_400_000) delete s.days[old];
    save();
  }
  return { ok: true };
}

export function stats() { return load().days; }
