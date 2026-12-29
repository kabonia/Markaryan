// Фото и видео на видеокарте: «Кино‑прогулка» (живое движение камеры по фотореалистичным кадрам, 4K)
// и «Улучшить до 4K» (нейросетевое увеличение картинок). Этот сервер слабый — он только принимает кадры,
// ставит задания в очередь, забирает готовые файлы и отдаёт их приложению. Файлы хранятся 48 часов.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import * as aliases from './aliases.js';
import { ApiError } from './util.js';
import { unavailable } from './ai-switch.js';
import * as gpu from './gpu.js';
import { namesIn, surely, writeWhole } from './files.js';
import { endings } from './endings.js';
import { record, billSplit, owner } from './costs.js';
import { creditsWorthUsd, release } from './billing.js';

const ID = /^[0-9a-f-]{36}$/;
const INSTALL = /^[0-9A-Za-z-]{8,64}$/;
export const MAX_FRAME_BYTES = 8_000_000;
const KEEP_HOURS = 48;
/** Что умеет видеокарта: сколько кадров, какая команда привратника, какие файлы забрать. */
export const KINDS = {
  walk: { min: 2, max: 10, command: 'walk', timeoutMin: 25,
    files: (n) => ['walk.mp4', 'walk-4k.mp4', 'track.json', ...Array.from({ length: n }, (_, i) => `stills/${pad(i)}.jpg`)] },
  enhance: { min: 1, max: 10, command: 'enhance', timeoutMin: 15,
    files: (n) => Array.from({ length: n }, (_, i) => `out/${pad(i)}.jpg`) },
  finish: { min: 1, max: 1, command: 'finish', timeoutMin: 10, files: () => ['out/0000.jpg'] },
};
/** Полы для «Примерки отделки» (текстуры CC0 на видеокарте). */
export const FLOORS = ['oak-light', 'oak', 'walnut', 'aged', 'loft', 'marble', 'microcement', 'concrete', 'tile-white', 'tile-checker', 'tile-azulejo'];
const pad = (n) => String(n).padStart(4, '0');
/** Имя файла у нас: «stills/0001.jpg» → «stills-0001.jpg». */
const local = (name) => name.replace('/', '-');

const root = () => path.join(config.dataDir, 'media');
const dir = (id) => path.join(root(), id);
const queue = [];
let running = null;
/** Задание, данные которого человек удалил, пока оно шло: дальше не считается и на диск не пишется. */
let dropped = null;
let pollMs = 5_000;

// MARK: Видеокарта (подменяется в тестах)

const sshTransport = {
  put: (id, name, file) => gpu.ssh(name === 'plan.json' ? `plan ${id} plan.json` : `frame ${id} ${name}`, { input: file }),
  run: (id, command) => gpu.ssh(`${command} ${id}`),
  status: (id) => gpu.status(id),
  fetch: (id, name, file) => gpu.ssh(`fetch ${id} ${name}`, { output: file }),
  clean: (id) => gpu.ssh(`clean ${id}`),
};
let transport = sshTransport;

/** Для тестов: своя «видеокарта» и быстрый опрос. */
export function setTransport(next, poll = 5_000) { transport = next || sshTransport; pollMs = poll; }
export const available = () => transport !== sshTransport || gpu.healthy();

// MARK: План прогулки — только числа и короткие строки (на видеокарту уходит проверенное)

const num = (v, lo, hi, fallback) => { const n = Number(v); return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : fallback; };
const text = (v, n) => typeof v === 'string' && v.trim() ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, n) : undefined;
const point = (p) => Array.isArray(p) && p.length >= 2 ? [num(p[0], -500, 500, 0), num(p[1], -500, 500, 0)] : null;
const segment = (s) => Array.isArray(s) && s.length === 4 ? s.map((v) => num(v, -500, 500, 0)) : null;

export function cleanPlan(kind, raw) {
  const p = raw && typeof raw === 'object' ? raw : {};
  if (kind === 'enhance') return { width: [1920, 2560, 3840].includes(Number(p.width)) ? Number(p.width) : 3840 };
  if (kind === 'finish') {
    const hex = (v) => (typeof v === 'string' && /^#?[0-9a-fA-F]{6}$/.test(v) ? `#${v.replace('#', '').toUpperCase()}` : null);
    return { walls: hex(p.walls), ceiling: hex(p.ceiling), floor: FLOORS.includes(p.floor) ? p.floor : null, declutter: p.declutter === true, hfov: num(p.hfov, 40, 110, 68) };
  }
  const exterior = p.scene === 'exterior';
  const shots = (Array.isArray(p.shots) ? p.shots.slice(0, KINDS.walk.max) : []).map((s) => {
    const pose = Array.isArray(s?.pose) && s.pose.length >= 3 ? [num(s.pose[0], -500, 500, 0), num(s.pose[1], -500, 500, 0), num(s.pose[2], -50, 50, 0)] : undefined;
    return { caption: text(s?.caption, 80), pose };
  });
  const m = p.map && typeof p.map === 'object' ? p.map : null;
  const map = m ? {
    rooms: (Array.isArray(m.rooms) ? m.rooms.slice(0, 40) : []).map((r) => (Array.isArray(r) ? r.slice(0, 64).map(point).filter(Boolean) : [])).filter((r) => r.length >= 3),
    walls: (Array.isArray(m.walls) ? m.walls.slice(0, 400) : []).map(segment).filter(Boolean),
    windows: (Array.isArray(m.windows) ? m.windows.slice(0, 120) : []).map(segment).filter(Boolean),
  } : undefined;
  return { scene: exterior ? 'exterior' : 'interior', vfov: num(p.vfov, 20, 120, exterior ? 48 : 74), seconds: num(p.seconds, 3, 8, 5),
    fade: num(p.fade, 0.4, 2, 1), title: text(p.title, 60), brand: text(p.brand, 30) || 'СтройПлан 3D', overlay: p.overlay !== false, shots,
    map: map && map.rooms.length ? map : undefined };
}

// MARK: Задания

function load(id) {
  try {
    const job = JSON.parse(fs.readFileSync(path.join(dir(id), 'job.json'), 'utf8'));
    return { ...job, installId: aliases.resolve(job.installId) };
  } catch { return null; }
}
function save(job) {
  if (dropped === job.id) throw new Error('задание удалено');
  fs.mkdirSync(dir(job.id), { recursive: true });
  writeWhole(path.join(dir(job.id), 'job.json'), job);
  ended.note(job);
}
/** Готовые и неудачные задания для «Что нового» (news.js). */
const ended = endings(root, () => namesIn(root()).map(load).filter(Boolean), (job) => (job.status === 'done' || job.status === 'failed'
  ? { kind: 'video', title: '', status: job.status, what: job.kind, at: job.finishedAt || job.createdAt } : null));
export const news = ended.since;
function own(installId, id) {
  const job = ID.test(String(id)) ? load(id) : null;
  if (!job || job.installId !== installId) throw new ApiError(404, 'Нет такого задания.');
  return job;
}

export function create(installId, kind, plan) {
  if (!INSTALL.test(String(installId))) throw new ApiError(400, 'Обновите приложение.');
  if (!Object.hasOwn(KINDS, kind)) throw new ApiError(400, 'Неизвестное задание.');
  if (!available()) throw unavailable('media', 'Видеокарта сейчас недоступна — попробуйте позже.');
  const active = fs.existsSync(root()) ? fs.readdirSync(root()).map(load).filter((j) => j && j.installId === installId && ['uploading', 'queued', 'processing'].includes(j.status)) : [];
  if (active.length >= 3) throw new ApiError(429, 'Уже идут три задания — дождитесь их.');
  const job = { id: crypto.randomUUID(), installId, kind, status: 'uploading', frames: 0, createdAt: new Date().toISOString() };
  save(job);
  fs.writeFileSync(path.join(dir(job.id), 'plan.json'), JSON.stringify(cleanPlan(kind, plan)));
  return { id: job.id };
}

export function addFrame(installId, id, n, buffer) {
  const job = own(installId, id);
  if (job.status !== 'uploading') throw new ApiError(409, 'Кадры уже отправлены.');
  if (!Number.isInteger(n) || n < 0 || n >= KINDS[job.kind].max) throw new ApiError(400, 'Неверный номер кадра.');
  if (!Buffer.isBuffer(buffer) || buffer.length < 1000 || buffer.length > MAX_FRAME_BYTES || buffer[0] !== 0xff || buffer[1] !== 0xd8) {
    throw new ApiError(400, 'Кадр должен быть JPEG до 8 МБ.');
  }
  const frames = path.join(dir(id), 'frames');
  fs.mkdirSync(frames, { recursive: true });
  fs.writeFileSync(path.join(frames, `${pad(n)}.jpg`), buffer);
  job.frames = fs.readdirSync(frames).length;
  save(job);
  return { frames: job.frames };
}

/** Можно ли запускать (кадров хватает, ещё не запущено) — проверка до списания кредитов. */
export function readyToStart(installId, id) {
  const job = own(installId, id);
  return job.status === 'uploading' && job.frames >= KINDS[job.kind].min;
}

export function kindOf(installId, id) { return own(installId, id).kind; }
export function framesOf(installId, id) { return own(installId, id).frames; }

export function start(installId, id, meta = {}) {
  const job = own(installId, id);
  if (job.status !== 'uploading') return status(installId, id);
  const kind = KINDS[job.kind];
  if (job.frames < kind.min) throw new ApiError(400, `Нужно хотя бы ${kind.min} кадра, отправлено ${job.frames}.`);
  job.paid = meta.paid ?? 0;
  job.ip = meta.ip ?? '';
  job.status = 'queued';
  save(job);
  queue.push(job.id);
  wake();
  return status(installId, id);
}

export function status(installId, id) {
  const job = own(installId, id);
  return { id: job.id, kind: job.kind, status: job.status, stage: job.stage || null, progress: Math.round((job.progress ?? 0) * 1000) / 1000, error: job.error || null,
    position: job.status === 'queued' ? queue.indexOf(job.id) + 1 : 0, frames: job.frames, files: job.status === 'done' ? job.files : [] };
}

/** Готовый файл задания (имя — из списка files в статусе). */
export function file(installId, id, name) {
  const job = own(installId, id);
  if (job.status !== 'done' || !Array.isArray(job.files) || !job.files.includes(name)) throw new ApiError(404, 'Файл ещё не готов.');
  const target = path.join(dir(id), name);
  if (!fs.existsSync(target)) throw new ApiError(404, 'Файл удалён — запустите заново.');
  const type = name.endsWith('.mp4') ? 'video/mp4' : name.endsWith('.json') ? 'application/json' : 'image/jpeg';
  return { path: target, type, size: fs.statSync(target).size };
}

function humanize(message) {
  const text = String(message || '');
  if (text.includes('нет кадров')) return 'Кадры не дошли до видеокарты — попробуйте ещё раз, кредиты не списаны.';
  if (text.includes('gpu') || text.includes('timeout')) return 'Сервер с видеокартой не ответил. Попробуйте позже — кредиты не списаны.';
  return 'Не получилось — попробуйте ещё раз, кредиты не списаны.';
}

/** Проверка, что пришёл настоящий файл, а не обрывок. */
function looksRight(name, file) {
  if (!fs.existsSync(file)) return false;
  if (name.endsWith('.json')) { try { JSON.parse(fs.readFileSync(file, 'utf8')); return true; } catch { return false; } }
  if (fs.statSync(file).size < 100) return false;
  const head = fs.readFileSync(file).subarray(0, 12);
  if (name.endsWith('.mp4')) return head.subarray(4, 8).toString('latin1') === 'ftyp';
  if (name.endsWith('.jpg')) return head[0] === 0xff && head[1] === 0xd8;
  return false;
}

/** Следующее задание очереди. */
const wake = () => setImmediate(() => { pump().catch((error) => console.error('[media]', error)); });
async function pump() {
  if (running || queue.length === 0) return;
  const id = queue.shift();
  const job = load(id);
  if (!job) return pump();
  running = id;
  /** Ход и итог — на диск; место кончилось — сборку это не обрывает. */
  const keep = () => { if (dropped === id) throw new Error('задание удалено'); surely(`media/${id}`, () => { if (load(id)) save(job); }); };
  const kind = KINDS[job.kind];
  const started = Date.now();
  try {
    job.status = 'processing'; job.stage = 'upload'; job.progress = 0.01; keep();
    const frames = fs.readdirSync(path.join(dir(id), 'frames')).filter((f) => /^\d{4}\.jpg$/.test(f)).sort();
    await transport.put(id, 'plan.json', path.join(dir(id), 'plan.json'));
    for (const [i, name] of frames.entries()) {
      await transport.put(id, name, path.join(dir(id), 'frames', name));
      job.progress = 0.01 + 0.07 * (i + 1) / frames.length; keep();
    }
    await transport.run(id, kind.command);
    let state = { stage: 'queued', progress: 0 };
    // Срок — по часам, а не по числу опросов: медленный ответ видеокарты не растягивает его.
    const deadline = Date.now() + kind.timeoutMin * 60_000;
    while (Date.now() < deadline && state.stage !== 'done') {
      await new Promise((r) => setTimeout(r, pollMs));
      state = await transport.status(id);
      if (state.stage === 'failed') throw new Error(state.error || 'failed');
      job.stage = state.stage; job.progress = Math.max(job.progress, 0.08 + 0.84 * (Number(state.progress) || 0)); keep();
    }
    if (state.stage !== 'done') throw new Error('timeout');
    job.stage = 'download'; keep();
    const files = [];
    for (const name of kind.files(frames.length)) {
      const target = path.join(dir(id), local(name));
      try { await transport.fetch(id, name, target); } catch { fs.rmSync(target, { force: true }); continue; }
      if (looksRight(name, target)) files.push(local(name)); else fs.rmSync(target, { force: true });
    }
    if (job.kind === 'walk' && !files.includes('walk.mp4')) throw new Error('нет видео');
    if (files.length === 0) throw new Error('нет файлов');
    job.status = 'done'; job.stage = 'done'; job.progress = 1; job.files = files; job.finishedAt = new Date().toISOString(); keep();
    fs.rmSync(path.join(dir(id), 'frames'), { recursive: true, force: true });
  } catch (error) {
    job.status = 'failed'; job.error = humanize(error.message); job.finishedAt = new Date().toISOString();
    console.warn(`[media] ${id} ${job.kind} failed: ${error.message}`);
    onFailed?.(job);
    if (dropped !== id) keep();
  } finally {
    // Время видеокарты — в журнал расходов: GPU_USD_PER_HOUR (аренда в час, $) → оценка в $; 0 — только секунды.
    const gpuSec = Math.round((Date.now() - started) / 1000);
    const gpuUsd = Number((gpuSec * (Number(process.env.GPU_USD_PER_HOUR) || 0) / 3600).toFixed(5));
    record({ kind: `${job.kind}-gpu`, gpuSec, usd: gpuUsd, estimated: true, ...(job.installId ? { who: owner(job.installId) } : {}),
      credits: job.paid || 0, ok: job.status === 'done', ref: job.id, paidBy: 'credits' });
    // Платная часть — только у готового задания и не больше того, что принесли его кредиты; сбой (кредиты вернулись),
    // бесплатное и сверх цены — расход сервера (защита от перерасхода его не считает).
    billSplit(job.installId, gpuUsd, job.status === 'done' && job.paid > 0 ? creditsWorthUsd(job.paid) : 0);
    release(job.installId, { ref: job.id, kind: job.kind });
    transport.clean(id).catch(() => {});
    // Удалено, пока шло: и то, что задание успело дописать.
    if (dropped === id) fs.rmSync(dir(id), { recursive: true, force: true });
    running = null; dropped = null;
    wake();
  }
}

/** «Удалить данные» установки (erase.js): её задания с кадрами и роликами; ждущее уходит из очереди, идущее останавливается. */
export function forgetInstall(installId, { dry = false } = {}) {
  const mine = namesIn(root()).map(load).filter((job) => job?.installId === installId);
  for (const { id } of dry ? [] : mine) {
    if (queue.includes(id)) queue.splice(queue.indexOf(id), 1);
    if (running === id) dropped = id;
    fs.rmSync(dir(id), { recursive: true, force: true });
    ended.drop(id);
  }
  return mine.length;
}

/** Возврат кредитов при сбое (ставит index.js). */
let onFailed = null;
export function onFailure(handler) { onFailed = handler; }

/** После перезапуска: незавершённые — снова в очередь, старые (больше 48 часов) — удалить. */
export function resume() {
  sweep();
  for (const name of namesIn(root())) {
    const job = load(name);
    if (!job) continue;
    if (job.status === 'queued' || job.status === 'processing') { job.status = 'queued'; surely(`media/${name}`, () => { if (load(name)) save(job); }); if (!queue.includes(job.id)) queue.push(job.id); }
  }
  wake();
}

/** Уборка старых заданий раз в час (видео большие). */
export function sweep() {
  const now = Date.now();
  for (const name of namesIn(root())) {
    const job = load(name);
    if (!job || job.status === 'processing' || !(now - Date.parse(job.createdAt || 0) > KEEP_HOURS * 3_600_000)) continue;
    // Так и не дождалось видеокарты — кредиты назад.
    if (job.status === 'queued') { if (queue.includes(name)) queue.splice(queue.indexOf(name), 1); onFailed?.(job); }
    fs.rmSync(dir(name), { recursive: true, force: true });
    ended.drop(name);
  }
}

/** Для тестов: дождаться, пока очередь опустеет. */
export async function idle() { while (running || queue.length) await new Promise((r) => setTimeout(r, 5)); }
