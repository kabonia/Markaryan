// «Дом снаружи», этап 1: приём пакета скана (zip: кадры, глубина, позиции камеры ARKit, manifest.json).
// Пакет идёт частями по 8 МБ (докачка после обрыва связи: приложение спрашивает, какие части уже есть).
// Сервер слабый — он только хранит пакет и отдаёт его GPU-обработчику; сам ничего тяжёлого не считает.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import * as aliases from './aliases.js';
import { ApiError } from './util.js';
import * as worker from './house-worker.js';
import * as billing from './billing.js';
import { surely, writeWhole } from './files.js';
import { bell } from './long-wait.js';
import { endings } from './endings.js';
import { needRoom, readAll } from './guard.js';

export const PART_BYTES = 8 * 1024 * 1024;
const MAX_SCAN_BYTES = Number(process.env.HOUSE_SCAN_MAX_MB || 600) * 1024 * 1024;
const MAX_TOTAL_BYTES = Number(process.env.HOUSE_SCANS_TOTAL_GB || 6) * 1024 ** 3;
const ID = /^[0-9a-f-]{36}$/;

const root = () => path.join(config.dataDir, 'house-scans');
const dir = (id) => path.join(root(), id);
const metaPath = (id) => path.join(dir(id), 'scan.json');

function load(id, installId) {
  if (!ID.test(id)) throw new ApiError(404, 'Скан не найден.');
  let meta;
  try { meta = JSON.parse(fs.readFileSync(metaPath(id), 'utf8')); } catch { throw new ApiError(404, 'Скан не найден.'); }
  meta.installId = aliases.resolve(meta.installId);
  if (meta.installId !== installId) throw new ApiError(404, 'Скан не найден.');
  return meta;
}
const finished = bell();
function save(meta) {
  writeWhole(metaPath(meta.id), JSON.stringify(meta, null, 1));
  ended.note(meta);
  if (meta.status === 'ready' || meta.status === 'failed') finished.ring(meta.id);
}
/** Готовые и неудачные макеты для «Что нового» (news.js). */
const ended = endings(root, listMeta, (meta) => (meta.status === 'ready' ? { kind: 'house', title: '', status: 'done', at: meta.readyAt || meta.createdAt }
  : meta.status === 'failed' ? { kind: 'house', title: '', status: 'failed', at: meta.finishedAt || meta.uploadedAt || meta.createdAt } : null));
export const news = ended.since;

function usedBytes() {
  let total = 0;
  try {
    for (const id of fs.readdirSync(root())) {
      try { for (const f of fs.readdirSync(dir(id))) total += fs.statSync(path.join(dir(id), f)).size; } catch { /* удалён */ }
    }
  } catch { /* папки ещё нет */ }
  return total;
}

const tryLoad = (id) => { try { const meta = JSON.parse(fs.readFileSync(metaPath(id), 'utf8')); return { ...meta, installId: aliases.resolve(meta.installId) }; } catch { return null; } };
worker.init({ load: tryLoad, save, dir });

const DAY = 86_400_000;

/**
 * Вернуть деньги за скан, который так и не обработали (брошенная загрузка, удалён до обработки, пакет не собрать):
 * один раз на скан, единица пакета — тоже.
 */
function refundScan(meta, why) {
  if (!meta?.installId || meta.refunded || meta.status === 'ready') return;
  if (meta.credits > 0 || meta.paid) billing.refund(meta.installId, 'houseScan', meta.credits || 0, { ref: meta.id, op: meta.op });
  meta.refunded = meta.credits || true;
  console.log(`[house] скан ${meta.id}: возврат (${why})`);
}
/** Скан, который ещё не загружен или ждёт очереди, — то, что можно отменить с возвратом. */
const cancellable = (meta) => meta.status === 'uploading' || meta.status === 'queued';
function listMeta() {
  try { return fs.readdirSync(root()).filter((id) => ID.test(id)).map(tryLoad).filter(Boolean); } catch { return []; }
}
/** Уборка: пакет скана (сотни МБ) — через 7 дней после готового макета; неудачные и брошенные — через 14 дней. */
export function cleanup(now = Date.now()) {
  let ids = [];
  try { ids = fs.readdirSync(root()).filter((id) => ID.test(id)); } catch { return; }
  for (const id of ids) {
    const meta = tryLoad(id);
    if (!meta) continue;
    const age = now - Date.parse(meta.readyAt || meta.uploadedAt || meta.createdAt);
    if (meta.status === 'ready' && age > 7 * DAY) fs.rmSync(path.join(dir(id), 'scan.zip'), { force: true });
    // Брошенная загрузка: через 3 дня — возврат и место освобождается (слот «в работе» тоже).
    if (meta.status === 'uploading' && age > 3 * DAY) { refundScan(meta, 'загрузка брошена'); fs.rmSync(dir(id), { recursive: true, force: true }); continue; }
    if (meta.status === 'failed' && age > 14 * DAY) { fs.rmSync(dir(id), { recursive: true, force: true }); ended.drop(id); }
  }
}

/** После перезапуска сервера — вернуть в очередь то, что ждало или обрабатывалось. */
export function resume() {
  if (!worker.enabled()) return;
  let ids = [];
  try { ids = fs.readdirSync(root()).filter((id) => ID.test(id)); } catch { return; }
  for (const id of ids) {
    const meta = tryLoad(id);
    if (meta && (meta.status === 'queued' || meta.status === 'processing')) {
      surely(`house-scans/${id}`, () => { if (meta.status === 'processing' && tryLoad(id)) save({ ...meta, status: 'queued' }); worker.enqueue(id); });
    }
  }
}

const view = (meta) => ({
  id: meta.id, status: meta.status, bytes: meta.bytes, parts: meta.parts, partBytes: PART_BYTES,
  received: meta.received, progress: meta.progress ?? null, message: meta.message ?? null, result: meta.result ?? null,
  createdAt: meta.createdAt, queuePosition: meta.status === 'queued' ? worker.position(meta.id) : null,
  hasModel: meta.status === 'ready' && fs.existsSync(path.join(dir(meta.id), 'result', 'house.obj')),
});

/** Новый скан: { bytes, sha256, manifest: {frames, device, lidar, …} } → id и размер части. */
/** Скан с тем же ключом приложения (повтор после обрыва связи): вернуть его, а не создавать и не оплачивать второй. */
export function findByKey(installId, key) {
  if (typeof key !== 'string' || !/^[A-Za-z0-9-]{8,64}$/.test(key)) return null;
  const found = listMeta().find((m) => m.installId === installId && m.clientKey === key && m.status !== 'failed');
  return found ? view(found) : null;
}

export function create(body, installId, { credits = 0, paid = credits > 0, op } = {}) {
  const bytes = Number(body?.bytes);
  if (!(bytes > 0) || bytes > MAX_SCAN_BYTES) throw new ApiError(400, `Скан слишком большой (больше ${Math.round(MAX_SCAN_BYTES / 1024 / 1024)} МБ).`);
  if (usedBytes() + bytes > MAX_TOTAL_BYTES) throw new ApiError(503, 'Хранилище сканов заполнено. Попробуйте позже.', { retryable: true });
  // Один пользователь не может занять всё хранилище: не больше 3 сканов в работе; бесплатных — не больше 10 в сутки
  // (оплаченные — без дневного лимита: место защищает общий предел хранилища выше).
  const mine = listMeta().filter((m) => m.installId === installId);
  const active = mine.filter((m) => ['uploading', 'queued', 'processing'].includes(m.status)).length;
  const today = mine.filter((m) => Date.now() - Date.parse(m.createdAt) < 86_400_000).length;
  if (active >= Number(process.env.HOUSE_SCAN_ACTIVE_MAX || 3)) throw new ApiError(429, 'Уже идут 3 скана — дождитесь, пока они обработаются.');
  if (!paid && today >= Number(process.env.HOUSE_SCAN_DAY_MAX || 10)) throw new ApiError(429, 'Не больше 10 сканов в сутки. Продолжите завтра.');
  const id = crypto.randomUUID();
  fs.mkdirSync(dir(id), { recursive: true });
  const manifest = body?.manifest && typeof body.manifest === 'object' ? body.manifest : {};
  const meta = {
    id, installId, status: 'uploading', bytes, parts: Math.ceil(bytes / PART_BYTES), received: [], credits, paid, op,
    clientKey: typeof body?.clientKey === 'string' && /^[A-Za-z0-9-]{8,64}$/.test(body.clientKey) ? body.clientKey : undefined,
    sha256: typeof body?.sha256 === 'string' ? body.sha256.slice(0, 64) : null,
    summary: { frames: Number(manifest.frames) || 0, device: String(manifest.device || '').slice(0, 60), lidar: Boolean(manifest.lidar), kind: String(manifest.kind || 'house').slice(0, 20) },
    createdAt: new Date().toISOString(),
  };
  save(meta);
  return view(meta);
}

/** Одна часть пакета (сырые байты). */
export async function putPart(req, id, index, installId) {
  const meta = load(id, installId);
  if (meta.status !== 'uploading') throw new ApiError(409, 'Скан уже загружен.');
  if (!(index >= 0 && index < meta.parts)) throw new ApiError(400, 'Неверный номер части.');
  const expected = index === meta.parts - 1 ? meta.bytes - PART_BYTES * (meta.parts - 1) : PART_BYTES;
  const data = await readAll(req, expected, 'Часть больше ожидаемой.');
  if (data.length !== expected) throw new ApiError(400, `Часть оборвалась: ${data.length} из ${expected} байт.`, { retryable: true });
  const file = path.join(dir(id), `part-${String(index).padStart(4, '0')}`);
  fs.writeFileSync(`${file}.tmp`, data);
  fs.renameSync(`${file}.tmp`, file);
  const fresh = load(id, installId);
  if (!fresh.received.includes(index)) fresh.received.push(index);
  fresh.received.sort((a, b) => a - b);
  save(fresh);
  return view(fresh);
}

/**
 * Все части на месте → собираем scan.zip, сверяем SHA-256 и ставим в очередь GPU. Сборка — асинхронно (до 600 МБ не
 * держат остальные запросы), во временный файл; части удаляются только после успешной сверки — сбой посреди сборки
 * не теряет загрузку. Пакет не сошёлся — части сбрасываются, и приложение отправляет их заново (без новой оплаты).
 */
const assembling = new Set();
export async function complete(id, installId) {
  const meta = load(id, installId);
  if (meta.status !== 'uploading') return view(meta);
  const missing = Array.from({ length: meta.parts }, (_, i) => i).filter((i) => !meta.received.includes(i));
  if (missing.length) throw new ApiError(409, `Не хватает частей: ${missing.slice(0, 10).join(', ')}.`, { retryable: true });
  if (assembling.has(id)) throw new ApiError(409, 'Скан уже собирается — подождите несколько секунд.', { retryable: true });
  needRoom(meta.bytes); // пакет собирается рядом с частями: на это время он на диске дважды
  assembling.add(id);
  const out = path.join(dir(id), 'scan.zip');
  const tmp = `${out}.tmp`;
  const hash = crypto.createHash('sha256');
  const parts = Array.from({ length: meta.parts }, (_, i) => path.join(dir(id), `part-${String(i).padStart(4, '0')}`));
  try {
    const handle = await fs.promises.open(tmp, 'w');
    try {
      for (const part of parts) {
        const data = await fs.promises.readFile(part);
        hash.update(data);
        await handle.write(data);
      }
    } finally { await handle.close(); }
    const digest = hash.digest('hex');
    if (meta.sha256 && meta.sha256 !== digest) {
      await fs.promises.rm(tmp, { force: true });
      for (const part of parts) await fs.promises.rm(part, { force: true });
      const fresh = load(id, installId);
      fresh.received = [];
      fresh.retries = (fresh.retries || 0) + 1;
      if (fresh.retries > 3) {
        fresh.status = 'failed';
        fresh.message = 'Пакет скана трижды повредился при загрузке. Кредиты возвращены — проверьте связь и снимите ещё раз.';
        refundScan(fresh, 'пакет не сошёлся');
        save(fresh);
        throw new ApiError(400, fresh.message);
      }
      fresh.message = 'Пакет повредился при загрузке — отправляем его ещё раз.';
      save(fresh);
      throw new ApiError(409, fresh.message, { retryable: true, code: 'reupload' });
    }
    await fs.promises.rename(tmp, out);
    for (const part of parts) await fs.promises.rm(part, { force: true });
  } finally {
    assembling.delete(id);
    await fs.promises.rm(tmp, { force: true }).catch(() => {});
  }
  const ready = load(id, installId);
  ready.status = 'queued';
  ready.message = worker.enabled() ? 'Скан в очереди на обработку — обычно 5–15 минут.' : 'Скан получен. Обработка подключается — макет появится, когда она заработает.';
  ready.uploadedAt = new Date().toISOString();
  save(ready);
  console.log(`[house] скан ${id}: ${(ready.bytes / 1024 / 1024).toFixed(1)} МБ, кадров ${ready.summary.frames}, LiDAR ${ready.summary.lidar}`);
  if (worker.enabled()) worker.enqueue(id);
  return view(ready);
}

export const status = (id, installId) => view(load(id, installId));

/** Дождаться макета (или неудачи) — не дольше `ms`: приложение спросит ещё раз. Удалили, пока ждали, — «не найден». */
export async function wait(id, installId, ms = 240_000, signal) {
  if (['queued', 'processing'].includes(load(id, installId).status)) await finished.wait(id, ms, signal);
  return status(id, installId);
}

/** Сканы этой установки приложения (новые сверху), без тяжёлых полей. */
export function list(installId) {
  let ids = [];
  try { ids = fs.readdirSync(root()).filter((id) => ID.test(id)); } catch { return { scans: [] }; }
  const scans = ids.map(tryLoad).filter((m) => m && m.installId === installId)
    .sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt)))
    .slice(0, 50).map(view);
  return { scans };
}

/** Путь к 3D-модели готового скана (OBJ) — для выдачи приложению. */
export function modelPath(id, installId) {
  const meta = load(id, installId);
  const file = path.join(dir(id), 'result', 'house.obj');
  if (meta.status !== 'ready' || !fs.existsSync(file)) throw new ApiError(404, 'Модель ещё не готова.');
  return file;
}

/** «Удалить данные» установки (erase.js): все её сканы с пакетами и моделями. */
export function forgetInstall(installId, { dry = false } = {}) {
  const mine = listMeta().filter((meta) => meta.installId === installId);
  for (const { id } of dry ? [] : mine) {
    worker.cancel(id);
    fs.rmSync(dir(id), { recursive: true, force: true });
    ended.drop(id); finished.ring(id);
  }
  return mine.length;
}

/** Удаление скана владельцем: пакет, результат, модель. Идущую обработку не трогаем — сначала пусть закончится. */
export function remove(id, installId) {
  const meta = load(id, installId);
  if (meta.status === 'processing' || assembling.has(id)) throw new ApiError(409, 'Скан сейчас обрабатывается — удалите его через пару минут.');
  // Удалили до обработки (передумали, загрузка не идёт) — деньги назад; из очереди — тоже.
  if (cancellable(meta)) { worker.dequeue?.(id); refundScan(meta, 'удалён до обработки'); }
  fs.rmSync(dir(id), { recursive: true, force: true });
  ended.drop(id); finished.ring(id);
  console.log(`[house] скан ${id} удалён владельцем`);
  return { id, deleted: true, refunded: Boolean(meta.refunded) };
}
