// Аварийный выключатель ИИ-функций: выключенная функция сразу отвечает 503 с code «feature_disabled» (ничего
// не списывается), а /v1/ai/capabilities сообщает приложению, что выключено. Какие кнопки прячутся — docs/deploy/2026-12.md.
// Где выключить: переменная AI_OFF (или AI_DISABLED) = chat,imageEdit,… или all; либо файл DATA_DIR/ai-off.json
// (или ai-switch.json) {"disabled": ["imageEdit"]} — файл перечитывается сам за несколько секунд, без перезапуска.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError } from './util.js';

/** photo3d — 3D предмета по фото, media — кино‑прогулка и ролик в 4K (видеокарта), cadExport — IFC, STEP и чертежи. */
export const FEATURES = ['chat', 'design', 'priceEstimate', 'assistant', 'tts', 'scanDetails', 'material', 'roof', 'imageEdit', 'image', 'smeta', 'houseScan', 'cadExport', 'photo3d', 'media'];

const ROUTES = {
  '/v1/ai/chat': 'chat', '/v1/ai/json': 'design', '/v1/ai/price-estimate': 'priceEstimate', '/v1/ai/assistant': 'assistant',
  '/v1/ai/tts': 'tts', '/v1/ai/scan-details': 'scanDetails', '/v1/ai/material-identify': 'material', '/v1/ai/house/roof': 'roof',
  '/v1/ai/image-edit': 'imageEdit', '/v1/ai/image': 'image',
};

const FILES = ['ai-off.json', 'ai-switch.json'];
const caches = new Map();

function fromFile(name, now) {
  const file = path.join(config.dataDir, name);
  const cache = caches.get(file) || { at: 0, mtime: -1, list: [] };
  caches.set(file, cache);
  if (now - cache.at < 3_000) return cache.list;
  cache.at = now;
  let mtime = -1;
  try { mtime = fs.statSync(file).mtimeMs; } catch { cache.mtime = -1; cache.list = []; return cache.list; }
  if (mtime !== cache.mtime) {
    cache.mtime = mtime;
    try {
      const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
      const list = Array.isArray(parsed) ? parsed : parsed?.disabled ?? parsed?.off;
      cache.list = Array.isArray(list) ? list.map(String) : [];
    } catch { cache.list = []; }
  }
  return cache.list;
}

/** Выключенные функции сейчас (переменная окружения + файл). */
export function disabled(now = Date.now()) {
  const env = `${process.env.AI_OFF || ''},${process.env.AI_DISABLED || ''}`.split(',').map((s) => s.trim()).filter(Boolean);
  return [...new Set([...env, ...FILES.flatMap((name) => fromFile(name, now))])].filter((f) => FEATURES.includes(f) || f === 'all');
}

export const off = (feature) => { const list = disabled(); return list.includes('all') || list.includes(feature); };

/** Для /v1/ai/capabilities: { chat: true, imageEdit: false, … }. Чертежи и навес — часть выгрузки в CAD. */
export const features = () => ({ ...Object.fromEntries(FEATURES.map((f) => [f, !off(f)])), ...(off('cadExport') ? { cadDrawing: false, cadTruss: false } : {}) });

/** Какая функция у запроса (null — не ИИ или не платная часть, например чтение готового результата). */
export function featureOf(method, pathname) {
  if (method !== 'POST') return null;
  if (ROUTES[pathname]) return ROUTES[pathname];
  if (/^\/v1\/ai\/smeta(?:\/[0-9a-f-]{36}\/start)?$/.test(pathname)) return 'smeta';
  if (pathname === '/v1/ai/house/scans') return 'houseScan';
  // Экспорт в IFC/STEP (FreeCAD на сервере, сессия «CAD»): платная задача — тот же выключатель.
  if (/^\/v1\/(?:ai\/)?cad(?:\/|$)/.test(pathname)) return 'cadExport';
  if (/^\/v1\/photo3d(?:\/[0-9a-f-]{36}\/start)?$/.test(pathname)) return 'photo3d';
  if (/^\/v1\/media(?:\/[0-9a-f-]{36}\/start)?$/.test(pathname)) return 'media';
  return null;
}

/** Отказ «функция сейчас не работает» — один вид у выключенной руками и у той, которой нечем работать (нет обработчика). */
export function unavailable(feature, message) {
  // `disabled` — чью кнопку приложению спрятать, не дожидаясь следующего ответа /v1/ai/capabilities.
  return Object.assign(new ApiError(503, message, { code: 'feature_disabled', retryable: true }), { disabled: feature });
}

/** Бросает 503 feature_disabled, если функция запроса выключена. */
export function guard(method, pathname) {
  const feature = featureOf(method, pathname);
  if (feature && off(feature)) throw unavailable(feature, 'Функция временно выключена — мы уже разбираемся. Кредиты не списаны.');
}
