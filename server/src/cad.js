// Pro-экспорт «IFC (BIM)» и «STEP»: план из приложения (plan.json, контракт v1) → FreeCAD без экрана → готовый файл.
// Тяжёлое считает отдельный CPU-обработчик cad-worker (python -m cad.run plan.json out/) — по одной задаче за раз,
// с потолком памяти и процессорного времени. Сервер только хранит задачу, ставит в очередь и отдаёт файл.
// ИИ здесь нет. Схема — как у «Дома снаружи» (house-scans.js / house-worker.js): create → статус → файл, уборка через N дней.
import { spawn } from 'node:child_process';
import { pipeline } from 'node:stream';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import * as aliases from './aliases.js';
import { ApiError } from './util.js';
import { unavailable } from './ai-switch.js';
import * as billing from './billing.js';
import { record, owner } from './costs.js';
import { endings } from './endings.js';
import { surely } from './files.js';

export const PLAN_VERSIONS = [1];
export const FORMATS = {
  ifc: { file: 'model.ifc', type: 'application/x-step' },
  step: { file: 'model.step', type: 'application/step' },
  csv: { file: 'cutting.csv', type: 'text/csv; charset=utf-8' }, // раскрой навеса/фермы
};
export const CANOPY_SHAPES = ['vault', 'gable', 'shed', 'flat'];
/** Вид оплаты и строки costs.log: экспорт плана — cadExport, навес/ферма с раскроем — cadTruss (цены — «Финдир»). */
export const billingKind = (summary) => (summary?.type === 'canopy' ? 'cadTruss' : 'cadExport');
const ID = /^[0-9a-f-]{36}$/;
const DAY = 86_400_000;

const KEEP_DAYS = () => Number(process.env.CAD_KEEP_DAYS || 7);
const PYTHON = () => process.env.CAD_WORKER_PYTHON || '/opt/smetapro-cad/env/bin/python';
const WORKER_DIR = () => process.env.CAD_WORKER_DIR || '/opt/smetapro-cad';
const MEMORY_MAX = () => process.env.CAD_WORKER_MEMORY || '1500M';
const CPU_SECONDS = () => Number(process.env.CAD_WORKER_CPU_SEC || 120);
const TIMEOUT_MS = () => Number(process.env.CAD_WORKER_TIMEOUT_SEC || 180) * 1000;
const CPU_USD_PER_SEC = () => Number(process.env.CAD_CPU_USD_PER_SEC || 0.0005 / 90);
const ACTIVE_MAX = () => Number(process.env.CAD_ACTIVE_MAX || 3);
const LIMITS = { bytes: 2 * 1024 * 1024, levels: 10, rooms: 200, walls: 2000, openings: 1000, furniture: 3000 };

const root = () => path.join(config.dataDir, 'cad-jobs');
const dir = (id) => path.join(root(), id);
const metaPath = (id) => path.join(dir(id), 'job.json');
const tryLoad = (id) => { try { const meta = JSON.parse(fs.readFileSync(metaPath(id), 'utf8')); return { ...meta, installId: aliases.resolve(meta.installId) }; } catch { return null; } };
const save = (meta) => { fs.writeFileSync(`${metaPath(meta.id)}.tmp`, JSON.stringify(meta, null, 1)); fs.renameSync(`${metaPath(meta.id)}.tmp`, metaPath(meta.id)); ended.note(meta); };
const ids = () => { try { return fs.readdirSync(root()).filter((id) => ID.test(id)); } catch { return []; } };

/** Готовые и неудачные файлы для «Что нового» (news.js). */
const ended = endings(root, () => ids().map(tryLoad).filter(Boolean), (meta) => (meta.status === 'ready' || meta.status === 'failed'
  ? { kind: 'file', title: meta.title || '', status: meta.status === 'ready' ? 'done' : 'failed', formats: meta.formats, at: meta.readyAt || meta.finishedAt || meta.createdAt } : null));
export const news = ended.since;

function load(id, installId) {
  const meta = ID.test(id) ? tryLoad(id) : null;
  if (!meta || meta.installId !== installId) throw new ApiError(404, 'Задача не найдена.');
  return meta;
}

const isPoint = (p) => Array.isArray(p) && p.length === 2 && p.every((n) => Number.isFinite(n) && Math.abs(n) < 10_000);
const positive = (n, max = 1000) => Number.isFinite(n) && n > 0 && n <= max;
const isObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
// Обработчик читает эти поля через float() и арифметику: строка или null там ломают сборку, поэтому — только число.
const optional = (n, low = -Infinity, high = Infinity) => n === undefined || (Number.isFinite(n) && n >= low && n <= high);
const OPENING_KINDS = ['window', 'door', 'opening'];
const LEVEL_LISTS = { rooms: 'помещений', openings: 'проёмов', furniture: 'мебели' };
const MIN_WALL = 0.05;     // м — короче обработчик стену не строит (wall_frame в cad/run.py)
const MIN_ROOM_AREA = 0.1; // м²
const SAME_POINT = 1e-6;   // м — точки ближе считаем совпадающими (погрешность округления)

/** Навес/ферма (structure.json v1, cad-worker/cad/structure.py): та же проверка пределов, что в обработчике, — до списания. */
/** Потолок размера навеса: больше стержней обработчик не соберёт в лимит процессорного времени (замер: 486 стержней ≈ 2,5 с). */
export const CANOPY_MAX_MEMBERS = Number(process.env.CAD_CANOPY_MAX_MEMBERS || 3000);

function inspectCanopy(spec) {
  if (spec.version !== 1) throw new ApiError(400, 'Версия описания навеса не поддерживается — обновите приложение.');
  if (!CANOPY_SHAPES.includes(spec.shape)) throw new ApiError(400, 'Такая форма навеса пока не поддерживается.');
  // Те же проверки, что в обработчике (cad-worker/cad/structure.py: clean), — чтобы не брать деньги за заведомо неудачную задачу.
  const range = (key, def, low, high, { integer = false } = {}) => {
    if (spec[key] !== undefined && typeof spec[key] !== 'number') throw new ApiError(400, `Размер «${key}» должен быть числом.`);
    const v = spec[key] === undefined ? def : spec[key];
    if (!(v >= low && v <= high) || (integer && !Number.isInteger(v))) throw new ApiError(400, `Размер «${key}» вне пределов ${low}–${high}.`);
    return v;
  };
  const span = range('span', 6, 1, 30), length = range('length', 9, 1, 100), rise = range('rise', 1, 0, 8);
  const height = range('height', 2.5, 1.8, 12);
  const trussDepth = range('trussDepth', 0.3, 0.1, 3); range('stock', 6, 1, 12.5);
  const frameSpacing = range('frameSpacing', 3, 0.5, 12);
  const panels = range('panels', 8, 2, 60, { integer: true });
  if (panels % 2) throw new ApiError(400, 'Число панелей фермы должно быть чётным.');
  const purlinEvery = range('purlinEvery', 1, 1, panels, { integer: true });
  if (spec.shape === 'vault' && !(rise >= 0.05 && rise <= span / 2)) throw new ApiError(400, 'Подъём свода — от 5 см до половины пролёта.');
  // Общее с обработчиком правило вырожденных навесов (clean в structure.py): у скатов подъём не меньше 10 см
  // (у плоского подъём всегда 0), а ферма ниже верха стоек хотя бы на 0,5 м — у любой формы.
  if ((spec.shape === 'gable' || spec.shape === 'shed') && !(rise >= 0.1)) throw new ApiError(400, 'Подъём ската — не меньше 10 см.');
  if (!(trussDepth <= height - 0.5)) throw new ApiError(400, 'Высота фермы должна быть меньше высоты стоек хотя бы на 0,5 м.');
  if (spec.profiles !== undefined && (spec.profiles === null || typeof spec.profiles !== 'object' || Array.isArray(spec.profiles))) throw new ApiError(400, 'Профили не читаются.');
  for (const text of Object.values(spec.profiles || {})) {
    const m = String(text).toLowerCase().replace(/х/g, 'x').split('x').map((v) => Number(v.replace(',', '.')));
    const [b, h, t] = m;
    if (m.length !== 3 || !m.every(Number.isFinite) || !(b >= 10 && b <= 500 && h >= 10 && h <= 500 && t >= 0.8 && t < Math.min(b, h) / 2)) {
      throw new ApiError(400, `Профиль «${String(text).slice(0, 20)}» не читается или вне разумных размеров.`);
    }
  }
  const frames = Math.ceil(length / frameSpacing - 1e-9) + 1;
  // Оценка сверху: стойки, пояса и решётка каждой рамы + прогоны.
  const members = frames * (2 + 4 * panels + 1) + Math.floor(panels / purlinEvery) + 2;
  if (members > CANOPY_MAX_MEMBERS) throw new ApiError(400, 'Навес слишком большой для одного расчёта — увеличьте шаг рам или уменьшите число панелей.');
  return { type: 'canopy', shape: spec.shape, span, length, frames, area: Math.round(span * length * 10) / 10 };
}

/** Проверка плана до списания: версия, размеры, числа — всё, на чём обработчик (cad/run.py) заведомо упадёт.
 *  Возвращает сводку (для цены и журнала). */
export function inspect(plan) {
  if (!plan || typeof plan !== 'object') throw new ApiError(400, 'Нет плана.');
  if (plan.type === 'canopy') return inspectCanopy(plan);
  if (!PLAN_VERSIONS.includes(plan.version)) throw new ApiError(400, 'Версия плана не поддерживается — обновите приложение.');
  if (Buffer.byteLength(JSON.stringify(plan)) > LIMITS.bytes) throw new ApiError(400, 'План слишком большой.');
  const levels = Array.isArray(plan.levels) ? plan.levels : [];
  if (!levels.length || levels.length > LIMITS.levels) throw new ApiError(400, `В плане должно быть от 1 до ${LIMITS.levels} этажей.`);
  const sum = { levels: levels.length, rooms: 0, walls: 0, openings: 0, furniture: 0, area: 0 };
  for (const [li, level] of levels.entries()) {
    const bad = (text) => { throw new ApiError(400, `Этаж ${li + 1}: ${text}`); };
    if (!isObject(level)) bad('план повреждён — обновите приложение.');
    // Стены обязательны (level["walls"]), остальные списки — по желанию, но если есть, то списком.
    if (!Array.isArray(level.walls)) bad('нет списка стен — обновите приложение.');
    for (const [key, title] of Object.entries(LEVEL_LISTS)) {
      if (level[key] !== undefined && !Array.isArray(level[key])) bad(`неверный список ${title} — обновите приложение.`);
    }
    if (!optional(level.elevation)) bad('неверная отметка этажа — обновите приложение.');
    // Нулевая толщина — нулевое выдавливание перекрытия, FreeCAD его не строит.
    if (level.slabThickness !== undefined && !positive(level.slabThickness, 3)) bad('толщина перекрытия должна быть больше нуля.');
    const { walls, rooms = [], openings = [], furniture = [] } = level;
    const lengths = walls.map((w) => {
      if (!isObject(w) || !isPoint(w.start) || !isPoint(w.end) || !positive(w.thickness, 3) || !positive(w.height, 30)) {
        bad('неверная стена — проверьте её толщину и высоту.');
      }
      const length = Math.hypot(w.end[0] - w.start[0], w.end[1] - w.start[1]);
      if (length < MIN_WALL) bad('стена короче 5 см — удалите её или удлините.');
      return length;
    });
    for (const r of rooms) {
      const name = isObject(r) && typeof r.name === 'string' && r.name.trim() ? ` «${r.name.trim().slice(0, 40)}»` : '';
      const polygon = isObject(r) ? r.polygon : null;
      if (!Array.isArray(polygon) || polygon.length < 3 || !polygon.every(isPoint)) bad(`неверный контур помещения${name}.`);
      let a = 0;
      polygon.forEach((p, i) => {
        const q = polygon[(i + 1) % polygon.length]; // и замыкающая сторона: последняя точка → первая
        if (Math.hypot(q[0] - p[0], q[1] - p[1]) < SAME_POINT) bad(`в контуре помещения${name} совпадают соседние точки — поправьте контур.`);
        a += p[0] * q[1] - q[0] * p[1];
      });
      if (Math.abs(a) / 2 < MIN_ROOM_AREA) bad(`помещение${name} меньше 0,1 м² — удалите его или поправьте контур.`);
      if (r.ceilingHeight !== undefined && !positive(r.ceilingHeight, 30)) bad(`высота потолка помещения${name} должна быть больше нуля.`);
      sum.area += Math.abs(a) / 2;
    }
    for (const o of openings) {
      if (!isObject(o) || !OPENING_KINDS.includes(o.kind)) bad('неизвестный тип проёма — обновите приложение.');
      if (!Number.isInteger(o.wall) || !walls[o.wall]) bad('проём стоит на несуществующей стене — обновите приложение.');
      if (!Number.isFinite(o.offset) || !optional(o.elevation)) bad('неверный проём — обновите приложение.');
      // offset — от начала стены до середины проёма; допуск — только на погрешность округления.
      if (o.offset < -SAME_POINT || o.offset > lengths[o.wall] + SAME_POINT) bad('проём выходит за пределы стены — сдвиньте его.');
      if (!positive(o.width, 30) || !positive(o.height, 30)) bad('неверные размеры проёма — проверьте ширину и высоту.');
      if (o.elevation < 0) bad('проём ниже пола — поднимите его.');
    }
    for (const f of furniture) {
      const name = isObject(f) && typeof f.name === 'string' && f.name.trim() ? ` «${f.name.trim().slice(0, 40)}»` : '';
      // Высота 0 — обработчик берёт 0,8 м; отрицательная — FreeCAD не строит коробку.
      if (!isObject(f) || !isPoint(f.center) || !positive(f.width, 50) || !positive(f.depth, 50)
        || !optional(f.height, 0, 50) || !optional(f.rotation) || !optional(f.elevation)) bad(`неверный предмет${name} — проверьте его размеры.`);
    }
    sum.rooms += rooms.length; sum.walls += walls.length; sum.openings += openings.length; sum.furniture += furniture.length;
  }
  for (const key of ['rooms', 'walls', 'openings', 'furniture']) {
    if (sum[key] > LIMITS[key]) throw new ApiError(400, 'План слишком большой для экспорта.');
  }
  if (!sum.walls) throw new ApiError(400, 'В плане нет стен.');
  sum.area = Math.round(sum.area * 10) / 10;
  return sum;
}

const view = (meta) => ({
  id: meta.id, status: meta.status, formats: meta.formats, progress: meta.progress ?? null, message: meta.message ?? null,
  summary: meta.summary, createdAt: meta.createdAt, readyAt: meta.readyAt ?? null,
  queuePosition: meta.status === 'queued' ? position(meta.id) : null,
  files: meta.status === 'ready' ? meta.formats.filter((f) => fs.existsSync(path.join(dir(meta.id), 'out', FORMATS[f].file))) : [],
  // Навес: итоги раскроя (по профилям — метры, кг, хлысты) для экрана; полный раскрой — файл csv.
  cutting: meta.status === 'ready' && meta.summary?.type === 'canopy' ? cuttingTotals(meta.id) : undefined,
  expiresAt: meta.readyAt ? new Date(Date.parse(meta.readyAt) + KEEP_DAYS() * DAY).toISOString() : null,
});

function cuttingTotals(id) {
  try {
    const cut = JSON.parse(fs.readFileSync(path.join(dir(id), 'out', 'cutting.json'), 'utf8'));
    return { kg: cut.kg, frames: cut.frames, totals: cut.totals.map(({ layout, ...t }) => t) };
  } catch { return null; }
}

const REQUEST_KEY = /^[A-Za-z0-9_-]{8,64}$/;

/** Ключ запроса (body.requestKey): приложение шлёт его с POST jobs, чтобы повтор после обрыва связи не списал второй раз.
 *  Нет ключа — null (как раньше); ключ не по формату — 400 до списания. */
export function requestKeyOf(body) {
  const key = body?.requestKey;
  if (key === undefined || key === null) return null;
  if (typeof key !== 'string' || !REQUEST_KEY.test(key)) throw new ApiError(400, 'Неверный ключ запроса — обновите приложение.');
  return key;
}

/** Задача того же устройства с тем же ключом, созданная за последние сутки, — это повтор того же запроса. */
export function findByKey(installId, requestKey, now = Date.now()) {
  if (!requestKey) return null;
  return ids().map(tryLoad).find((m) => m && m.installId === installId && m.requestKey === requestKey
    && now - Date.parse(m.createdAt) < DAY) || null;
}

/** Новая задача: { plan, formats: ['ifc','step'], requestKey? }. Кредиты списывает вызывающий (index.js) до create; при ошибке — возврат там же.
 *  Навес/ферма — всегда IFC + STEP + раскрой (csv): так его и оценил «Финдир» (одна цена за всё). */
export function create(body, installId, { credits = 0, op = null } = {}) {
  const requestKey = requestKeyOf(body);
  const summary = inspect(body?.plan);
  const formats = summary.type === 'canopy' ? ['ifc', 'step', 'csv']
    : [...new Set(Array.isArray(body?.formats) ? body.formats : ['ifc'])].filter((f) => f === 'ifc' || f === 'step');
  if (!formats.length) throw new ApiError(400, 'Выберите формат: IFC или STEP.');
  const active = ids().map(tryLoad).filter((m) => m && m.installId === installId && ['queued', 'processing'].includes(m.status)).length;
  if (active >= ACTIVE_MAX()) throw new ApiError(429, 'Уже идут несколько экспортов — дождитесь их.');
  const id = crypto.randomUUID();
  fs.mkdirSync(dir(id), { recursive: true });
  fs.writeFileSync(path.join(dir(id), 'plan.json'), JSON.stringify(body.plan));
  const meta = {
    id, installId, status: 'queued', formats, summary, credits, op, billingKind: billingKind(summary), requestKey,
    title: typeof body?.title === 'string' ? body.title.slice(0, 120) : null,
    message: enabled() ? 'В очереди' : 'Экспорт подключается — файл появится, когда обработчик заработает.',
    createdAt: new Date().toISOString(),
  };
  save(meta);
  if (enabled()) enqueue(id);
  return view(meta);
}

export const status = (id, installId) => view(load(id, installId));

export function list(installId) {
  const jobs = ids().map(tryLoad).filter((m) => m && m.installId === installId)
    .sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt))).slice(0, 50).map(view);
  return { jobs };
}

/** Путь к готовому файлу (ifc|step) — для выдачи приложению. */
export function filePath(id, installId, format) {
  const meta = load(id, installId);
  const spec = FORMATS[format];
  const file = spec && path.join(dir(id), 'out', spec.file);
  if (meta.status !== 'ready' || !spec || !fs.existsSync(file)) throw new ApiError(404, 'Файл ещё не готов.');
  return { file, type: spec.type, name: `${(meta.title || 'model').replace(/[^\p{L}\p{N} _-]/gu, '').trim() || 'model'}.${format}` };
}

export function remove(id, installId) {
  const meta = load(id, installId);
  if (meta.status === 'processing') throw new ApiError(409, 'Экспорт идёт — удалите его через минуту.');
  // Удалили до обработки — убираем из очереди и возвращаем кредиты (файла не будет).
  if (meta.status === 'queued') {
    const at = queue.indexOf(id);
    if (at >= 0) queue.splice(at, 1);
    if (!meta.refunded) {
      try { onFailure?.(meta); } catch (error) { console.warn(`[cad] ${id}: возврат не прошёл: ${error.message}`); }
    }
  }
  fs.rmSync(dir(id), { recursive: true, force: true });
  ended.drop(id);
  return { id, deleted: true };
}

/** «Удалить данные» установки (erase.js): её задачи с планами и файлами; идущая останавливается. */
export function forgetInstall(installId, { dry = false } = {}) {
  const mine = ids().map(tryLoad).filter((meta) => meta?.installId === installId);
  for (const { id } of dry ? [] : mine) {
    if (queue.includes(id)) queue.splice(queue.indexOf(id), 1);
    if (running === id) child?.kill('SIGKILL');
    fs.rmSync(dir(id), { recursive: true, force: true });
    ended.drop(id);
  }
  return mine.length;
}

/** Уборка: готовые и неудачные — через CAD_KEEP_DAYS (7) дней. */
export function cleanup(now = Date.now()) {
  for (const id of ids()) {
    const meta = tryLoad(id);
    const age = now - Date.parse(meta?.readyAt || meta?.finishedAt || meta?.createdAt || 0);
    if (!meta || (['ready', 'failed'].includes(meta.status) && age > KEEP_DAYS() * DAY)) { fs.rmSync(dir(id), { recursive: true, force: true }); ended.drop(id); }
  }
}

/** После перезапуска сервера — вернуть в очередь ждавшие и прерванные задачи. */
export function resume() {
  for (const id of ids()) {
    const meta = tryLoad(id);
    if (!meta || !['queued', 'processing'].includes(meta.status)) continue;
    if (enabled()) {
      surely(`cad-jobs/${id}`, () => { if (meta.status === 'processing' && tryLoad(id)) save({ ...meta, status: 'queued' }); enqueue(id); });
    } else if (accepting()) {
      if (meta.status === 'processing') update(id, { status: 'queued' }); // копим очередь до появления обработчика
    } else {
      // Обработчик выключен насовсем: оплаченные задачи не должны висеть — неудача и возврат кредитов.
      const end = { status: 'failed', progress: null, message: 'Экспорт сейчас недоступен. Кредиты возвращены.', finishedAt: new Date().toISOString() };
      const failed = update(id, end);
      if (failed && !failed.refunded) {
        try { onFailure?.(failed); } catch (error) { console.warn(`[cad] ${id}: возврат не прошёл: ${error.message}`); }
        update(id, { ...end, refunded: true });
      }
    }
  }
}

// MARK: очередь и обработчик

const queue = [];
let running = null;
let child = null;
let onFailure = null; // (meta) => void — возврат кредитов; ставит index.js через setRefund, чтобы не тянуть billing сюда
let onDone = null;    // (meta) => void — запись расхода (costs.record)

export const setHooks = ({ refund, done } = {}) => { onFailure = refund || null; onDone = done || null; };
export const enabled = () => process.env.CAD_WORKER !== 'off' && fs.existsSync(PYTHON());
/** Принимать задачи: есть обработчик FreeCAD (или явно разрешено копить очередь без него — CAD_JOBS_WITHOUT_WORKER=1). */
export const accepting = () => enabled() || process.env.CAD_JOBS_WITHOUT_WORKER === '1';
/** Для features в ответе возможностей (как houseScan): без обработчика экспорт, чертёж и навесы не продаются. */
export const featureFlags = () => (accepting() ? {} : { cadExport: false, cadDrawing: false, cadTruss: false });
function requireWorker() {
  if (!accepting()) throw unavailable('cadExport', 'Экспорт IFC/STEP сейчас недоступен — попробуйте позже.');
}
export const position = (id) => (running === id ? 0 : queue.indexOf(id) + 1);

export function enqueue(id) {
  if (!queue.includes(id) && running !== id) queue.push(id);
  setImmediate(next);
}

function update(id, patch) {
  const meta = tryLoad(id);
  if (!meta) return null;
  Object.assign(meta, patch);
  surely(`cad-jobs/${id}`, () => { if (tryLoad(id)) save(meta); });
  return meta;
}

/** Команда: systemd-run с MemoryMax и CPUQuota (если есть), иначе prlimit на CPU-время; nice 10.
 *  prlimit мягкий:жёсткий — на мягком ядро шлёт SIGXCPU (честная причина «лимит процессора»), на жёстком — SIGKILL. */
export function command(planFile, out, formats) {
  const py = [PYTHON(), '-m', 'cad.run', planFile, out, '--formats', formats.filter((f) => f !== 'csv').join(',')];
  const useSystemd = process.getuid?.() === 0 && fs.existsSync('/usr/bin/systemd-run') && process.env.CAD_WORKER_SYSTEMD !== 'off';
  if (useSystemd) {
    return ['/usr/bin/systemd-run', ['--scope', '--quiet', '-p', `MemoryMax=${MEMORY_MAX()}`, '-p', 'MemorySwapMax=0', '-p', 'CPUQuota=100%',
      'prlimit', `--cpu=${CPU_SECONDS()}:${CPU_SECONDS() + 5}`, 'nice', '-n', '10', ...py]];
  }
  return fs.existsSync('/usr/bin/prlimit') ? ['/usr/bin/prlimit', [`--cpu=${CPU_SECONDS()}:${CPU_SECONDS() + 5}`, 'nice', '-n', '10', ...py]] : ['nice', ['-n', '10', ...py]];
}

function next() {
  if (running || queue.length === 0) return;
  const id = queue.shift();
  const meta = tryLoad(id);
  if (!meta || meta.status !== 'queued') return setImmediate(next);
  running = id;
  const out = path.join(dir(id), 'out');
  fs.rmSync(out, { recursive: true, force: true });
  const started = Date.now();
  update(id, { status: 'processing', progress: 0.05, message: 'Собираем модель', startedAt: new Date().toISOString() });
  const [bin, args] = command(path.join(dir(id), 'plan.json'), out, meta.formats);
  child = spawn(bin, args, { cwd: WORKER_DIR(), env: { ...process.env, PYTHONUNBUFFERED: '1', OMP_NUM_THREADS: '1', QT_QPA_PLATFORM: 'offscreen' }, stdio: ['ignore', 'ignore', 'pipe'] });
  let failure = '';
  let tail = '';
  child.stderr.on('data', (chunk) => {
    tail = (tail + chunk.toString()).slice(-4000);
    for (const line of chunk.toString().split('\n')) {
      const stage = line.match(/^STAGE ([0-9.]+) (.+)$/);
      if (stage) update(id, { progress: Number(stage[1]), message: stage[2] });
      const fail = line.match(/^FAIL (.+)$/);
      if (fail) failure = fail[1].slice(0, 200);
    }
  });
  const timer = setTimeout(() => { failure = 'экспорт занял слишком долго'; child.kill('SIGKILL'); }, TIMEOUT_MS());
  let finished = false;
  const finish = (code, signal) => {
    if (finished) return;
    finished = true;
    clearTimeout(timer);
    const seconds = Math.round((Date.now() - started) / 100) / 10;
    try {
      let result = null;
      try { result = JSON.parse(fs.readFileSync(path.join(out, 'result.json'), 'utf8')); } catch { /* нет результата */ }
      const files = meta.formats.every((f) => fs.existsSync(path.join(out, FORMATS[f].file)));
      if (!tryLoad(id)) {
        // Задачу удалили, пока она шла: с ней — и то, что обработчик успел записать.
        fs.rmSync(dir(id), { recursive: true, force: true });
      } else if (code === 0 && result && files) {
        const done = update(id, { status: 'ready', progress: 1, message: 'Файл готов', result, readyAt: new Date().toISOString(), seconds });
        try { onDone?.(done, true); } catch { /* учёт не ломает выдачу */ }
        console.log(`[cad] ${id} готов за ${seconds} с (CPU ${result.cpuSeconds} с): ${meta.formats.join('+')}`);
      } else {
        const reason = failure || (signal === 'SIGXCPU' || code === 152 ? 'превышен лимит процессорного времени' : code === 137 || signal === 'SIGKILL' ? 'не хватило памяти сервера' : 'ошибка обработки');
        const end = { status: 'failed', progress: null, message: `Не удалось собрать файл: ${reason}. Кредиты возвращены.`, finishedAt: new Date().toISOString(), seconds };
        const failed = update(id, end);
        if (failed && !failed.refunded) {
          try { onFailure?.(failed); } catch (error) { console.warn(`[cad] ${id}: возврат не прошёл: ${error.message}`); }
          try { onDone?.(failed, false); } catch { /* учёт не ломает выдачу */ }
          update(id, { ...end, refunded: true });
        }
        console.warn(`[cad] ${id}: код ${code} ${signal || ''}, ${reason}\n${tail.split('\n').slice(-8).join('\n')}`);
      }
    } catch (error) {
      console.error(`[cad] ${id}:`, error);
    } finally {
      running = null;
      setImmediate(next);
    }
  };
  child.on('close', finish);
  child.on('error', (error) => { failure = `обработчик не запустился (${error.code || error.message})`; finish(-1); });
}

/** Для тестов: дождаться, пока очередь опустеет. */
export async function idle() {
  while (running || queue.length) await new Promise((r) => setTimeout(r, 20));
}

// MARK: маршруты /v1/ai/cad/… — index.js подключает их одной строкой и передаёт свои помощники оплаты.

export const BILLING_KIND = 'cadExport';
/** Строка в costs.log на каждую задачу (kind = вид списания, cpuSec, peakMb, ok, usd). Ставка — CAD_CPU_USD_PER_SEC. */
function costLine(meta, ok) {
  const cpuSec = meta.result?.cpuSeconds ?? meta.seconds ?? 0;
  record({ kind: meta.billingKind || BILLING_KIND, ok, cpuSec, peakMb: meta.result?.peakMemoryMB ?? null, usd: cpuSec * CPU_USD_PER_SEC(),
    credits: ok ? meta.credits || 0 : 0, calls: 0, seconds: meta.seconds, ref: meta.id, ...(meta.installId ? { who: owner(meta.installId) } : {}) });
}
/** Цена в кредитах: billing.PRICES.cadExport (ставит «Анализ» по расчёту «Финдира»); до этого — 0 (бесплатно). */
export const priceFor = (summary) => billing.price(billingKind(summary), { rooms: summary?.rooms || 0, levels: summary?.levels || 1 });

/** Один раз при старте сервера: возврат кредитов при сбое (refund из index.js), учёт CPU, очередь после перезапуска. */
export function start({ refund }) {
  setHooks({
    refund: (meta) => refund('cad', meta.installId, '', meta.credits || 0, 0, meta.billingKind || BILLING_KIND, { op: meta.op, ref: meta.id }),
    done: (meta, ok) => costLine(meta, ok),
  });
  resume();
  setInterval(() => { try { cleanup(); } catch (error) { console.warn('[cad] уборка', error.message); } }, 6 * 3600_000).unref();
}

const CAD_PATH = /^\/v1\/ai\/cad\/(quote|jobs)(?:\/([0-9a-f-]{36}))?(?:\/(?:model|cutting)\.(ifc|step|csv))?$/;

/**
 * POST quote {plan, formats} → {credits, summary} — цена до оплаты, без списания.
 * POST jobs {plan, formats, title, maxCredits, requestKey} → задача (кредиты списываются; цена не выше показанной: maxCredits).
 *   Тот же requestKey того же устройства за сутки → та же задача, без второго списания.
 * GET jobs · GET jobs/{id} · DELETE jobs/{id} · GET jobs/{id}/model.ifc|model.step.
 * Возвращает false, если путь не наш.
 */
export async function route(req, res, url, { installId, ip, attested, consume, refund, markRefunded, send, readBody }) {
  const m = url.pathname.match(CAD_PATH);
  if (!m) return false;
  const [, what, id, format] = m;
  if (what === 'quote' && req.method === 'POST') {
    requireWorker();
    const body = await readBody(req, LIMITS.bytes + 64 * 1024);
    const summary = inspect(body?.plan);
    send(res, 200, { credits: priceFor(summary), summary, formats: Object.keys(FORMATS) });
    return true;
  }
  if (what !== 'jobs') { send(res, 404, { error: 'Не найдено' }); return true; }
  if (req.method === 'POST' && !id) {
    requireWorker(); // до чтения тела и до списания: без обработчика ничего не берём
    const body = await readBody(req, LIMITS.bytes + 64 * 1024);
    // Повтор запроса (обрыв связи, повторная отправка): отдаём уже созданную задачу — до consume, без нового списания.
    const same = findByKey(installId, requestKeyOf(body));
    if (same) { send(res, 200, view(same)); return true; }
    const summary = inspect(body?.plan);
    const credits = priceFor(summary);
    // Правило для всех платных функций: списываем не больше цены, которую человек видел.
    if (Number.isFinite(body?.maxCredits) && credits > body.maxCredits) throw new ApiError(409, 'Цена изменилась — проверьте её ещё раз.');
    const kind = billingKind(summary);
    const paid = consume('cad', installId, ip, { rooms: summary.rooms, levels: summary.levels }, kind, attested);
    let job;
    try { job = create(body, installId, { credits: paid.credits, op: paid.op }); } catch (error) {
      refund('cad', installId, ip, paid.credits, 0, kind, paid); markRefunded(error, paid); throw error;
    }
    billing.link(installId, paid.op, job.id, { title: typeof body?.title === 'string' ? body.title : undefined });
    send(res, 200, job);
    return true;
  }
  if (req.method === 'GET' && !id) { send(res, 200, list(installId)); return true; }
  if (req.method === 'GET' && id && !format) { send(res, 200, status(id, installId)); return true; }
  if (req.method === 'DELETE' && id && !format) { send(res, 200, remove(id, installId)); return true; }
  if (req.method === 'GET' && id && format) {
    const file = filePath(id, installId, format); // повторное скачивание за 7 дней — бесплатно (без списания)
    // Файл открываем сразу: удаление или уборка во время скачивания не уронит сервер; pipeline закрывает файл,
    // если приложение оборвало загрузку.
    let fd;
    try { fd = fs.openSync(file.file, 'r'); } catch { throw new ApiError(404, 'Файл ещё не готов.'); }
    res.writeHead(200, { 'Content-Type': file.type, 'Content-Length': fs.fstatSync(fd).size, 'Cache-Control': 'private, max-age=86400',
      'Content-Disposition': `attachment; filename*=UTF-8''${encodeURIComponent(file.name)}` });
    pipeline(fs.createReadStream(null, { fd }), res, (error) => { if (error && error.code !== 'ERR_STREAM_PREMATURE_CLOSE') console.warn(`[cad] скачивание ${id}: ${error.message}`); });
    return true;
  }
  send(res, 405, { error: 'Метод не поддерживается.' });
  return true;
}
