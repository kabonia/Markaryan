// Выработка солнечных панелей по скатам дома: PVGIS (Объединённый исследовательский центр ЕС, бесплатно, без ключа).
// Запрос: широта, долгота, скаты [{tilt, azimuth}] (азимут: 0 — север, 180 — юг). Ответ: кВт·ч в год и по месяцам
// на 1 кВт панелей для каждого ската. Кеш — по округлённым параметрам (1 км, 5° уклона, 10° азимута), в памяти и на диске.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError, request } from './util.js';
import { writeWhole } from './files.js';
import { limiter } from './guard.js';

const cache = new Map();
const recent = limiter({ max: 40, ms: 3_600_000 });
const KEEP = 5_000; // столько точек помним
const file = () => path.join(config.dataDir, 'solar-cache.json');
let loaded = false;

function load() {
  if (loaded) return;
  loaded = true;
  try { for (const [k, v] of Object.entries(JSON.parse(fs.readFileSync(file(), 'utf8')))) cache.set(k, v); } catch { /* нет кеша */ }
}
function persist() {
  try {
    fs.mkdirSync(config.dataDir, { recursive: true });
    writeWhole(file(), Object.fromEntries(cache));
  } catch { /* не критично */ }
}

async function pvgis(lat, lon, tilt, azimuth) {
  const key = `${lat.toFixed(2)},${lon.toFixed(2)},${tilt},${azimuth}`;
  if (cache.has(key)) return cache.get(key);
  // PVGIS: aspect 0 — юг, 90 — запад, −90 — восток.
  const aspect = ((azimuth - 180 + 540) % 360) - 180;
  const url = `https://re.jrc.ec.europa.eu/api/v5_3/PVcalc?lat=${lat}&lon=${lon}&peakpower=1&loss=14&angle=${tilt}&aspect=${aspect}&outputformat=json`;
  const response = await request(url, {}, 25_000);
  if (!response.ok) throw new ApiError(502, 'Сервис солнечных данных не ответил — показана оценка.');
  const json = await response.json();
  const fixed = json?.outputs?.totals?.fixed;
  const monthly = (json?.outputs?.monthly?.fixed || []).map((m) => Math.round(m.E_m * 10) / 10);
  if (!fixed || !Number.isFinite(fixed.E_y)) throw new ApiError(502, 'Нет солнечных данных для этой точки.');
  const value = { kwhPerKWp: Math.round(fixed.E_y), monthly, source: json?.inputs?.meteo_data?.radiation_db || 'PVGIS' };
  cache.set(key, value);
  while (cache.size > KEEP) cache.delete(cache.keys().next().value);
  persist();
  return value;
}

export async function solar(body, ip) {
  load();
  if (!recent.take(ip)) throw new ApiError(429, 'Слишком много расчётов — попробуйте через час.');
  const lat = Number(body?.lat), lon = Number(body?.lon);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 70 || Math.abs(lon) > 180) throw new ApiError(400, 'Нет координат дома.');
  const rLat = Math.round(lat * 100) / 100, rLon = Math.round(lon * 100) / 100;
  const facets = (Array.isArray(body?.facets) ? body.facets : []).slice(0, 12).map((f) => ({
    tilt: Math.max(0, Math.min(90, Math.round(Number(f?.tilt) / 5) * 5 || 0)),
    azimuth: ((Math.round(Number(f?.azimuth) / 10) * 10) % 360 + 360) % 360,
  }));
  if (!facets.length) throw new ApiError(400, 'Нет скатов.');
  const results = [];
  for (const f of facets) results.push({ ...f, ...(await pvgis(rLat, rLon, f.tilt, f.azimuth)) });
  return { lat: rLat, lon: rLon, facets: results };
}
