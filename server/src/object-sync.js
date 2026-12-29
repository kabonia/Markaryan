// Совместный доступ к объекту: хозяин публикует объект → получает код (8 знаков); супруг или прораб открывает
// объект по коду на своём iPhone; дальше оба синхронизируют правки. Версии: запись с устаревшей версией → 409
// (conflict) с текущим объектом, приложение сливает правки и отправляет снова. DATA_DIR/objects/<code>.json, до 5 МБ.
//
// Кто видит объект: у каждого участника короткая метка, имя (вписывает сам, по желанию) и время последнего входа —
// номера установок наружу не уходят. Хозяин закрывает доступ одному или всем и меняет код. Код сменили — своих
// участников прежний код пускает по‑прежнему (их телефоны узнают новый сами), новых — уже нет. Доступ бывает и на время: в
// названный день он закрывается сам. Кто и когда что поправил, сервер помнит по отметкам правок объекта: только чья правка и
// какой записи, без содержимого.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { config } from './config.js';
import { ApiError, dayOf } from './util.js';

const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const dir = () => path.join(config.dataDir, 'objects');
const file = (code) => path.join(dir(), `${code}.json`);
/**
 * Отметка вместо объекта: доступ закрыт (`closedAt`) или код сменился (`movedTo`). Лежит под своим именем: версия сервера,
 * которая отметок не знает, после отката видит «такого кода нет», а не объект без полей.
 */
const note = (code) => path.join(dir(), `${code}.note`);
const valid = (code) => typeof code === 'string' && /^[A-HJ-NP-Z2-9]{8}$/.test(code);
/** Участников вместе с хозяином. */
const MAX_PEOPLE = 10;
/** Чаще раза в минуту «был сейчас» не переписываем: запись объекта — до 5 МБ. */
const SEEN_STEP = 60_000;
/** Сколько прежних кодов помнить: участник, который не заходил столько смен, спросит новый. */
const OLD_CODES = 50;

const notFound = () => new ApiError(404, 'Объект с таким кодом не найден.', { code: 'not_found' });
const closedForAll = () => new ApiError(410, 'Хозяин закрыл доступ к этому объекту.', { code: 'closed' });
const outOfTime = () => new ApiError(403, 'Время доступа к этому объекту вышло. Попросите у хозяина новый код.', { code: 'removed', why: 'expired' });
const closedForYou = () => new ApiError(403, 'Хозяин закрыл вам доступ к этому объекту.', { code: 'removed' });
const codeChanged = () => new ApiError(403, 'Хозяин сменил код. Попросите у него новый.', { code: 'code_changed' });

/** Объект или отметка под этим кодом; null — такого нет. Диск не ответил или файл не дописан — «попробуйте позже», а не «доступ закрыт». */
function stored(code) {
  for (const place of [file(code), note(code)]) {
    let text;
    try { text = fs.readFileSync(place, 'utf8'); } catch (error) {
      if (error.code === 'ENOENT') continue;
      throw new ApiError(503, 'Объект сейчас не открывается. Попробуйте через минуту.', { retryable: true });
    }
    try { return JSON.parse(text); } catch { throw new ApiError(503, 'Объект сейчас не открывается. Попробуйте через минуту.', { retryable: true }); }
  }
  return null;
}
function save(code, value) {
  fs.mkdirSync(dir(), { recursive: true });
  fs.writeFileSync(`${file(code)}.tmp`, JSON.stringify(value));
  fs.renameSync(`${file(code)}.tmp`, file(code));
}
/** Отметка на месте объекта: сначала она, потом сам объект уходит. */
function mark(code, value) {
  fs.writeFileSync(`${note(code)}.tmp`, JSON.stringify(value));
  fs.renameSync(`${note(code)}.tmp`, note(code));
  fs.rmSync(file(code), { force: true });
}
/** Код занят: под ним объект или отметка. */
const occupied = (code) => fs.existsSync(file(code)) || fs.existsSync(note(code));

/**
 * Объект по коду — нынешнему или прежнему (`stale`). `dirty` — участники вошли до того, как сервер стал их вести, и метки
 * выданы только что: их нужно записать, иначе в следующий раз они будут другими.
 */
function open(code) {
  if (!valid(code)) throw new ApiError(404, 'Неверный код объекта.', { code: 'not_found' });
  let entry = stored(code);
  const stale = Boolean(entry?.movedTo);
  if (stale) entry = stored(entry.movedTo);
  if (!entry || entry.movedTo) throw notFound();
  if (entry.closedAt) throw closedForAll();
  const dirty = entry.members.some((m) => !entry.people?.[m]);
  for (const install of entry.members) person(entry, install);
  if (expire(entry)) return { entry, stale: true, dirty: false };
  return { entry, stale, dirty };
}

/** Чей день прошёл — тем доступ закрыт, и код сменился: по старому они не вернутся. true — кто‑то вышел. */
function expire(entry, now = Date.now()) {
  const over = entry.members.filter((m) => m !== entry.owner && entry.people[m].until && Date.parse(entry.people[m].until) <= now);
  if (!over.length) return false;
  for (const install of over) dismiss(entry, install, 'expired');
  changeCode(entry);
  return true;
}

function checkWorkspace(workspace) {
  if (!workspace || typeof workspace !== 'object' || typeof workspace.id !== 'string') throw new ApiError(400, 'Нет объекта.');
  if (Buffer.byteLength(JSON.stringify(workspace)) > 5_000_000) throw new ApiError(413, 'Объект слишком большой для совместного доступа.');
}
const sameObject = (a, b) => String(a ?? '').toUpperCase() === String(b ?? '').toUpperCase();

// ---------- указатель «установка + объект → код» ----------
// Повторное «Поделиться» тем же объектом отдаёт прежний код, а не плодит копии по 5 МБ; не больше MAX_PER_OWNER общих
// объектов на установку. Ключ «установка:объект» — свой объект, «~установка:объект» — чужой, открытый по коду.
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
/** Код `from` закрыт (`to` не задан) или сменился на `to`. */
function reindex(from, to = null) {
  const map = loadIndex();
  let changed = false;
  for (const [key, value] of Object.entries(map)) {
    if (value !== from) continue;
    if (to) map[key] = to; else delete map[key];
    changed = true;
  }
  if (changed) saveIndex();
}
const indexKey = (entry, installId) => `${entry.owner === installId ? '' : '~'}${installId}:${entry.workspace.id}`;
function track(entry, installId) {
  const map = loadIndex();
  const key = indexKey(entry, installId);
  if (map[key] === entry.code) return;
  map[key] = entry.code;
  saveIndex();
}
function untrack(entry, installId) {
  const map = loadIndex();
  const key = indexKey(entry, installId);
  if (map[key] !== entry.code) return;
  delete map[key];
  saveIndex();
}

// ---------- участники ----------

/** Имя для других участников: одной строкой, без невидимых знаков, до 40 знаков. */
export const cleanName = (value) => Array.from(String(value ?? '')
  .replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]/g, ' ').replace(/\s+/g, ' ').trim())
  .slice(0, 40).join('').trim();

function newLabel(entry) {
  const taken = new Set([...Object.values(entry.people || {}), ...Object.values(entry.former || {})].map((p) => p.id));
  let id;
  do { id = crypto.randomBytes(6).toString('base64url'); } while (taken.has(id));
  return id;
}

/** Запись участника. Кто вошёл до того, как сервер стал их вести, получает метку сейчас — когда он вошёл, неизвестно. */
function person(entry, installId) {
  entry.people ||= {};
  return entry.people[installId] ||= { id: newLabel(entry), name: '', joinedAt: null, seenAt: entry.updatedBy === installId ? entry.updatedAt : null };
}

/** Участник обратился к объекту: отметить время (и имя, если прислал). true — запись изменилась. */
function seen(entry, installId, { name, now = Date.now() } = {}) {
  const me = person(entry, installId);
  let changed = false;
  if (!me.seenAt || now - Date.parse(me.seenAt) >= SEEN_STEP) { me.seenAt = new Date(now).toISOString(); changed = true; }
  if (typeof name === 'string' && cleanName(name) !== me.name) { me.name = cleanName(name); changed = true; }
  return changed;
}

function welcome(entry, installId) {
  if (entry.members.length >= MAX_PEOPLE) throw new ApiError(403, `К объекту уже подключено ${MAX_PEOPLE} человек.`, { code: 'full' });
  const before = entry.former?.[installId];
  if (before) delete entry.former[installId];
  entry.members.push(installId);
  const me = person(entry, installId);
  me.joinedAt = new Date().toISOString();
  if (before?.name) me.name = before.name;
}

/** Больше не участник: `removed` — закрыл хозяин, `left` — вышел сам. Его ссылки хозяин по‑прежнему видит и закроет. */
function dismiss(entry, installId, why) {
  const was = person(entry, installId);
  entry.members = entry.members.filter((m) => m !== installId);
  delete entry.people[installId];
  entry.former = Object.fromEntries([...Object.entries(entry.former || {}), [installId, { id: was.id, name: was.name, at: new Date().toISOString(), why }]].slice(-50));
  untrack(entry, installId);
}

/** Участник ли — иначе понятный отказ. Объект чужому не отдаётся ни чтением, ни ответом о конфликте версий. */
function requireMember(entry, installId, stale) {
  if (entry.members.includes(installId)) return;
  if (entry.former?.[installId]?.why === 'removed') throw closedForYou();
  if (entry.former?.[installId]?.why === 'expired') throw outOfTime();
  if (stale) throw codeChanged();
  throw new ApiError(403, 'Сначала откройте объект по коду.', { code: 'not_member' });
}
function requireOwner(entry, installId) {
  if (entry.owner !== installId) throw new ApiError(403, 'Закрыть доступ и сменить код может только хозяин объекта.', { code: 'not_owner' });
}

/** Кто видит объект — глазами этого участника: хозяин первым, дальше в порядке входа. */
function view(entry, installId) {
  const people = entry.members.map((install) => {
    const p = entry.people[install];
    return { id: p.id, name: p.name, owner: install === entry.owner, me: install === installId, joinedAt: p.joinedAt, seenAt: p.seenAt, until: p.until || null };
  });
  people.sort((a, b) => Number(b.owner) - Number(a.owner) || String(a.joinedAt || '').localeCompare(String(b.joinedAt || '')));
  return { code: entry.code, owner: entry.owner === installId, max: MAX_PEOPLE, people, log: history(entry, installId) };
}

// ---------- кто что поправил ----------

const LOG = 80, LOG_KEYS = 24;
/** Записи объекта, у которых отметка правки или удаления стала новее: «task:…», «plan:…»; удалённые — с минусом. */
export function changed(before, after) {
  const news = (part) => {
    const old = before?.[part] ?? {}, now = after?.[part] ?? {};
    return Object.keys(now).filter((key) => typeof now[key] === 'number' && !(now[key] <= (old[key] ?? -Infinity)));
  };
  return [...news('stamps'), ...news('deletedIDs').map((key) => `-${key}`)].filter((key) => /^[\w.:-]{1,90}$/.test(key));
}
function record(entry, installId, workspace) {
  const what = changed(entry.workspace, workspace);
  if (!what.length) return;
  entry.log = [...(entry.log || []), { v: entry.version + 1, by: person(entry, installId).id, at: new Date().toISOString(), what: what.slice(0, LOG_KEYS), more: Math.max(0, what.length - LOG_KEYS) }].slice(-LOG);
}
/** Правки после версии `since`, новые первыми: чья (короткая метка и имя), когда и каких записей. */
function history(entry, installId, since = 0) {
  const names = new Map([...Object.values(entry.former || {}), ...Object.values(entry.people || {})].map((p) => [p.id, p.name]));
  const me = entry.people[installId]?.id;
  return (entry.log || []).filter((item) => item.v > since).reverse()
    .map(({ v, by, at, what, more }) => ({ v, at, what, more, by: { id: by, name: names.get(by) || '', me: by === me, owner: by === entry.people[entry.owner]?.id } }));
}

// ---------- код ----------

function freshCode() {
  let code;
  do { code = Array.from(crypto.randomBytes(8), (b) => ALPHABET[b % ALPHABET.length]).join(''); } while (occupied(code));
  return code;
}

/** Новый код. Прежние коды ведут на новый — но только тех, кто уже участник. */
function changeCode(entry) {
  const from = entry.code;
  const codes = [...(entry.codes || []), from];
  entry.codes = codes.slice(-OLD_CODES);
  entry.code = freshCode();
  // Сначала объект под новым кодом, потом указатели: сбой посередине оставит рабочим прежний код, а не пустоту.
  save(entry.code, entry);
  for (const code of entry.codes) mark(code, { movedTo: entry.code });
  for (const code of codes.slice(0, -OLD_CODES)) fs.rmSync(note(code), { force: true });
  reindex(from, entry.code);
}

// ---------- для приложения ----------

/** `max` — сколько объектов помещается у этого человека: в аккаунте лежат копии всех его объектов, а не только общих. */
export function share(installId, body, { max = MAX_PER_OWNER } = {}) {
  checkWorkspace(body?.workspace);
  const map = loadIndex();
  const key = `${installId}:${body.workspace.id}`;
  let known = map[key] ? stored(map[key]) : null;
  if (known?.movedTo) known = stored(known.movedTo);
  if (known?.owner === installId) {
    // Тот же код и текущая версия; данные на сервере не затираются — правки участников сольются обычной синхронизацией.
    if (seen(known, installId, { name: body.name })) save(known.code, known);
    return { code: known.code, version: known.version };
  }
  const mine = Object.entries(map).filter(([k, v]) => k.startsWith(`${installId}:`) && fs.existsSync(file(v))).length;
  if (mine >= max) throw new ApiError(429, `Совместный доступ открыт уже для ${max} объектов. Закройте доступ к старым объектам, чтобы поделиться новым.`);
  const now = new Date().toISOString();
  const entry = { code: freshCode(), version: 1, workspace: body.workspace, owner: installId, members: [installId], updatedAt: now, updatedBy: installId };
  Object.assign(person(entry, installId), { name: cleanName(body.name), joinedAt: now, seenAt: now });
  save(entry.code, entry);
  track(entry, installId);
  return { code: entry.code, version: 1 };
}

/**
 * Объекты, которые никто не открывал и не менял год, удаляются (раз в сутки); с ними — их прежние коды. `keeps` — чьи хранятся
 * без срока: это копии объектов в аккаунте человека.
 */
export function cleanup(now = Date.now(), keeps = () => false) {
  let removed = 0;
  let names = [];
  try { names = fs.readdirSync(dir()); } catch { return 0; }
  for (const name of names) {
    const [, code, kind] = /^([A-HJ-NP-Z2-9]{8})\.(json|note)$/.exec(name) || [];
    if (!code) continue;
    const full = path.join(dir(), name);
    try {
      // Прежний код живёт, пока жив объект: участник, который давно не заходил, найдёт дорогу.
      const to = kind === 'note' ? JSON.parse(fs.readFileSync(full, 'utf8')).movedTo : null;
      if (to) { if (!occupied(to)) fs.rmSync(full, { force: true }); continue; }
      if (now - fs.statSync(full).mtimeMs > KEEP_DAYS * 86_400_000 && !(kind === 'json' && keeps(stored(code)?.owner))) { fs.rmSync(full, { force: true }); reindex(code); removed += 1; }
    } catch { /* следующий */ }
  }
  return removed;
}

const plain = (text) => String(text ?? '').trim().toLowerCase();
/**
 * Объект глазами участника. Пока объектом не поделились, под кодом лежит копия из аккаунта хозяина со всей его командой:
 * гостю — только отмеченные «Видно участникам объекта», без заметок, а в задачах — без имён и телефонов остальных.
 */
function shown(entry, installId) {
  const { workspace } = entry;
  if (entry.owner === installId || workspace.copyKind !== 'account') return workspace;
  const whole = Array.isArray(workspace.team) ? workspace.team : [];
  const team = whole.filter((m) => m?.shared === true).map(({ note: _, ...m }) => m);
  const open = new Set(team.map((m) => plain(m.name))), hidden = new Set(whole.filter((m) => m?.shared !== true).map((m) => plain(m?.name)).filter((name) => !open.has(name)));
  const tasks = (Array.isArray(workspace.tasks) ? workspace.tasks : []).map(({ assigneePhone: _, assigneeTelegram: __, ...task }) => (hidden.has(plain(task.assignee)) ? { ...task, assignee: '' } : task));
  return { ...workspace, copyKind: 'code', team, tasks };
}

/**
 * Открыть объект по коду: первый раз — войти. `since` — версия, которая у телефона уже есть: не изменилась — ответ без самого
 * объекта, изменилась — ещё и кто что поправил с тех пор.
 */
export function get(installId, code, since = null) {
  const { entry, stale, dirty } = open(code);
  let changed = dirty;
  if (!entry.members.includes(installId)) {
    if (stale) requireMember(entry, installId, stale);
    welcome(entry, installId);
    changed = true;
  }
  if (seen(entry, installId) || changed) save(entry.code, entry);
  track(entry, installId);
  const answer = {
    code: entry.code, version: entry.version, updatedAt: entry.updatedAt,
    members: entry.members.length, owner: entry.owner === installId, people: view(entry, installId).people,
  };
  if (since === null) return { ...answer, workspace: shown(entry, installId) };
  return Number(since) === entry.version ? answer : { ...answer, workspace: shown(entry, installId), log: history(entry, installId, Number(since) || 0) };
}

export function put(installId, code, body) {
  const { entry, stale } = open(code);
  requireMember(entry, installId, stale);
  checkWorkspace(body?.workspace);
  // Под этим кодом живёт один объект: другой (перепутанный код, чужая копия) его не затрёт.
  if (!sameObject(body.workspace.id, entry.workspace.id)) throw new ApiError(409, 'Под этим кодом другой объект. Откройте его по коду ещё раз.', { code: 'other_object' });
  // Объект изменили на другом iPhone: отдаём текущий — приложение сливает правки и отправляет снова.
  if (Number(body?.baseVersion) !== entry.version) return { code: entry.code, conflict: true, version: entry.version, workspace: shown(entry, installId), log: history(entry, installId, Number(body?.baseVersion) || 0) };
  // Прислали то же самое — версия прежняя: иначе два телефона, где ничего не меняют, гоняли бы объект по кругу.
  if (isDeepStrictEqual(body.workspace, entry.workspace)) {
    if (seen(entry, installId, { name: body.name })) save(entry.code, entry);
  } else {
    record(entry, installId, body.workspace);
    entry.version += 1;
    entry.workspace = body.workspace;
    entry.updatedAt = new Date().toISOString();
    entry.updatedBy = installId;
    seen(entry, installId, { name: body.name });
    save(entry.code, entry);
  }
  track(entry, installId);
  return { code: entry.code, version: entry.version, updatedAt: entry.updatedAt, members: entry.members.length };
}

/** Кто видит объект: имена, когда вошли и когда были. Видят все участники, закрывает только хозяин. */
export function people(installId, code) {
  const { entry, stale, dirty } = open(code);
  requireMember(entry, installId, stale);
  if (seen(entry, installId) || dirty) save(entry.code, entry);
  return view(entry, installId);
}

/** Как меня подписать для других участников; пусто — без имени. */
export function rename(installId, code, body) {
  const { entry, stale, dirty } = open(code);
  requireMember(entry, installId, stale);
  if (seen(entry, installId, { name: String(body?.name ?? '') }) || dirty) save(entry.code, entry);
  return view(entry, installId);
}

/**
 * Хозяин закрывает доступ участнику. Код меняется сам: по старому не вернётся ни он, ни тот, кому он его переслал;
 * остальные участники работают дальше. Повтор того же запроса (ответ потерялся) ничего больше не меняет.
 */
export function remove(installId, code, body) {
  const { entry, stale, dirty } = open(code);
  requireMember(entry, installId, stale);
  requireOwner(entry, installId);
  const label = String(body?.person ?? '');
  const target = entry.members.find((m) => entry.people[m].id === label);
  if (target === installId) throw new ApiError(400, 'Себе хозяин доступ не закрывает.');
  if (target) {
    dismiss(entry, target, 'removed');
    changeCode(entry);
  } else {
    if (dirty) save(entry.code, entry);
    const former = Object.values(entry.former || {}).some((p) => p.id === label);
    if (!former) throw new ApiError(404, 'Такого участника нет. Обновите список.', { code: 'no_person' });
  }
  return view(entry, installId);
}

/** «До пятницы»: в названный день доступ участника закроется сам. `until` пусто — без срока. */
export function limit(installId, code, body) {
  const { entry, stale } = open(code);
  requireMember(entry, installId, stale);
  requireOwner(entry, installId);
  const target = entry.members.find((m) => entry.people[m].id === String(body?.person ?? ''));
  if (!target) throw new ApiError(404, 'Такого участника нет. Обновите список.', { code: 'no_person' });
  if (target === installId) throw new ApiError(400, 'Хозяину срок не ставится.');
  const until = dayOf(body?.until);
  if (until) entry.people[target].until = until; else delete entry.people[target].until;
  save(entry.code, entry);
  return view(entry, installId);
}

/** «Сменить код»: участники остаются, новых пускает только новый код. Пришёл прежний код — смена уже сделана. */
export function renew(installId, code) {
  const { entry, stale, dirty } = open(code);
  requireMember(entry, installId, stale);
  requireOwner(entry, installId);
  if (!stale) changeCode(entry); else if (dirty) save(entry.code, entry);
  return view(entry, installId);
}

/** Вышли на всех телефонах: потерянный помнит коды своих объектов. Коды новые, участники остаются. Объекты — до 5 МБ, поэтому по одному. */
export async function renewAll(installId) {
  const mine = Object.entries(loadIndex()).filter(([key]) => key.startsWith(`${installId}:`)).map(([, code]) => code);
  for (const code of new Set(mine)) {
    await new Promise(setImmediate);
    try {
      const { entry } = open(code);
      if (entry.owner === installId) changeCode(entry);
    } catch { /* уже закрыт */ }
  }
}

/** Хозяин закрывает доступ всем — объект с сервера удаляется; участник — выходит из объекта. */
export function leave(installId, code) {
  const { entry } = open(code);
  if (entry.owner === installId) {
    // Без данных: только отметка, чтобы остальные увидели «хозяин закрыл доступ», а не «неверный код».
    mark(entry.code, { closedAt: new Date().toISOString() });
    reindex(entry.code);
    return { ok: true, deleted: true };
  }
  if (entry.members.includes(installId)) {
    dismiss(entry, installId, 'left');
    save(entry.code, entry);
  }
  return { ok: true };
}

/**
 * Установка уходит совсем (удалили аккаунт): свои объекты закрыть, из чужих выйти и не оставить там ни имени, ни номера.
 * `codes` — объекты, открытые на том телефоне: кто вошёл до того, как сервер стал вести указатель, в нём не записан.
 */
export function leaveAll(installId, codes = []) {
  const done = { closed: 0, left: 0 };
  const known = Object.entries(loadIndex()).filter(([key]) => key.startsWith(`${installId}:`) || key.startsWith(`~${installId}:`)).map(([, code]) => code);
  const told = (Array.isArray(codes) ? codes : []).filter(valid).slice(0, 200);
  for (const code of new Set([...known, ...told])) {
    try {
      const { entry } = open(code);
      if (entry.owner === installId) { leave(installId, code); done.closed += 1; continue; }
      if (!entry.members.includes(installId)) continue;
      dismiss(entry, installId, 'left');
      delete entry.former[installId];
      if (entry.updatedBy === installId) entry.updatedBy = null;
      save(entry.code, entry);
      done.left += 1;
    } catch { /* уже закрыт */ }
  }
  forgetKeys(installId);
  return done;
}

/**
 * Гость вошёл в аккаунт: он хозяин и участник тех же объектов, но под номером аккаунта. Был в объекте и гость, и аккаунт —
 * остаётся один человек.
 */
export function moveInstall(from, to) {
  const map = loadIndex(), mine = Object.keys(map).filter((key) => key.startsWith(`${from}:`) || key.startsWith(`~${from}:`));
  for (const code of new Set(mine.map((key) => map[key]))) {
    let entry;
    try { ({ entry } = open(code)); } catch { continue; } // уже закрыт
    const now = entry.people[to], was = entry.people[from];
    if (entry.owner === from) entry.owner = to;
    if (entry.updatedBy === from) entry.updatedBy = to;
    entry.members = [...new Set(entry.members.map((m) => (m === from ? to : m)))];
    delete entry.people[from];
    if (entry.members.includes(to)) entry.people[to] = { ...was, ...now, name: now?.name || was?.name || '' };
    if (entry.former?.[from]) { entry.former[to] ??= entry.former[from]; delete entry.former[from]; }
    save(entry.code, entry);
  }
  for (const key of mine) {
    const code = map[key], object = key.slice(key.indexOf(':') + 1), entry = stored(code);
    delete map[key];
    if (entry?.members) map[indexKey(entry, to)] = code; else map[`${key.startsWith('~') ? '~' : ''}${to}:${object}`] = code;
  }
  if (mine.length) saveIndex();
}

/** Для списка объектов аккаунта: сам объект — до 5 МБ, а нужны строчки. Файл не менялся — второй раз не читаем. */
const briefs = new Map(); // код → { stamp, brief }
function briefOf(code) {
  let at = code;
  if (!fs.existsSync(file(code))) at = stored(code)?.movedTo || code;
  const { mtimeMs, size } = fs.statSync(file(at)), stamp = `${mtimeMs}-${size}`, known = briefs.get(at);
  if (known?.stamp === stamp) return known.brief;
  const { entry } = open(at), { id, name, passport } = entry.workspace;
  const brief = { code: entry.code, id, name: cleanName(passport?.name || name), version: entry.version, owner: entry.owner, members: [...entry.members], updatedAt: entry.updatedAt };
  if (briefs.size > 20_000) briefs.clear();
  briefs.set(at, { stamp, brief });
  return brief;
}

/** Объекты этого человека на сервере: новый телефон открывает их после входа. Свои — первыми, свежие — выше. */
export function listOf(installId) {
  const map = loadIndex(), found = [];
  for (const code of new Set(Object.keys(map).filter((key) => key.startsWith(`${installId}:`) || key.startsWith(`~${installId}:`)).map((key) => map[key]))) {
    try {
      const { owner, members, ...brief } = briefOf(code);
      if (members.includes(installId)) found.push({ ...brief, owner: owner === installId, members: members.length });
    } catch { /* уже закрыт */ }
  }
  return found.sort((a, b) => Number(b.owner) - Number(a.owner) || String(b.updatedAt).localeCompare(String(a.updatedAt))).slice(0, 200);
}

/** Установка удалила свои данные: в указателе её больше нет. */
export function forgetKeys(installId) {
  const map = loadIndex(), mine = Object.keys(map).filter((key) => key.startsWith(`${installId}:`) || key.startsWith(`~${installId}:`));
  if (!mine.length) return;
  for (const key of mine) delete map[key];
  saveIndex();
}

/**
 * Для списка ссылок объекта (links.js): кто в нём участвует и участвовал. Только участнику и только если код — от этого
 * объекта; иначе null.
 */
export function insiders(installId, code, object) {
  const { entry, stale } = open(code);
  requireMember(entry, installId, stale);
  if (!sameObject(entry.workspace.id, object)) return null;
  const inside = entry.members.map((install) => ({ install, name: entry.people[install].name, gone: false }));
  const former = Object.entries(entry.former || {}).map(([install, p]) => ({ install, name: p.name, gone: true }));
  return { owner: entry.owner === installId, people: [...inside, ...former] };
}
