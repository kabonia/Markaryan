// «Ссылка мастеру»: хозяин объекта даёт мастеру ссылку /b/<ключ>, и мастер прямо из браузера телефона, без приложения и
// регистрации, видит свои работы и замечания, присылает фото и сообщения, отмечает «Готово, принимайте» и «Исправил».
//
// Ссылка — на одного мастера одного объекта; ключ — 22 случайных знака (≈128 бит). Содержимое присылает приложение и
// обновляет само: только работы, задачи и замечания этого мастера, размеры и материалы — без денег и чужих данных.
// Ответы мастера — события по порядку номеров. Приложение просит «всё после номера N»; этим же подтверждает, что
// записало всё до N. Слова оно забирает и в фоне, а фото — когда его откроют: до какого номера забраны и они, говорит
// отдельно (`got`), и до этого сервер их не удаляет. Повтор запроса (связь оборвалась) ничего не задваивает: у каждой
// отправки свой номер от телефона.
//
// Хранится в DATA_DIR/crew/<ключ>/: link.json, in/ — фото мастера, out/ — картинки для него.
// Сроки: фото мастера удаляются через PHOTO_DAYS после того, как приложение их забрало; закрытая ссылка — сразу и целиком;
// забытая (приложение не приходило за ней IDLE_DAYS) — тоже целиком. Место на диске: CREW_CAP_MB на всех (6000),
// CREW_MIN_FREE_MB — сколько оставить свободным (1024). Страница — crew/page.js, её слова — crew/texts.js.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { cleanJpeg } from './crew/jpeg.js';
import { days, language } from './crew/texts.js';
import * as pages from './crew/page.js';
import * as speech from './crew/translate.js';

const DAY = 86_400_000;
export const IDLE_DAYS = 60;
export const PHOTO_DAYS = 7;
export const MAX_PHOTO = 3_000_000;
export const MAX_PICTURE = 1_500_000;
export const LIMITS = {
  /** Живых ссылок на одну установку приложения и новых за сутки. */
  links: 60, linksPerDay: 60,
  /** Фото в одной отправке; отправок и фото по одной ссылке за сутки. */
  photos: 10, sendsPerDay: 60, photosPerDay: 200,
  /** Место одной ссылки и одной установки, байт. */
  linkBytes: 250_000_000, ownerBytes: 1_000_000_000,
  /** Сколько событий помнит ссылка. */
  events: 400,
};
const megabytes = (name, fallback) => { const n = Number(process.env[name] || fallback); return (Number.isFinite(n) && n >= 0 ? n : fallback) * 1024 * 1024; };
const capBytes = () => megabytes('CREW_CAP_MB', 6000);
const minFreeBytes = () => megabytes('CREW_MIN_FREE_MB', 1024);

// Без похожих знаков (0 и O, 1, l и I): ключ можно продиктовать, и мессенджер не оборвёт ссылку на дефисе в конце.
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';
const KEY = /^[A-HJ-NP-Za-km-np-z2-9]{22}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PICTURE = /^[0-9a-z-]{8,64}$/;

const newKey = () => Array.from({ length: 22 }, () => ALPHABET[crypto.randomInt(ALPHABET.length)]).join('');
/** Хозяин — хеш номера установки, а не сам номер; у всех ссылок приложения он считается одинаково (model-shares.js). */
const ownerOf = (installId) => crypto.createHash('sha256').update(`model-owner:${installId}`).digest('hex').slice(0, 32);
/** Номер объекта: UUID — заглавными, как его шлёт приложение. */
const objectOf = (value) => { const text = line(value, 64); return UUID.test(text.toLowerCase()) ? text.toUpperCase() : text; };
const iso = (time) => new Date(time).toISOString();
const uuid = (value) => { const id = String(value ?? '').toLowerCase(); return UUID.test(id) ? id : ''; };
/** Обрезать по длине, не разрубив последний знак из двух частей (эмодзи). */
const cut = (text, max) => text.slice(0, max).replace(/[\ud800-\udbff]$/, '');
const line = (value, max) => cut(String(value ?? '').replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').trim(), max);
const words = (value, max) => cut(String(value ?? '').replace(/\r\n?/g, '\n').replace(/[\u0000-\u0009\u000b-\u001f\u007f\u2028\u2029]/g, ' ').replace(/\n{3,}/g, '\n\n').trim(), max);
const list = (value, max) => (Array.isArray(value) ? value.slice(0, max) : []);
const day = (value) => (/^\d{4}-\d{2}-\d{2}$/.test(String(value ?? '')) && !Number.isNaN(Date.parse(`${value}T00:00:00Z`)) ? String(value) : '');
const count = (value, max = Number.MAX_SAFE_INTEGER) => { const n = Math.floor(Number(value)); return Number.isFinite(n) && n > 0 ? Math.min(n, max) : 0; };
const closedError = () => new ApiError(404, 'Ссылка закрыта.', { code: 'closed' });

// ---------- диск ----------

const root = () => path.join(config.dataDir, 'crew');
const folder = (id) => path.join(root(), id);
const photoFile = (id, photo) => path.join(folder(id), 'in', `${photo}.jpg`);
const pictureFile = (id, picture) => path.join(folder(id), 'out', `${picture}.jpg`);

function load(id) {
  try {
    const link = JSON.parse(fs.readFileSync(path.join(folder(id), 'link.json'), 'utf8'));
    return link && link.id === id && Array.isArray(link.events) ? link : null;
  } catch { return null; }
}
function save(link) {
  const file = path.join(folder(link.id), 'link.json');
  fs.mkdirSync(folder(link.id), { recursive: true });
  fs.writeFileSync(`${file}.tmp`, JSON.stringify(link));
  fs.renameSync(`${file}.tmp`, file);
  known().set(link.id, note(link));
}
function erase(id) {
  fs.rmSync(folder(id), { recursive: true, force: true });
  known().delete(id);
}

const sizeOf = (link) => [...Object.values(link.photos), ...Object.values(link.pictures)].reduce((sum, file) => sum + (file.bytes || 0), 0);
const note = (link) => ({
  owner: link.owner, object: link.object, master: link.master, touchedAt: Date.parse(link.touchedAt), closed: Boolean(link.closedAt), closesAt: link.closesAt ? Date.parse(link.closesAt) : 0,
  bytes: sizeOf(link), title: [link.content.name, link.content.title].filter(Boolean).join(' · '),
  waiting: link.events.filter((e) => !e.got && e.kind !== 'undo').length, cameAt: link.cameAt || '',
  /** Есть незабранные слова мастера на другом языке. */
  foreign: Boolean(link.pick && link.pick !== link.content.lang && link.events.some(untold)),
});
/** Слова мастера ещё не переведены: не вышло с трёх раз — уходят как есть. */
const untold = (e) => !e.got && !e.own && !e.same && (e.tried || 0) < 3 && Boolean(e.text || e.needs);

/** Указатель ссылок: чья и сколько занимает. С диска собирается один раз, дальше меняется вместе с записями. */
let index = null;
let indexRoot = null;
function known() {
  if (index && indexRoot === root()) return index;
  indexRoot = root();
  index = new Map();
  let names = [];
  try { names = fs.readdirSync(root()); } catch { /* ссылок ещё не было */ }
  for (const id of names) {
    const link = KEY.test(id) ? load(id) : null;
    if (link) index.set(id, note(link));
  }
  return index;
}
const expired = (touchedAt, now) => !(now - touchedAt <= IDLE_DAYS * DAY);
/** День, до которого пустил хозяин, прошёл. */
const due = (n, now) => Boolean(n.closesAt) && now >= n.closesAt;

/** Живая ссылка или null: неверный ключ, закрыта, срок вышел. */
function open(id, now = Date.now()) {
  const found = KEY.test(String(id)) ? known().get(id) : null;
  if (!found || found.closed || expired(found.touchedAt, now)) return null;
  const link = load(id);
  // Срок вышел — закрываем сами; что мастер успел прислать, приложение ещё заберёт.
  if (link && due(found, now)) { shutLink(link, now); return null; }
  return link;
}
/** Своя ссылка установки; чужая и закрытая — одно и то же «нет». */
function own(owner, id, now) {
  const link = open(id, now);
  return link && link.owner === owner ? link : null;
}
/** Закрытая ссылка, у которой остались незабранные ответы: приложение их ещё получит, а страница уже не открывается. */
function leftover(owner, id) {
  const found = KEY.test(String(id)) ? known().get(id) : null;
  return found?.closed && found.owner === owner ? load(id) : null;
}
const ownIds = (owner, now) => [...known()].filter(([, n]) => n.owner === owner && !n.closed && !expired(n.touchedAt, now) && !due(n, now)).map(([id]) => id);

// ---------- частота ----------

const windows = new Map();
/** Не чаще `limit` раз за `ms` (по адресу или установке). */
function allow(key, limit, ms, now = Date.now()) {
  const w = windows.get(key);
  if (w && now - w.at < w.ms) { w.count += 1; return w.count <= limit; }
  if (windows.size > 20_000) for (const [k, old] of windows) if (now - old.at >= old.ms) windows.delete(k);
  if (windows.size > 50_000) windows.clear();
  windows.set(key, { at: now, ms, count: 1 });
  return true;
}
function calm(key, limit, ms, now) {
  if (!allow(key, limit, ms, now)) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy', retryable: true });
}

// ---------- место ----------

/** Есть ли место для ещё одного файла; если общий объём вышел за предел — сначала уходят уже доставленные фото. */
function makeRoom(link, bytes, now) {
  const notes = [...known().values()];
  const total = notes.reduce((sum, n) => sum + n.bytes, 0);
  if (sizeOf(link) + bytes > LIMITS.linkBytes) return false;
  if (notes.reduce((sum, n) => sum + (n.owner === link.owner ? n.bytes : 0), 0) + bytes > LIMITS.ownerBytes) return false;
  const over = total + bytes - capBytes();
  if (over > 0) {
    const freed = dropDelivered(over, now);
    if (freed < over && freed + dropLoose(over - freed, now) < over) return false;
  }
  try {
    fs.mkdirSync(root(), { recursive: true });
    const disk = fs.statfsSync(root());
    if (disk.bavail * disk.bsize - bytes < minFreeBytes()) return false;
  } catch { /* система не говорит, сколько свободно, — хватит своих пределов */ }
  return true;
}
let nothingToDrop = 0;
/** Убрать доставленные фото, самые старые первыми, пока не освободится `need` байт. Возвращает, сколько освободилось. */
function dropDelivered(need, now) {
  // Убирать нечего — не перечитываем все ссылки на каждое следующее фото.
  if (now - nothingToDrop < 60_000) return 0;
  const found = [];
  for (const id of known().keys()) {
    const link = load(id);
    for (const event of link?.events || []) {
      if (event.got && event.photos.some((p) => link.photos[p])) found.push({ id, n: event.n, got: Date.parse(event.got) });
    }
  }
  let freed = 0;
  for (const item of found.sort((a, b) => a.got - b.got)) {
    if (freed >= need) break;
    const link = load(item.id);
    const event = link?.events.find((e) => e.n === item.n);
    if (!event) continue;
    const before = sizeOf(link);
    forgetPhotos(link, event.photos);
    freed += before - sizeOf(link);
    save(link);
  }
  if (!freed) nothingToDrop = now;
  if (freed) console.log(`[crew] место: удалено доставленных фото на ${Math.round(freed / 1_048_576)} МБ (${iso(now).slice(0, 10)})`);
  return freed;
}
let looseAt = 0;
/** Места всё ещё нет — убрать фото, которые загрузили, но за час так и не отправили. Возвращает, сколько освободилось. */
function dropLoose(need, now) {
  if (now - looseAt < 60_000) return 0;
  let freed = 0;
  for (const id of [...known().keys()]) {
    if (freed >= need) break;
    const link = load(id), loose = Object.entries(link?.photos || {}).filter(([, p]) => !p.n && now - Date.parse(p.at) > 3_600_000).map(([name]) => name);
    if (!loose.length) continue;
    const before = sizeOf(link);
    forgetPhotos(link, loose);
    freed += before - sizeOf(link);
    save(link);
  }
  if (!freed) looseAt = now;
  return freed;
}
const volumes = new Map();
/** Сколько фото за сутки принимаем с одного адреса: место одно на всех, и выдуманные ссылки не должны его занять. */
function volume(ip, bytes, now) {
  const w = volumes.get(ip), mine = w && now - w.at < DAY ? w : { at: now, bytes: 0 };
  if (mine.bytes + bytes > megabytes('CREW_ADDRESS_MB', 1000)) throw new ApiError(429, 'Из этой сети сегодня пришло очень много фото. Попробуйте завтра.', { code: 'limit' });
  mine.bytes += bytes;
  if (volumes.size > 20_000) for (const [key, old] of volumes) if (now - old.at >= DAY) volumes.delete(key);
  volumes.set(ip, mine);
}
function forgetPhotos(link, ids) {
  for (const id of ids) {
    if (!link.photos[id]) continue;
    fs.rmSync(photoFile(link.id, id), { force: true });
    delete link.photos[id];
  }
}

// ---------- содержимое от приложения ----------

const JOB_STATES = new Set(['todo', 'sent', 'done', 'back']);
const stateFrom = (value) => (JOB_STATES.has(value) ? value : 'todo');

/** Что присылает приложение. Берём только известные поля, с пределами: лишнее (например, суммы) на страницу не попадёт. */
function content(body, old) {
  const next = {
    title: line(body?.title, 120), name: line(body?.name, 80), lang: body?.lang === undefined && old ? old.lang : language(body?.lang),
    jobs: list(body?.jobs, 80).map((j) => ({
      id: uuid(j?.id), kind: j?.kind === 'task' ? 'task' : 'work', title: line(j?.title, 160), place: line(j?.place, 80),
      from: day(j?.from), to: day(j?.to), state: stateFrom(j?.state), note: words(j?.note, 500), size: line(j?.size, 200), photo: picture(j?.photo),
    })).filter((j) => j.id && j.title),
    fixes: list(body?.fixes, 120).map((f) => ({
      id: uuid(f?.id), number: count(f?.number, 100_000), title: line(f?.title, 200), room: line(f?.room, 80), place: line(f?.place, 120),
      detail: words(f?.detail, 800), due: day(f?.due), state: stateFrom(f?.state), note: words(f?.note, 500),
      photo: picture(f?.photo), back: picture(f?.back),
    })).filter((f) => f.id && f.title),
    rooms: list(body?.rooms, 40).map((r) => ({ name: line(r?.name, 80), line: line(r?.line, 200), photo: picture(r?.photo) })).filter((r) => r.name || r.line),
    materials: list(body?.materials, 120).map((m) => line(m, 200)).filter(Boolean),
    /** Важное сверху страницы: «Срок по договору — 12 января». */
    notice: words(body?.notice, 300),
    // До какого номера приложение учло ответы, когда собирало это содержимое, и какие отчёты хозяин уже посмотрел.
    seen: count(body?.seen), looked: count(body?.looked),
  };
  // Обновляет другой телефон хозяина: фото «было» на нём нет — оставляем прежние.
  if (body?.keepPhotos === true) for (const job of next.jobs) job.photo ||= old?.jobs?.find((j) => j.id === job.id)?.photo || '';
  if (!next.title) next.title = old?.title || '';
  if (!next.name) next.name = old?.name || '';
  return next;
}
const picture = (value) => { const id = String(value ?? '').toLowerCase(); return PICTURE.test(id) ? id : ''; };
const wanted = (c) => [...new Set([...c.jobs.map((j) => j.photo), ...c.fixes.flatMap((f) => [f.photo, f.back]), ...c.rooms.map((r) => r.photo)].filter(Boolean))];

/** Ссылка глазами приложения. */
function summary(link) {
  return {
    id: link.id, url: `${(process.env.PUBLIC_URL || '').replace(/\/$/, '')}/b/${link.id}`, object: link.object, master: link.master,
    title: link.content.title, name: link.content.name, lang: link.content.lang, createdAt: link.createdAt,
    openedAt: link.opened?.last || null, firstOpenedAt: link.opened?.first || null, opens: link.opened?.count || 0,
    last: link.last, saved: link.acked, until: iso(Date.parse(link.touchedAt) + IDLE_DAYS * DAY), closesAt: link.closesAt || null,
  };
}
const eventForApp = (link, e) => ({
  n: e.n, id: e.id, kind: e.kind, at: e.at, job: e.job || null, fix: e.fix || null, title: e.title || '', text: e.own?.text || e.text || '', needs: e.own?.needs || e.needs || '',
  // Мастер писал на своём языке: рядом с переводом — его слова.
  ...(e.own ? { said: [e.text, e.needs].filter(Boolean).join('\n') } : {}),
  photos: e.photos.map((id) => ({ id, bytes: link.photos[id]?.bytes || 0, gone: !link.photos[id] })),
});
const answer = (link) => ({ link: summary(link), need: wanted(link.content).filter((id) => !link.pictures[id]) });

/** Приложение было на связи: срок ссылки отсчитывается от этого дня (пишем не чаще раза в полсуток). */
function touch(link, now) {
  if (now - Date.parse(link.touchedAt) < DAY / 2) return false;
  link.touchedAt = iso(now);
  return true;
}

/** Новая ссылка; на того же мастера того же объекта — та же самая: повтор запроса второй не заводит. */
export function create(installId, body, ip = '', now = Date.now()) {
  const owner = ownerOf(installId);
  calm(`make:${owner}`, 60, 600_000, now);
  const object = objectOf(body?.object), master = line(body?.master, 120);
  if (!object || !master) throw new ApiError(400, 'Не указан объект или мастер.');
  const mine = ownIds(owner, now);
  const same = mine.find((id) => known().get(id).object === object && known().get(id).master === master);
  if (same) return { ...update(installId, same, body, now), again: true };
  if (mine.length >= LIMITS.links) throw new ApiError(429, `Открыто уже ${LIMITS.links} ссылок. Закройте те, что не нужны.`);
  if (!allow(`new:${owner}`, LIMITS.linksPerDay, DAY, now) || !allow(`new:${ip}`, LIMITS.linksPerDay * 5, DAY, now)) {
    throw new ApiError(429, 'Сегодня сделано слишком много ссылок. Попробуйте завтра.');
  }
  const next = content(body);
  if (!next.title || !next.name) throw new ApiError(400, 'Не указан объект или мастер.');
  let id;
  do { id = newKey(); } while (known().has(id));
  const link = {
    id, owner, object, master, createdAt: iso(now), touchedAt: iso(now), content: { ...next, seen: 0, looked: 0 },
    opened: null, last: 0, acked: 0, events: [], photos: {}, pictures: {}, day: { date: '', sends: 0, photos: 0 },
  };
  save(link);
  return answer(link);
}

/** Работы и замечания поменялись. Картинки, которых больше нет в содержимом, удаляются сразу. */
export function update(installId, id, body, now = Date.now()) {
  const owner = ownerOf(installId);
  calm(`put:${owner}`, 240, 600_000, now);
  const link = own(owner, id, now);
  if (!link) throw closedError();
  const next = content(body, link.content);
  link.content = { ...next, seen: Math.min(next.seen, link.last), looked: Math.min(next.looked, link.last) };
  const keep = new Set(wanted(link.content));
  for (const old of Object.keys(link.pictures)) {
    if (keep.has(old)) continue;
    fs.rmSync(pictureFile(id, old), { force: true });
    delete link.pictures[old];
  }
  link.touchedAt = iso(now);
  save(link);
  return answer(link);
}

/** Картинка для мастера: фото замечания «было», план комнаты. Только те, на которые ссылается содержимое. */
export function addPicture(installId, id, name, buffer, now = Date.now()) {
  const owner = ownerOf(installId);
  calm(`put:${owner}`, 240, 600_000, now);
  const link = own(owner, id, now);
  if (!link) throw closedError();
  const key = picture(name);
  if (!key || !wanted(link.content).includes(key)) throw new ApiError(409, 'Эта картинка странице не нужна.', { code: 'unneeded' });
  const jpeg = cleanJpeg(buffer);
  if (!jpeg || jpeg.data.length > MAX_PICTURE) throw new ApiError(400, 'Нужна картинка JPEG до 1,5 МБ.', { code: 'photo' });
  if (!makeRoom(link, jpeg.data.length, now)) throw new ApiError(503, 'Сейчас картинку не сохранить. Попробуйте позже.', { code: 'busy', retryable: true });
  // Пока освобождали место, запись этой ссылки могла измениться.
  const fresh = own(owner, id, now) || link;
  fs.mkdirSync(path.dirname(pictureFile(id, key)), { recursive: true });
  fs.writeFileSync(pictureFile(id, key), jpeg.data);
  fresh.pictures[key] = { bytes: jpeg.data.length, w: jpeg.width, h: jpeg.height };
  save(fresh);
  return { ok: true, need: wanted(fresh.content).filter((p) => !fresh.pictures[p]) };
}

/** Свои живые ссылки. */
export function all(installId, now = Date.now()) {
  const owner = ownerOf(installId);
  calm(`sync:${owner}`, 300, 600_000, now);
  return { links: ownIds(owner, now).map((id) => load(id)).filter(Boolean).map(summary).sort((a, b) => b.createdAt.localeCompare(a.createdAt)) };
}

/**
 * Забрать новое по нескольким ссылкам сразу: { links: [{ id, after, got }] } → по каждой её состояние и события после
 * `after` — номера, до которого приложение всё уже записало. `got` — до какого номера у него и фото (не сказано — значит,
 * до того же): эти события считаются доставленными, фото остальных ждут.
 */
export function sync(installId, body, now = Date.now()) {
  const owner = ownerOf(installId);
  calm(`sync:${owner}`, 300, 600_000, now);
  const out = [], asked = new Set();
  for (const want of list(body?.links, LIMITS.links * 2)) {
    const id = String(want?.id ?? '').slice(0, 64);
    if (asked.has(id)) continue;
    asked.add(id);
    const after = count(want?.after, 1_000_000_000);
    const got = want?.got === undefined || want?.got === null ? after : Math.min(after, count(want.got));
    const link = own(owner, id, now);
    if (!link) {
      // Закрыли, а мастер успел прислать: последнее отдаём, и только когда забрали и фото, удаляем совсем.
      const left = leftover(owner, id), last = left ? left.events.filter((e) => e.n > after) : [];
      if (left && !left.events.some((e) => e.n > got)) erase(id);
      out.push({ id, closed: true, ...(last.length ? { events: last.slice(0, 50).map((e) => eventForApp(left, e)), more: last.length > 50 } : {}) });
      continue;
    }
    let changed = touch(link, now);
    // Данные сервера вернули из старой копии: номера продолжаются с того, что приложение уже видело.
    if (after > link.last) { link.last = after; changed = true; }
    for (const event of link.events) if (event.n <= got && !event.got) { event.got = iso(now); changed = true; }
    if (got > link.acked) { link.acked = got; changed = true; }
    if (changed) save(link);
    const fresh = link.events.filter((e) => e.n > after);
    out.push({ ...summary(link), events: fresh.slice(0, 50).map((e) => eventForApp(link, e)), more: fresh.length > 50 });
  }
  return { links: out, others: ownIds(owner, now).filter((id) => !asked.has(id)).map((id) => load(id)).filter(Boolean).map(summary) };
}

/**
 * Для общего «что нового»: ссылки этой установки, по которым мастер прислал новое после `since` (мс) и приложение его ещё
 * не забрало. Из указателя, без чтения с диска; сами ответы приложение возьмёт через sync.
 */
export function news(installId, since = 0) {
  const owner = ownerOf(installId);
  return [...known()].filter(([, n]) => n.owner === owner && n.waiting && Date.parse(n.cameAt) > since)
    .map(([id, n]) => ({ kind: 'crew', id, title: n.title, at: n.cameAt, count: n.waiting, object: n.object }));
}

/** Фото мастера для приложения. */
export function photo(installId, id, name, now = Date.now()) {
  const link = own(ownerOf(installId), id, now) || leftover(ownerOf(installId), id);
  return link ? photoOf(link, name) : null;
}
function photoOf(link, name) {
  const key = uuid(name);
  if (!key || !link.photos[key]) return null;
  try { return fs.readFileSync(photoFile(link.id, key)); } catch { return null; }
}

/**
 * Закрыть ссылку: всё удаляется сразу. `through` — до какого номера приложение всё забрало: мастер успел прислать ещё —
 * ответ «сначала заберите», чтобы его фото не пропали. Закрыть закрытую — не ошибка.
 */
export function close(installId, id, through, now = Date.now()) {
  const link = own(ownerOf(installId), id, now);
  if (!link) return { ok: true, closed: true };
  if (through !== undefined && through !== null && link.events.some((e) => e.n > count(through))) {
    throw new ApiError(409, 'Мастер только что прислал новое — сначала заберите его.', { code: 'more' });
  }
  erase(link.id);
  return { ok: true, closed: true };
}

/** Гость вошёл в аккаунт: ссылки его мастерам — аккаунта. */
export function moveInstall(from, to) {
  const was = ownerOf(from), owner = ownerOf(to);
  for (const id of [...known()].filter(([, n]) => n.owner === was).map(([id]) => id)) {
    const link = load(id);
    if (link) save({ ...link, owner });
  }
}

/** «Удалить данные»: всё, что ссылки хранят по этой установке. Возвращает, сколько ссылок; `dry` — только посчитать. */
export function forgetInstall(installId, { dry = false } = {}) {
  const owner = ownerOf(installId);
  const mine = [...known()].filter(([, n]) => n.owner === owner).map(([id]) => id);
  if (!dry) mine.forEach(erase);
  return mine.length;
}

/** Закрыть сразу, без вопросов: содержимое и доставленное удаляются, незабранные ответы ждут приложение ещё PHOTO_DAYS. */
function shut(id, now = Date.now()) {
  const link = open(id, now);
  if (link) shutLink(link, now);
}
function shutLink(link, now) {
  const { id } = link;
  const left = link.events.filter((e) => !e.got);
  if (!left.length) { erase(id); return; }
  const keep = new Set(left.flatMap((e) => e.photos));
  forgetPhotos(link, Object.keys(link.photos).filter((p) => !keep.has(p)));
  for (const old of Object.keys(link.pictures)) fs.rmSync(pictureFile(id, old), { force: true });
  save({ ...link, said: undefined, content: content({}, { ...link.content, title: '', name: '' }), events: left, pictures: {}, closedAt: iso(now) });
}

/**
 * Ссылки этого вида для списка «Кто видит объект» — по одной записи, как у остальных ссылок: номера, чья и о чём, жива ли,
 * закрыть. Хозяин не назвал день — срока нет (`until` — null): ссылка живёт, пока приложение за ней приходит.
 */
export const links = {
  ids: () => [...known().keys()],
  raw: (id) => { const link = load(id); return link && { owner: link.owner, object: link.object, createdAt: link.createdAt, ...(link.closedAt ? { closedAt: link.closedAt } : {}) }; },
  alive: (id) => {
    const link = open(id);
    return link && { owner: link.owner, object: link.object, title: link.content.title, to: link.content.name, createdAt: link.createdAt, opens: link.opened?.count || 0, openedAt: link.opened?.last || null, closesAt: link.closesAt || null };
  },
  closed: (id) => Boolean(known().get(id)?.closed),
  until: (meta) => meta?.closesAt || null,
  limit(id, closesAt) {
    const link = open(id);
    if (link) save({ ...link, closesAt: closesAt || undefined });
  },
  // Открытия считает сама страница (hello).
  opened() {},
  close: (id) => shut(id),
};

// ---------- мастер ----------

/** Состояние работы или замечания с учётом того, что мастер прислал, а приложение ещё не учло. */
function stateNow(link, key, id, base) {
  for (let i = link.events.length - 1; i >= 0; i -= 1) {
    const e = link.events[i];
    if (e.n <= link.content.seen) break;
    if (e[key] !== id) continue;
    if (e.kind === 'undo') return base === 'sent' ? 'todo' : base;
    if (e.kind === 'done' || e.kind === 'fixed') return base === 'done' ? base : 'sent';
  }
  return base;
}

/** Язык мастера: выбрал сам — он, нет — язык ссылки. */
const spoken = (link) => link.pick || link.content.lang;
/** Строка на языке мастера; перевода ещё нет — как написал хозяин. */
const sayer = (link) => (link.pick && link.pick !== link.content.lang ? (text) => (text && link.said?.[link.pick]?.[text]) || text : (text) => text);
/** Всё, что на странице написал хозяин. */
const written = (c) => [...new Set([c.notice, ...c.jobs.flatMap((j) => [j.title, j.place, j.note, j.size]), ...c.fixes.flatMap((f) => [f.title, f.room, f.place, f.detail, f.note]),
  ...c.rooms.flatMap((r) => [r.name, r.line]), ...c.materials].filter(Boolean))];

/** Перевести то, чего на языке мастера ещё нет. Повтор и новая правка хозяина переводят только новое. */
function translateFor(id) {
  const key = `${id}:${open(id)?.pick ?? ''}`;
  if (!translating.has(key)) translating.set(key, translateNow(id).finally(() => translating.delete(key)));
  return translating.get(key);
}
/** Перевод ещё идёт, а страницу открыли снова — ждём его же, а не заказываем второй. */
const translating = new Map();
/** Знаков перевода в сутки на одну ссылку: предел всего сервера одна ссылка не выберет. */
const LINK_CHARS = 60_000;
async function translateNow(id) {
  const link = open(id);
  if (!link?.pick || link.pick === link.content.lang) return;
  const lang = link.pick, have = link.said?.[lang] || {}, all = written(link.content), missing = all.filter((text) => !have[text]).slice(0, 200);
  if (!missing.length) return;
  const size = missing.join('').length, day = today(link, Date.now());
  if ((day.words || 0) + size > LINK_CHARS) return;
  day.words = (day.words || 0) + size;
  save(link);
  const done = await speech.translate(missing, lang);
  // Пока переводили, хозяин мог поправить страницу: берём свежую запись и храним только то, что на ней есть.
  const fresh = open(id);
  if (fresh?.pick !== lang) return;
  const next = { ...(fresh.said?.[lang] || {}) };
  missing.forEach((text, i) => { if (done[i]) next[text] = done[i]; });
  const alive = new Set(written(fresh.content));
  fresh.said = { [lang]: Object.fromEntries(Object.entries(next).filter(([text]) => alive.has(text))) };
  save(fresh);
}

/** Слова мастера — на язык хозяина, до того как приложение их заберёт. Не вышло — уйдут как есть. */
async function translateBack(id) {
  const link = open(id);
  if (!link?.pick || link.pick === link.content.lang) return;
  const waiting = link.events.filter(untold).slice(-20);
  if (!waiting.length) return;
  const done = await speech.translate(waiting.flatMap((e) => [e.text || '-', e.needs || '-']), link.content.lang);
  const fresh = open(id);
  if (!fresh) return;
  waiting.forEach((e, i) => {
    const event = fresh.events.find((x) => x.n === e.n), text = done[i * 2], needs = done[i * 2 + 1];
    // Мастер написал на языке хозяина — перевод тот же, и второй строки не нужно.
    if (!event) return;
    if (!(e.text ? text : needs)) event.tried = (event.tried || 0) + 1;
    else if (text !== e.text || (e.needs && needs !== e.needs)) event.own = { text: e.text ? text : '', needs: e.needs ? needs || e.needs : '' };
    else event.same = true;
  });
  save(fresh);
}
const within = (work, ms) => Promise.race([work.catch((error) => console.warn('[crew] перевод:', error.message)), new Promise((done) => { setTimeout(done, ms).unref?.(); })]);

/** Мастер выбрал язык. Слова страницы и задачи переводим до ответа: откроется сразу на нём. */
async function choose(link, lang) {
  if (!speech.known(lang)) throw new ApiError(400, 'Такого языка нет.', { code: 'bad' });
  if (!(await speech.prepare(lang))) throw new ApiError(503, 'Сейчас не переводится. Попробуйте позже.', { code: 'busy', retryable: true });
  const fresh = open(link.id);
  if (!fresh) throw closedError();
  fresh.pick = lang;
  save(fresh);
  await within(translateFor(link.id), 25_000);
  return { ok: true };
}

/** Всё, что нужно странице. Без ключа, номеров установки и того, чего мастеру видеть не нужно. */
function stateOf(link) {
  const c = link.content, say = sayer(link), lang = spoken(link);
  const shown = (id) => (id && link.pictures[id] ? id : '');
  const jobs = c.jobs.map((j) => ({
    id: j.id, title: say(j.title), place: say(j.place), when: j.from ? days(lang, j.from, j.to) : '', from: j.from, to: j.to, toText: days(lang, '', j.to), state: stateNow(link, 'job', j.id, j.state), note: say(j.note),
    size: say(j.size || ''), photo: shown(j.photo),
  }));
  const fixes = c.fixes.map((f) => ({
    id: f.id, number: f.number, title: say(f.title), where: [say(f.room), say(f.place)].filter(Boolean).join(', '), detail: say(f.detail), due: f.due, dueText: days(lang, '', f.due),
    state: stateNow(link, 'fix', f.id, f.state), note: say(f.note), photo: shown(f.photo), back: shown(f.back),
  }));
  const level = (e) => {
    if (e.job || e.fix) { const item = (e.job ? jobs : fixes).find((x) => x.id === (e.job || e.fix)); if (item?.state === 'done') return 3; }
    if (e.kind === 'report' && e.n <= c.looked) return 2;
    return e.got ? 1 : 0;
  };
  // «Готово», которое мастер сам отменил, в списке присланного не нужно.
  const undone = (e) => (e.kind === 'done' || e.kind === 'fixed') && link.events.some((u) => u.kind === 'undo' && u.n > e.n && (u.job || u.fix) === (e.job || e.fix));
  const sent = link.events.filter((e) => e.kind !== 'undo' && !undone(e)).slice(-40).reverse()
    .map((e) => ({ id: e.id, kind: e.kind, title: e.title || '', text: e.text || '', needs: e.needs || '', at: Date.parse(e.at), photos: e.photos.map((p) => (link.photos[p] ? p : '')), level: level(e) }));
  return { lang, base: c.lang, title: c.title, name: c.name, notice: say(c.notice || ''), jobs, fixes, rooms: c.rooms.map((r) => ({ name: say(r.name), line: say(r.line), photo: shown(r.photo) })), materials: c.materials.map(say), sent, max: LIMITS.photos, keep: PHOTO_DAYS };
}

/** Страница открылась в настоящем браузере: превью в мессенджерах скриптов не запускает и сюда не приходит. */
function hello(link, now) {
  const last = link.opened ? Date.parse(link.opened.last) : 0;
  if (now - last > 60_000) {
    // Ушёл и вернулся через полчаса — это новое открытие, а не та же страница.
    link.opened = { first: link.opened?.first || iso(now), last: iso(now), count: (link.opened?.count || 0) + (now - last > 1_800_000 ? 1 : 0) };
    save(link);
  }
  return { state: stateOf(link) };
}

function today(link, now) {
  const date = iso(now).slice(0, 10);
  if (link.day?.date !== date) link.day = { date, sends: 0, photos: 0 };
  return link.day;
}

function takePhoto(link, name, buffer, now) {
  const key = uuid(name);
  if (!key) throw new ApiError(400, 'Неверный номер фото.', { code: 'photo' });
  // Тот же снимок ещё раз: связь оборвалась после того, как он дошёл.
  if (link.photos[key]) return { ok: true };
  if (today(link, now).photos >= LIMITS.photosPerDay) throw new ApiError(429, 'Сегодня уже очень много фото.', { code: 'limit' });
  const jpeg = cleanJpeg(buffer);
  if (!jpeg) throw new ApiError(400, 'Это не фото JPEG.', { code: 'photo' });
  if (!makeRoom(link, jpeg.data.length, now)) throw new ApiError(503, 'Сейчас фото не сохранить. Попробуйте позже.', { code: 'busy', retryable: true });
  const fresh = open(link.id, now);
  if (!fresh) throw closedError();
  fs.mkdirSync(path.dirname(photoFile(link.id, key)), { recursive: true });
  fs.writeFileSync(photoFile(link.id, key), jpeg.data);
  fresh.photos[key] = { at: iso(now), bytes: jpeg.data.length, w: jpeg.width, h: jpeg.height };
  today(fresh, now).photos += 1;
  save(fresh);
  return { ok: true };
}

const KINDS = new Set(['report', 'done', 'fixed', 'undo']);

/** Отправка мастера: отчёт, «Готово», «Исправил» или отмена. Повтор с тем же номером — тот же ответ, без второй записи. */
function send(link, body, now) {
  const id = uuid(body?.id);
  const kind = String(body?.kind ?? '');
  if (!id || !KINDS.has(kind)) throw new ApiError(400, 'Неверный формат запроса.', { code: 'bad' });
  const known = link.events.find((e) => e.id === id);
  if (known) return { n: known.n, state: stateOf(link) };
  const event = { n: 0, id, kind, photos: [] };
  if (kind === 'done' || (kind === 'undo' && body.job)) event.job = uuid(body.job);
  if (kind === 'fixed' || (kind === 'undo' && !body.job)) event.fix = uuid(body.fix);
  if (kind !== 'report' && !event.job && !event.fix) throw new ApiError(400, 'Неверный формат запроса.', { code: 'bad' });
  const item = event.job ? link.content.jobs.find((j) => j.id === event.job) : link.content.fixes.find((f) => f.id === event.fix);
  // Работу могли убрать, пока мастер был без связи: название — то, что он видел.
  if (kind !== 'report') event.title = item ? [item.title, item.place].filter(Boolean).join(', ') : line(body.title, 240);
  if (kind !== 'undo') {
    event.text = words(body.text, 2000);
    if (kind === 'report') event.needs = words(body.needs, 1000);
    event.photos = [...new Set(list(body.photos, LIMITS.photos + 1).map(uuid).filter(Boolean))];
    if (event.photos.length > LIMITS.photos) throw new ApiError(400, `За один раз — до ${LIMITS.photos} фото.`, { code: 'many' });
    if (kind === 'report' && !event.text && !event.needs && !event.photos.length) throw new ApiError(400, 'Пустое сообщение.', { code: 'empty' });
    // Каких фото у сервера нет (уборка, обрыв) — телефон пришлёт их ещё раз и повторит отправку.
    const missing = event.photos.filter((p) => !link.photos[p]);
    if (missing.length) return { missing };
  }
  const waiting = link.events.filter((e) => !e.got).length;
  if (today(link, now).sends >= LIMITS.sendsPerDay || waiting >= LIMITS.events) throw new ApiError(429, 'Сегодня отправлено очень много.', { code: 'limit' });
  // Время — когда мастер нажал «Отправить», даже если связь появилась через час. Часам телефона не верим: он говорит,
  // сколько прошло, а не который час.
  event.at = iso(now - Math.min(Math.max(0, Number(body.ago) || 0), 7 * DAY));
  link.last += 1;
  link.cameAt = iso(now);
  event.n = link.last;
  for (const p of event.photos) link.photos[p].n = event.n;
  link.events.push(event);
  while (link.events.length > LIMITS.events) {
    const old = link.events.findIndex((e) => e.got);
    if (old < 0) break;
    forgetPhotos(link, link.events[old].photos);
    link.events.splice(old, 1);
  }
  link.day.sends += 1;
  save(link);
  return { n: event.n, state: stateOf(link) };
}

// ---------- маршруты ----------

const jpegHeaders = (length) => ({
  'Content-Type': 'image/jpeg', 'Content-Length': length, 'Cache-Control': 'private, max-age=604800, immutable',
  'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex, nofollow, noarchive', 'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "default-src 'none'", 'Cross-Origin-Resource-Policy': 'same-origin',
});
function json(res, body) {
  const data = JSON.stringify(body);
  res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(data), 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex, nofollow, noarchive', 'Referrer-Policy': 'no-referrer' });
  res.end(data);
  return true;
}
function html(res, status, page) {
  res.writeHead(status, { ...pages.headers(), 'Content-Length': Buffer.byteLength(page) });
  res.end(page);
  return true;
}

/** Страница мастера и его ответы: /b/<ключ>…, без токена приложения. true — запрос наш и на него ответили. */
export async function route(req, res, url, { ip = '', readBody, readRaw }) {
  if (!url.pathname.startsWith('/b/')) return false;
  const reading = req.method === 'GET' || req.method === 'HEAD';
  // Мессенджер прихватил знак после ссылки («…/b/ключ.»): ведём на саму ссылку.
  const stuck = /^\/b\/([A-HJ-NP-Za-km-np-z2-9]{22})(?:\/|[^A-Za-z0-9/].*)$/.exec(url.pathname);
  if (stuck && reading) {
    res.writeHead(302, { Location: `/b/${stuck[1]}`, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    res.end();
    return true;
  }
  const [, id, action = '', name = ''] = /^\/b\/([^/]{1,64})(?:\/(hello|send|lang|p|i)(?:\/([0-9a-zA-Z-]{8,64})(?:\.jpg)?)?)?$/.exec(url.pathname) || [];
  const now = Date.now();
  // Неизвестные ключи — со счётом.
  const link = id && open(id, now);
  if (!link) {
    if (!allow(`miss:${ip}`, 120, 600_000, now)) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy' });
    if (reading && !action) return html(res, 404, pages.closedPage(req.headers['accept-language']));
    throw closedError();
  }
  if (reading && !action) return html(res, 200, pages.page(`/b/${link.id}`, stateOf(link), now));
  if (reading && (action === 'p' || action === 'i')) {
    const data = action === 'p' ? photoOf(link, name) : pictureOf(link, name);
    if (!data) throw new ApiError(404, 'Этого фото уже нет.', { code: 'gone' });
    res.writeHead(200, jpegHeaders(data.length));
    res.end(data);
    return true;
  }
  if (req.method === 'POST') {
    calm(`post:${ip}`, 900, 600_000, now);
    calm(`link:${id}`, 400, 600_000, now);
    if (action === 'hello') {
      // Хозяин дописал новое — переводим, пока мастер смотрит на прежнее.
      if (link.pick) {
        speech.prepare(link.pick).catch(() => {});
        await within(translateFor(link.id), 12_000);
      }
      return json(res, hello(open(id) || fail(closedError()), Date.now()));
    }
    if (action === 'lang') {
      calm(`lang:${id}`, 20, 600_000, now);
      const body = await readBody(req, 1024);
      return json(res, await choose(link, String(body?.lang ?? '')));
    }
    if (action === 'p' && name) {
      // Слишком большое — говорим сразу, не дожидаясь всего файла.
      if (Number(req.headers['content-length']) > MAX_PHOTO) throw new ApiError(413, 'Слишком большое фото.', { code: 'big' });
      const data = await readRaw(req, MAX_PHOTO);
      volume(ip, data.length, now);
      return json(res, takePhoto(open(id) || fail(closedError()), name, data, Date.now()));
    }
    if (action === 'send') {
      const body = await readBody(req, 32 * 1024);
      return json(res, send(open(id) || fail(closedError()), body, Date.now()));
    }
  }
  throw new ApiError(404, 'Не найдено.', { code: 'bad' });
}
const fail = (error) => { throw error; };
function pictureOf(link, name) {
  const key = picture(name);
  if (!key || !link.pictures[key]) return null;
  try { return fs.readFileSync(pictureFile(link.id, key)); } catch { return null; }
}

/** Ссылки приложения: /v1/crew… (токен и установка уже проверены). */
export async function api(req, res, url, { installId, ip = '', send: reply, readBody, readRaw }) {
  const at = url.pathname;
  if (at === '/v1/crew') {
    if (req.method === 'GET') return reply(res, 200, all(installId));
    if (req.method === 'POST') return reply(res, 200, create(installId, await readBody(req, 512 * 1024), ip));
  }
  if (at === '/v1/crew/sync' && req.method === 'POST') {
    const body = await readBody(req, 64 * 1024), owner = ownerOf(installId);
    // Слова мастера на чужом языке — перевести до ответа; не успели — уйдут как есть.
    const foreign = list(body?.links, LIMITS.links * 2).map((l) => String(l?.id ?? '')).filter((id) => known().get(id)?.owner === owner && known().get(id)?.foreign);
    if (foreign.length) await within(Promise.all(foreign.map(translateBack)), 9_000);
    return reply(res, 200, sync(installId, body));
  }
  const [, id, part, name] = /^\/v1\/crew\/([A-Za-z0-9]{22})(?:\/(pictures|photos)\/([0-9a-zA-Z-]{8,64}))?$/.exec(at) || [];
  if (id && !part && req.method === 'PUT') return reply(res, 200, update(installId, id, await readBody(req, 512 * 1024)));
  if (id && !part && req.method === 'DELETE') return reply(res, 200, close(installId, id, url.searchParams.get('through')));
  if (id && part === 'pictures' && req.method === 'PUT') return reply(res, 200, addPicture(installId, id, name, await readRaw(req, MAX_PICTURE)));
  if (id && part === 'photos' && req.method === 'GET') {
    const data = photo(installId, id, name);
    if (!data) throw new ApiError(404, 'Этого фото на сервере уже нет.', { code: 'gone' });
    res.writeHead(200, jpegHeaders(data.length));
    return res.end(data);
  }
  return reply(res, 404, { error: 'Не найдено' });
}

// ---------- уборка ----------

/** Забытые ссылки — целиком; доставленные фото — через PHOTO_DAYS; загруженные, но так и не отправленные — через трое суток. */
export function sweep(now = Date.now()) {
  const done = { links: 0, photos: 0 };
  let names = [];
  try { names = fs.readdirSync(root()); } catch { return done; }
  for (const id of names) {
    if (!KEY.test(id)) continue;
    const link = load(id);
    if (!link) {
      // Запись есть, но не прочиталась — не трогаем: вдруг это сбой чтения, а не мусор. Нет записи — папку оставил
      // запрос, оборванный посреди работы: даём ей сутки.
      if (fs.existsSync(path.join(folder(id), 'link.json'))) { console.warn('[crew] запись не прочиталась', id.slice(0, 4)); continue; }
      try { if (now - fs.statSync(folder(id)).mtimeMs > DAY) erase(id); } catch { /* уже нет */ }
      continue;
    }
    if (!link.closedAt && due(note(link), now)) { shutLink(link, now); done.links += 1; continue; }
    if (expired(Date.parse(link.touchedAt), now) || (link.closedAt && now - Date.parse(link.closedAt) > PHOTO_DAYS * DAY)) { erase(id); done.links += 1; continue; }
    const old = link.events.filter((e) => e.got && now - Date.parse(e.got) > PHOTO_DAYS * DAY).flatMap((e) => e.photos);
    for (const [name, info] of Object.entries(link.photos)) if (!info.n && now - Date.parse(info.at) > 3 * DAY) old.push(name);
    const gone = old.filter((name) => link.photos[name]);
    if (gone.length) { forgetPhotos(link, gone); done.photos += gone.length; save(link); }
    // Файлы, о которых запись не знает (сервер остановили между файлом и записью).
    for (const [sub, known] of [['in', link.photos], ['out', link.pictures]]) {
      let files = [];
      try { files = fs.readdirSync(path.join(folder(id), sub)); } catch { continue; }
      for (const file of files) {
        if (known[file.replace(/\.jpg$/, '')]) continue;
        const full = path.join(folder(id), sub, file);
        try { if (now - fs.statSync(full).mtimeMs > DAY) fs.rmSync(full, { force: true }); } catch { /* уже нет */ }
      }
    }
  }
  return done;
}

/** Для тестов. */
export function reset() { index = null; indexRoot = null; nothingToDrop = 0; looseAt = 0; windows.clear(); volumes.clear(); }
