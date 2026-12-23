// Какие города просят, а цен там ещё нет: по этим спискам недельные сборы выбирают, куда идти. Счёт — людей, а не
// запросов: один адрес даёт городу один голос в сутки и не больше PLACE_CITIES разных городов. Городов — не больше `max`, редкие и давние уходят. Файл пишется в
// фоне, а не на каждый запрос.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { writeWhole } from './files.js';
import { limiter } from './guard.js';

const DAY = 86_400_000, PLACE_CITIES = 30;
const NAME = /^\p{L}[\p{L}\p{N} .,'’()‐-―-]*$/u;

/** `name` — файл в папке данных, `key` — как сравнивать названия, `digits` — до скольких знаков округлять координаты. */
export function cityDemand(name, { key, max = 3000, digits = 1 }) {
  const file = () => path.join(config.dataDir, name);
  const voted = limiter({ max: 1, ms: DAY }), cities = limiter({ max: PLACE_CITIES, ms: DAY });
  const round = (v) => Math.round(v * 10 ** digits) / 10 ** digits;
  let list = null, timer = null;
  const load = () => {
    if (!list) { try { list = JSON.parse(fs.readFileSync(file(), 'utf8')); } catch { list = {}; } }
    return list;
  };
  const flush = () => {
    if (timer) { clearTimeout(timer); timer = null; }
    if (!list) return;
    try { fs.mkdirSync(config.dataDir, { recursive: true }); writeWhole(file(), JSON.stringify(list, null, 1)); } catch (error) { console.error(`${name}:`, error.message); }
  };
  /** `place` — адрес, с которого просят (только в памяти); без него голос считается всегда. */
  function note(city, { lat, lon, region } = {}, place = '') {
    const title = String(city || '').trim().replace(/\s+/g, ' ').slice(0, 60);
    if (!NAME.test(title)) return;
    const k = key(title);
    if (!k) return;
    if (place && (voted.full(`${place}|${k}`) || !cities.take(place))) return;
    if (place) voted.add(`${place}|${k}`);
    const all = load();
    if (!Object.hasOwn(all, k) && Object.keys(all).length >= max) {
      const [weakest] = Object.entries(all).sort((a, b) => (a[1].count - b[1].count) || String(a[1].lastAt).localeCompare(String(b[1].lastAt)))[0] || [];
      if (weakest) delete all[weakest];
    }
    const item = Object.hasOwn(all, k) ? all[k] : { city: title, count: 0 };
    item.count += 1; item.lastAt = new Date().toISOString();
    if (region) item.region = String(region).slice(0, 80);
    if (Number.isFinite(lat) && Number.isFinite(lon) && Math.abs(lat) <= 90 && Math.abs(lon) <= 180) { item.lat = round(lat); item.lon = round(lon); }
    all[k] = item;
    timer ??= setTimeout(flush, 2000);
    timer.unref?.();
  }
  return { note, flush };
}
