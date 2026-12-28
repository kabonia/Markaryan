// «Ссылка на 3D‑модель» (как у Polycam): приложение загружает модель и снимок — получатель открывает /m/<id> в браузере.
// Модель вертится у любого (GLB, свой просмотрщик в model-page/), на iPhone и Android встаёт в комнату через камеру, файл
// можно скачать. Ссылка от прежнего приложения — только USDZ: на iPhone открывается, на остальных — снимок и файл.
// Хранится 30 дней в DATA_DIR/models/<id>/. Лимиты: 10 ссылок в сутки на установку, USDZ и GLB до 80 МБ, снимок JPEG до 2 МБ,
// всего на диске не больше MODEL_SHARE_CAP_MB (по умолчанию 3 000 МБ) — старые уходят первыми.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import zlib from 'node:zlib';
import { pipeline } from 'node:stream/promises';
import { config } from './config.js';
import { ApiError } from './util.js';
import { folderLinks, linkMeta, newNonce, overflow, ownerTag, pageHeaders, seenScript, validId } from './link-kit.js';
import { needRoom } from './guard.js';
import * as modelPage from './model-page/page.js';
import { describe, measure } from './model-page/glb.js';
import { jpegSize } from './model-page/picture.js';
import { languageOf } from './model-page/texts.js';

export const DAYS = 30;
export const MAX_MODEL = 80 * 1024 * 1024;
const MAX_POSTER = 2 * 1024 * 1024;
/** Замена GLB у своих ссылок: повтор после обрыва — да, хранилище без конца — нет. */
const MAX_GLB_PER_DAY = 40;
const TOO_BIG = 'Модель больше 80 МБ — отправьте файлом.';
const dir = () => path.join(config.dataDir, 'models');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'meta.json', days: DAYS });
const recent = new Map();
const recentGLB = new Map();
/** Ответ потерялся в дороге, приложение отправило ту же модель ещё раз: ссылка остаётся одна (`хозяин:номер отправки` → ключ). */
const sent = new Map();
const capBytes = () => Number(process.env.MODEL_SHARE_CAP_MB || 3000) * 1024 * 1024;
const publicURL = () => (process.env.PUBLIC_URL || '').replace(/\/$/, '');
const today = (counts, installId, now) => (counts.get(installId) || []).filter((t) => now - t < 86_400_000);
const at = (id, name) => path.join(dir(), id, name);

/** Файл из запроса на диск, потоком: сначала во временный, готовый встаёт на место целиком. → { size, head } */
async function receive(req, target) {
  if (Number(req.headers['content-length'] || 0) > MAX_MODEL) throw new ApiError(413, TOO_BIG);
  const draft = `${target}.${crypto.randomBytes(4).toString('hex')}.part`;
  let size = 0, head = Buffer.alloc(0);
  try {
    await new Promise((resolve, reject) => {
      const out = fs.createWriteStream(draft);
      const fail = (error) => { out.destroy(); reject(error); };
      req.on('data', (chunk) => {
        size += chunk.length;
        if (head.length < 4) head = Buffer.concat([head, chunk.subarray(0, 4 - head.length)]);
        if (size > MAX_MODEL) { req.destroy(); fail(new ApiError(413, TOO_BIG)); return; }
        // Место могло кончиться, пока файл идёт: рядом принимают и другие. Остаток дочитываем впустую, чтобы ответ дошёл.
        try { needRoom(); } catch (error) { req.removeAllListeners('data'); req.resume(); fail(error); return; }
        if (!out.write(chunk)) req.pause();
      });
      out.on('drain', () => req.resume());
      req.on('end', () => out.end(resolve));
      req.on('aborted', () => fail(new ApiError(400, 'Загрузка прервалась — повторите.')));
      req.on('error', fail);
      out.on('error', fail);
    });
    fs.renameSync(draft, target);
    return { size, head };
  } catch (error) { fs.rmSync(draft, { force: true }); throw error; }
}

/** «4.2x3.5x2.7» — длина, ширина и высота в метрах от приложения; что‑то не так — null. */
function sizeOf(value) {
  const list = String(value ?? '').split('x').map(Number);
  return list.length === 3 && list.every((v) => Number.isFinite(v) && v >= 0 && v <= 1000) && list[0] > 0 && list[1] > 0 ? list : null;
}
const KINDS = new Set(['room', 'home', 'house', 'item']);

/**
 * Принять модель USDZ потоком из запроса (это zip: первые байты «PK»); `object` — номер объекта, о котором ссылка. Дальше
 * приложение досылает то, что назвал `accepts`: GLB — им модель вертится в любом браузере — и снимок. `kind` — комната,
 * квартира (`home`), дом или предмет, `size` — её размеры в метрах, `lang` — язык страницы, `draft` — номер отправки.
 */
export async function create(installId, req, title, { object, lang, kind, size, draft } = {}) {
  const now = Date.now();
  const list = today(recent, installId, now);
  const attempt = /^[A-Za-z0-9-]{8,64}$/.test(String(draft ?? '')) ? `${ownerTag(installId)}:${draft}` : null;
  const made = () => (attempt && links.alive(sent.get(attempt)) ? sent.get(attempt) : null);
  const ready = (id) => ({ id, url: `${publicURL()}/m/${id}`, days: DAYS, until: links.until(links.raw(id)), accepts: ['glb', 'poster'] });
  if (list.length >= 10 && !made()) throw new ApiError(429, 'Сегодня уже 10 ссылок на модели — попробуйте завтра.');
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  try {
    const got = await receive(req, at(id, 'model.usdz'));
    if (got.size < 100 || got.head[0] !== 0x50 || got.head[1] !== 0x4b) throw new ApiError(400, 'Это не модель USDZ.');
    const twin = made();
    if (twin) { fs.rmSync(folder, { recursive: true, force: true }); return ready(twin); }
    // Владелец — хеш установки (не сам номер): GLB и снимок к ссылке может положить только тот, кто её создал.
    fs.writeFileSync(at(id, 'meta.json'), JSON.stringify({ title: String(title ?? '').trim().slice(0, 120), size: got.size, createdAt: new Date().toISOString(), lang: languageOf(lang),
      ...(KINDS.has(kind) ? { kind } : {}), ...(sizeOf(size) ? { metres: sizeOf(size) } : {}), ...linkMeta(installId, { object }) }));
  } catch (error) { fs.rmSync(folder, { recursive: true, force: true }); throw error; }
  // Счёт мог уйти вперёд, пока файл шёл: берём свежий.
  recent.set(installId, [...today(recent, installId, now), now]);
  if (attempt) { if (sent.size > 5000) sent.clear(); sent.set(attempt, id); }
  enforceCap();
  return ready(id);
}

/** Чужая ссылка — та же «не найдена»: о ней ничего не узнать. */
function own(id, installId, once) {
  const m = links.alive(id);
  // Старые ссылки без владельца: снимок можно положить один раз (как раньше — сразу после создания), заменить — нет.
  if (!m || (m.owner ? m.owner !== ownerTag(installId) : !once || fs.existsSync(at(id, once)))) throw new ApiError(404, 'Ссылка не найдена.');
  return m;
}

/** GLB к своей ссылке: проверка файла и размеры модели в метрах. Повтор заменяет прежний файл. */
export async function glb(id, req, installId) {
  own(id, installId);
  const now = Date.now();
  const list = today(recentGLB, installId, now);
  if (list.length >= MAX_GLB_PER_DAY) throw new ApiError(429, 'Сегодня уже 10 ссылок на модели — попробуйте завтра.');
  list.push(now); recentGLB.set(installId, list);
  const fresh = at(id, `${crypto.randomBytes(4).toString('hex')}.new`);
  try {
    const { size } = await receive(req, fresh);
    const gltf = describe(fresh);
    if (!gltf) throw new ApiError(400, 'Это не модель GLB.');
    own(id, installId); // пока файл шёл, ссылку могли закрыть
    let box = null;
    try { box = measure(gltf); } catch { /* размеры — подсказка: без них модель всё равно вертится */ }
    fs.rmSync(at(id, 'model.glb.gz'), { force: true });
    fs.renameSync(fresh, at(id, 'model.glb'));
    links.update(id, { glb: { size, box } });
  } catch (error) { fs.rmSync(fresh, { force: true }); throw error; }
  enforceCap();
  // Сжатая копия — вдвое быстрее на мобильном интернете; ссылка работает и без неё.
  squeeze(id).catch((error) => console.warn('[model] сжатие', error.code || error.message));
  return { ok: true };
}

let squeezing = Promise.resolve();
/** Сжать GLB заранее, по одному: страница отдаёт готовое и не занимает сервер на каждом открытии. */
export function squeeze(id) {
  squeezing = squeezing.catch(() => {}).then(async () => {
    const source = at(id, 'model.glb'), target = at(id, 'model.glb.gz'), draft = `${target}.part`;
    try {
      const before = fs.statSync(source);
      await pipeline(fs.createReadStream(source), zlib.createGzip({ level: 6 }), fs.createWriteStream(draft));
      const after = links.alive(id) && fs.statSync(source);
      if (after && after.mtimeMs === before.mtimeMs && after.size === before.size && fs.statSync(draft).size < before.size * 0.92) fs.renameSync(draft, target);
    } catch (error) { if (error.code !== 'ENOENT') throw error; } finally { fs.rmSync(draft, { force: true }); }
  });
  return squeezing;
}

/** Снимок модели для страницы и превью в мессенджерах — только от создателя ссылки (иначе чужую страницу можно подменить). */
export function poster(id, buffer, installId) {
  own(id, installId, 'poster.jpg');
  if (!Buffer.isBuffer(buffer) || buffer.length < 100 || buffer.length > MAX_POSTER || buffer[0] !== 0xff || buffer[1] !== 0xd8) {
    throw new ApiError(400, 'Снимок должен быть JPEG до 2 МБ.');
  }
  fs.writeFileSync(at(id, 'poster.jpg'), buffer);
  return { ok: true };
}

const FILES = { usdz: ['model.usdz', 'model/vnd.usdz+zip'], glb: ['model.glb', 'model/gltf-binary'], jpg: ['poster.jpg', 'image/jpeg'] };
/** Файл ссылки: модель или снимок (null — нет или срок вышел). */
export function file(id, kind) {
  if (!links.alive(id) || !FILES[kind]) return null;
  const [name, type] = FILES[kind];
  try {
    const full = at(id, name), { size, mtimeMs } = fs.statSync(full);
    const packed = kind === 'glb' ? fs.statSync(`${full}.gz`, { throwIfNoEntry: false }) : null;
    return { path: full, size, type, tag: `"${size.toString(36)}-${Math.round(mtimeMs).toString(36)}"`, packed: packed ? { path: `${full}.gz`, size: packed.size } : null };
  } catch { return null; }
}

/**
 * Как отдать файл: тот же, что браузер уже хранит, — 304, сжатый — если браузер умеет, иначе как есть (`plain` — отдаёт
 * сервер, с докачкой). Браузер каждый раз спрашивает: закрытая ссылка перестаёт открываться сразу.
 */
export function answer(found, headers = {}) {
  const common = { ETag: found.tag, 'Cache-Control': 'private, no-cache', 'X-Content-Type-Options': 'nosniff' };
  if (String(headers['if-none-match'] || '').split(',').some((tag) => tag.trim().replace(/^W\//, '') === found.tag)) return { status: 304, headers: common };
  if (found.packed && !headers.range && /\bgzip\b/i.test(String(headers['accept-encoding'] || ''))) {
    return { status: 200, path: found.packed.path, headers: { ...common, 'Content-Type': found.type, 'Content-Encoding': 'gzip', 'Content-Length': found.packed.size, Vary: 'Accept-Encoding' } };
  }
  return { plain: true, headers: { ...common, ...(found.packed ? { Vary: 'Accept-Encoding' } : {}) } };
}

/** Просмотрщик для страницы: свой код, без чужих сайтов. */
export const script = modelPage.script;

/** Что показать о модели — для своей страницы и для предложения заказчику (proposals.js); ссылки нет — null. */
export function view(id) {
  const m = links.alive(id);
  if (!m) return null;
  const shot = file(id, 'jpg'), web = file(id, 'glb');
  return { id, title: m.title, lang: languageOf(m.lang), kind: m.kind, until: links.until(m), size: m.metres ?? null, usdz: m.size,
    poster: shot ? jpegSize(fs.readFileSync(shot.path)) ?? {} : null, glb: web?.size ?? null, box: web ? m.glb?.box ?? null : null };
}
/** Своя ли это живая ссылка: чужую модель к предложению не приложить. */
export const isOwn = (id, installId) => links.alive(id)?.owner === ownerTag(installId);

/** Страница ссылки и её заголовки; ссылки нет — null. */
export function open(id, nonce = newNonce()) {
  const model = view(id);
  if (!model) return null;
  const body = modelPage.page(model, { base: publicURL(), nonce, seen: seenScript(`/m/${id}`, nonce) });
  return { body, headers: pageHeaders(nonce) };
}
export const page = (id) => open(id)?.body ?? null;

/** Убрать просроченные и держать общий объём не больше лимита (link-kit.overflow). */
export function enforceCap() {
  let entries = [];
  try {
    entries = fs.readdirSync(dir()).filter(validId).map((id) => {
      const folder = path.join(dir(), id);
      // Записи ещё нет — модель сейчас загружается: по времени папки, чтобы её не убрали на полпути.
      const createdAt = Date.parse(links.raw(id)?.createdAt) || fs.statSync(folder).mtimeMs;
      const size = fs.readdirSync(folder).reduce((sum, name) => sum + (fs.statSync(path.join(folder, name), { throwIfNoEntry: false })?.size ?? 0), 0);
      return { folder, at: createdAt, size, owner: links.raw(id)?.owner ?? id };
    });
  } catch { return; }
  const now = Date.now();
  const old = entries.filter((e) => now - e.at > DAYS * 86_400_000), fresh = entries.filter((e) => now - e.at <= DAYS * 86_400_000);
  for (const e of [...old, ...overflow(fresh, capBytes())]) fs.rmSync(e.folder, { recursive: true, force: true });
}

/** Для тестов. */
export function reset() { recent.clear(); recentGLB.clear(); sent.clear(); }
