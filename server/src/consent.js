// Согласия в приложении (например, на отправку данных ИИ): пока только счётчик — сколько установок за день согласились
// или отказались, по виду и версии текста. Номера установок не хранятся: только хэш на один день, чтобы не считать дважды.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

const KEEP_DAYS = 400;
let state = null;
const file = () => path.join(config.dataDir, 'consent.json');
function load() {
  if (state) return state;
  try { state = JSON.parse(fs.readFileSync(file(), 'utf8')); } catch { state = {}; }
  state.days ||= {}; state.seen ||= { day: '', ids: {} };
  return state;
}
function save() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(`${file()}.tmp`, JSON.stringify(state));
  fs.renameSync(`${file()}.tmp`, file());
}
/** For tests. */
export function reset() { state = { days: {}, seen: { day: '', ids: {} } }; }

export function record(installId, body, now = new Date()) {
  const kind = String(body?.kind ?? 'ai').trim();
  if (!/^[a-z][a-z0-9_-]{0,31}$/.test(kind)) throw new ApiError(400, 'Неизвестный вид согласия.');
  const version = Number.isInteger(body?.version) && body.version >= 0 && body.version < 10_000 ? body.version : 0;
  // Приложение шлёт {version, granted, at}; accepted — то же самое (первая версия счётчика).
  const accepted = typeof body?.granted === 'boolean' ? body.granted : body?.accepted;
  if (typeof accepted !== 'boolean') throw new ApiError(400, 'Нет ответа: granted.');
  const s = load();
  const day = now.toISOString().slice(0, 10);
  if (s.seen.day !== day) s.seen = { day, ids: {} };
  const salt = `${day}:${process.env.CONSENT_SALT || config.dataDir}`;
  const id = crypto.createHash('sha256').update(`${salt}:${installId}:${kind}:${version}:${accepted}`).digest('hex').slice(0, 20);
  if (!s.seen.ids[id]) {
    s.seen.ids[id] = 1;
    const key = `${kind}:v${version}:${accepted ? 'yes' : 'no'}`;
    const counts = (s.days[day] ||= {});
    counts[key] = (counts[key] || 0) + 1;
    for (const old of Object.keys(s.days)) if (Date.parse(day) - Date.parse(old) > KEEP_DAYS * 86_400_000) delete s.days[old];
    save();
  }
  return { ok: true };
}

export function stats() { return load().days; }
