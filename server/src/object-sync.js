// Совместный доступ к объекту: владелец публикует объект → получает код (8 знаков); супруг или прораб открывает
// объект по коду на своём iPhone; дальше оба синхронизируют правки. Версии: запись с устаревшей версией → 409
// (conflict) с текущим объектом, приложение сливает правки и отправляет снова. DATA_DIR/objects/<code>.json, до 5 МБ.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const dir = () => path.join(config.dataDir, 'objects');
const file = (code) => path.join(dir(), `${code}.json`);
const valid = (code) => typeof code === 'string' && /^[A-HJ-NP-Z2-9]{8}$/.test(code);

function read(code) {
  if (!valid(code)) throw new ApiError(404, 'Неверный код объекта.');
  try { return JSON.parse(fs.readFileSync(file(code), 'utf8')); } catch { throw new ApiError(404, 'Объект с таким кодом не найден.'); }
}
function write(code, entry) {
  fs.mkdirSync(dir(), { recursive: true });
  fs.writeFileSync(`${file(code)}.tmp`, JSON.stringify(entry));
  fs.renameSync(`${file(code)}.tmp`, file(code));
}
function checkWorkspace(workspace) {
  if (!workspace || typeof workspace !== 'object' || typeof workspace.id !== 'string') throw new ApiError(400, 'Нет объекта.');
  if (Buffer.byteLength(JSON.stringify(workspace)) > 5_000_000) throw new ApiError(413, 'Объект слишком большой для совместного доступа.');
}

// Указатель «установка + объект → код»: повторное «Поделиться» тем же объектом отдаёт прежний код,
// а не плодит копии по 5 МБ; не больше MAX_PER_OWNER общих объектов на установку.
const MAX_PER_OWNER = 30;
const KEEP_DAYS = 365;
const indexFile = () => path.join(dir(), 'index.json');
let index = null;
let indexDir = null;
function loadIndex() {
  if (index && indexDir === dir()) return index;
  indexDir = dir();
  try { index = JSON.parse(fs.readFileSync(indexFile(), 'utf8')); } catch { index = {}; }
  return index;
}
function saveIndex() {
  fs.mkdirSync(dir(), { recursive: true });
  fs.writeFileSync(`${indexFile()}.tmp`, JSON.stringify(index));
  fs.renameSync(`${indexFile()}.tmp`, indexFile());
}
function forget(code) {
  const map = loadIndex();
  for (const [key, value] of Object.entries(map)) if (value === code) delete map[key];
  saveIndex();
}

export function share(installId, body) {
  checkWorkspace(body?.workspace);
  const map = loadIndex();
  const key = `${installId}:${body.workspace.id}`;
  const known = map[key];
  if (known && fs.existsSync(file(known))) {
    const entry = read(known);
    // Тот же код и текущая версия; данные на сервере не затираются — правки участников сольются обычной синхронизацией.
    if (entry.owner === installId) return { code: known, version: entry.version };
  }
  const mine = Object.entries(map).filter(([k, v]) => k.startsWith(`${installId}:`) && fs.existsSync(file(v))).length;
  if (mine >= MAX_PER_OWNER) throw new ApiError(429, `Совместный доступ открыт уже для ${MAX_PER_OWNER} объектов. Закройте доступ к старым объектам, чтобы поделиться новым.`);
  let code;
  do { code = Array.from(crypto.randomBytes(8), (b) => ALPHABET[b % ALPHABET.length]).join(''); } while (fs.existsSync(file(code)));
  const entry = { code, version: 1, workspace: body.workspace, owner: installId, members: [installId], updatedAt: new Date().toISOString(), updatedBy: installId };
  write(code, entry);
  map[key] = code;
  saveIndex();
  return { code, version: 1 };
}

/** Объекты, которые никто не открывал и не менял год, удаляются (раз в сутки). */
export function cleanup(now = Date.now()) {
  let removed = 0;
  let names = [];
  try { names = fs.readdirSync(dir()); } catch { return 0; }
  for (const name of names) {
    if (!/^[A-HJ-NP-Z2-9]{8}\.json$/.test(name)) continue;
    const full = path.join(dir(), name);
    try {
      if (now - fs.statSync(full).mtimeMs > KEEP_DAYS * 86_400_000) { fs.rmSync(full, { force: true }); forget(name.slice(0, 8)); removed += 1; }
    } catch { /* следующий */ }
  }
  return removed;
}

export function get(installId, code) {
  const entry = read(code);
  if (!entry.members.includes(installId)) {
    if (entry.members.length >= 10) throw new ApiError(403, 'К объекту уже подключено 10 человек.');
    entry.members.push(installId);
    write(code, entry);
  }
  return { code, version: entry.version, workspace: entry.workspace, updatedAt: entry.updatedAt, members: entry.members.length, owner: entry.owner === installId };
}

export function put(installId, code, body) {
  const entry = read(code);
  if (!entry.members.includes(installId)) throw new ApiError(403, 'Сначала откройте объект по коду.');
  checkWorkspace(body?.workspace);
  // Объект изменили на другом iPhone: отдаём текущий — приложение сливает правки и отправляет снова.
  if (Number(body?.baseVersion) !== entry.version) return { code, conflict: true, version: entry.version, workspace: entry.workspace };
  entry.version += 1;
  entry.workspace = body.workspace;
  entry.updatedAt = new Date().toISOString();
  entry.updatedBy = installId;
  write(code, entry);
  return { code, version: entry.version, updatedAt: entry.updatedAt };
}

export function leave(installId, code) {
  const entry = read(code);
  if (entry.owner === installId) { fs.rmSync(file(code), { force: true }); forget(code); return { ok: true, deleted: true }; }
  entry.members = entry.members.filter((m) => m !== installId);
  write(code, entry);
  return { ok: true };
}

/** Удаление аккаунта: свои общие объекты — удалить, в чужих — выйти из участников. */
export function forgetInstall(installId) {
  if (!fs.existsSync(dir())) return 0;
  let n = 0;
  for (const f of fs.readdirSync(dir())) {
    if (!/^[A-Z0-9]{8}\.json$/.test(f)) continue;
    const code = f.slice(0, 8);
    let entry; try { entry = JSON.parse(fs.readFileSync(file(code), 'utf8')); } catch { continue; }
    if (entry.owner === installId) { fs.rmSync(file(code), { force: true }); forget(code); n += 1; continue; }
    if (Array.isArray(entry.members) && entry.members.includes(installId)) {
      entry.members = entry.members.filter((m) => m !== installId);
      if (entry.updatedBy === installId) entry.updatedBy = 'deleted';
      fs.writeFileSync(file(code), JSON.stringify(entry)); n += 1;
    }
  }
  return n;
}
