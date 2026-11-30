// Фото‑3D скан в полном качестве: кадры с iPhone → сервер с видеокартой (COLMAP + OpenMVS) → чёткая модель USDZ.
// Этот сервер слабый — он только принимает кадры, ставит задания в очередь и возвращает готовую модель.
// Видеокарта доступна по отдельному ключу, который на той стороне разрешает лишь 5 команд (put/run/status/get/clean).
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import { config } from './config.js';
import { ApiError } from './util.js';

const ID = /^[0-9a-f-]{36}$/;
const INSTALL = /^[0-9A-Za-z-]{8,64}$/;
export const MAX_IMAGES = 400;
export const MAX_IMAGE_BYTES = 8_000_000;
export const MIN_IMAGES = 12;
const KEEP_DAYS = 7;

const root = () => path.join(config.dataDir, 'photo3d');
const dir = (id) => path.join(root(), id);
const queue = [];
let running = null;
let pollMs = 30_000;

// MARK: Доступ к видеокарте (подменяется в тестах)

function ssh(command, { input, output, collect } = {}) {
  return new Promise((resolve, reject) => {
    const args = ['-i', process.env.GPU_KEY, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=20',
      '-o', 'ServerAliveInterval=30', process.env.GPU_HOST, command];
    const child = spawn('ssh', args, { stdio: [input ? 'pipe' : 'ignore', output ? 'pipe' : 'pipe', 'pipe'] });
    let text = '', error = '';
    if (input) fs.createReadStream(input).pipe(child.stdin);
    if (output) child.stdout.pipe(fs.createWriteStream(output));
    else child.stdout.on('data', (d) => { if (collect) text += d; });
    child.stderr.on('data', (d) => { error += d; });
    child.on('error', reject);
    child.on('close', (code) => code === 0 ? resolve(text) : reject(new Error(`gpu ${command.split(' ')[0]}: ${code} ${error.slice(0, 200)}`)));
  });
}

const sshTransport = {
  put: (id, name, file) => ssh(`put ${id} ${name}`, { input: file }),
  run: (id, scale) => ssh(`run ${id} ${scale}`),
  status: async (id) => { try { return JSON.parse(await ssh(`status ${id}`, { collect: true })); } catch { return { stage: 'unknown', progress: 0 }; } },
  get: (id, file) => ssh(`get ${id}`, { output: file }),
  clean: (id) => ssh(`clean ${id}`),
};
let transport = sshTransport;

/** Для тестов: своя «видеокарта» и быстрый опрос. */
export function setTransport(next, poll = 30_000) { transport = next || sshTransport; pollMs = poll; }

export const available = () => transport !== sshTransport || Boolean(process.env.GPU_HOST && process.env.GPU_KEY);

// MARK: Задания

function load(id) {
  try { return JSON.parse(fs.readFileSync(path.join(dir(id), 'job.json'), 'utf8')); } catch { return null; }
}
function save(job) {
  fs.mkdirSync(dir(job.id), { recursive: true });
  fs.writeFileSync(path.join(dir(job.id), 'job.json'), JSON.stringify(job));
}
function own(installId, id) {
  const job = ID.test(String(id)) ? load(id) : null;
  if (!job || job.installId !== installId) throw new ApiError(404, 'Нет такого задания.');
  return job;
}

export function create(installId) {
  if (!INSTALL.test(String(installId))) throw new ApiError(400, 'Обновите приложение.');
  if (!available()) throw new ApiError(503, 'Сборка на видеокарте сейчас недоступна — модель останется в качестве iPhone.');
  const active = fs.existsSync(root()) ? fs.readdirSync(root()).map(load).filter((j) => j && j.installId === installId && ['uploading', 'queued', 'processing'].includes(j.status)) : [];
  if (active.length >= 2) throw new ApiError(429, 'Уже идут две сборки — дождитесь их.');
  const job = { id: crypto.randomUUID(), installId, status: 'uploading', images: 0, createdAt: new Date().toISOString() };
  save(job);
  return { id: job.id };
}

export function addImage(installId, id, n, buffer) {
  const job = own(installId, id);
  if (job.status !== 'uploading') throw new ApiError(409, 'Кадры уже отправлены.');
  if (!Number.isInteger(n) || n < 0 || n >= MAX_IMAGES) throw new ApiError(400, 'Неверный номер кадра.');
  if (!Buffer.isBuffer(buffer) || buffer.length < 1000 || buffer.length > MAX_IMAGE_BYTES || buffer[0] !== 0xff || buffer[1] !== 0xd8) {
    throw new ApiError(400, 'Кадр должен быть JPEG до 8 МБ.');
  }
  const images = path.join(dir(id), 'images');
  fs.mkdirSync(images, { recursive: true });
  fs.writeFileSync(path.join(images, `${String(n).padStart(4, '0')}.jpg`), buffer);
  job.images = fs.readdirSync(images).length;
  save(job);
  return { images: job.images };
}

/** Можно ли запускать (кадров хватает, ещё не запущено) — проверка до списания кредитов. */
export function readyToStart(installId, id) {
  const job = own(installId, id);
  return job.status === 'uploading' && job.images >= MIN_IMAGES;
}

/** Кадры отправлены — в очередь. `scaleTo` — наибольший габарит модели iPhone в метрах (масштаб из лидара). */
export function start(installId, id, scaleTo, meta = {}) {
  const job = own(installId, id);
  if (job.status !== 'uploading') return status(installId, id);
  if (job.images < MIN_IMAGES) throw new ApiError(400, `Нужно хотя бы ${MIN_IMAGES} кадров, отправлено ${job.images}.`);
  job.paid = meta.paid ?? 0;
  job.ip = meta.ip ?? '';
  const scale = Number(scaleTo);
  job.scaleTo = Number.isFinite(scale) && scale > 0 && scale < 500 ? Math.round(scale * 1000) / 1000 : 0;
  job.status = 'queued';
  save(job);
  queue.push(job.id);
  setImmediate(pump);
  return status(installId, id);
}

export function status(installId, id) {
  const job = own(installId, id);
  return { id: job.id, status: job.status, stage: job.stage || null, progress: job.progress ?? 0, error: job.error || null,
    position: job.status === 'queued' ? queue.indexOf(job.id) + 1 : 0, images: job.images };
}

export function modelFile(installId, id) {
  const job = own(installId, id);
  const file = path.join(dir(id), 'model.usdz');
  if (job.status !== 'done' || !fs.existsSync(file)) throw new ApiError(404, 'Модель ещё не готова.');
  return file;
}

/** Задание провалилось на видеокарте — понятная причина для человека. */
function humanize(message) {
  const text = String(message || '');
  if (text.includes('мало кадров') || text.includes('не сошлась')) return 'Не хватило кадров с перекрытием — снимите ещё круг медленнее.';
  if (text.includes('gpu')) return 'Сервер с видеокартой не ответил. Попробуйте позже — кредиты не списаны.';
  return 'Сборка не удалась. Попробуйте ещё раз — кредиты не списаны.';
}

async function pump() {
  if (running || queue.length === 0) return;
  const id = queue.shift();
  const job = load(id);
  if (!job) return pump();
  running = id;
  try {
    job.status = 'processing'; job.stage = 'upload'; job.progress = 0.01; save(job);
    const images = path.join(dir(id), 'images');
    const files = fs.readdirSync(images).filter((f) => /^\d{4}\.jpg$/.test(f)).sort();
    for (const [i, file] of files.entries()) {
      await transport.put(id, file, path.join(images, file));
      if (i % 10 === 9 || i === files.length - 1) { job.progress = 0.01 + 0.09 * (i + 1) / files.length; save(job); }
    }
    await transport.run(id, job.scaleTo || 0);
    let state = { stage: 'queued', progress: 0 };
    for (let t = 0; t < 400 && state.stage !== 'done'; t++) {
      await new Promise((r) => setTimeout(r, pollMs));
      state = await transport.status(id);
      if (state.stage === 'failed') throw new Error(state.error || 'failed');
      job.stage = state.stage; job.progress = Math.max(job.progress, 0.1 + 0.85 * (Number(state.progress) || 0)); save(job);
    }
    if (state.stage !== 'done') throw new Error('timeout');
    const file = path.join(dir(id), 'model.usdz');
    await transport.get(id, file);
    const head = fs.existsSync(file) ? fs.readFileSync(file).subarray(0, 2).toString('latin1') : '';
    if (head !== 'PK') throw new Error('битый файл модели');
    job.status = 'done'; job.stage = 'done'; job.progress = 1; job.finishedAt = new Date().toISOString(); save(job);
    fs.rmSync(images, { recursive: true, force: true });
  } catch (error) {
    job.status = 'failed'; job.error = humanize(error.message); save(job);
    console.warn(`[photo3d] ${id} failed: ${error.message}`);
    onFailed?.(job);
  } finally {
    transport.clean(id).catch(() => {});
    running = null;
    setImmediate(pump);
  }
}

/** Возврат кредитов при сбое (ставит index.js). */
let onFailed = null;
export function onFailure(handler) { onFailed = handler; }

/** После перезапуска: незавершённые задания — снова в очередь; старые — удалить. */
export function resume() {
  if (!fs.existsSync(root())) return;
  const now = Date.now();
  for (const name of fs.readdirSync(root())) {
    const job = load(name);
    if (!job) continue;
    const age = now - Date.parse(job.createdAt || 0);
    if (age > KEEP_DAYS * 86_400_000) { fs.rmSync(dir(name), { recursive: true, force: true }); continue; }
    if (job.status === 'queued' || job.status === 'processing') { job.status = 'queued'; save(job); if (!queue.includes(job.id)) queue.push(job.id); }
  }
  setImmediate(pump);
}

/** Для тестов: дождаться, пока очередь опустеет. */
export async function idle() { while (running || queue.length) await new Promise((r) => setTimeout(r, 5)); }
