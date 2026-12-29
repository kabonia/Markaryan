// «Стройка без обмана», шаг 1–2: тендер по точной смете и рейтинг подрядчиков по замерам.
// Заказчик отправляет из приложения строки сметы (объёмы из 3D‑обмера/скана) → ссылка /t/<id> для подрядчиков.
// Подрядчик в браузере вписывает цену за единицу по каждой строке, сроки, гарантию и телефон → предложение у заказчика.
// Рыночные цены подрядчику не показываем (не подстраивался). После работ заказчик отправляет итог приёмки лидаром —
// у подрядчика появляется рейтинг «по замерам»: какая доля проверок в норме.
// Вид страниц — tender-pages.js.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { normalizePlace } from './market.js';
import * as phoneVerify from './phone-verify.js';
import { keepCopy, namesIn, readState, renewCopies, writeWhole } from './files.js';
import * as guard from './guard.js';
import * as pages from './tender-pages.js';
import { TEXTS, TRADE_KEYS, tradeTitle } from './tender-texts.js';
import { cleanJpeg } from './crew/jpeg.js';
import { objectId, openedNow, ownerTag, seenScript, validId } from './link-kit.js';

const dir = () => path.join(config.dataDir, 'tenders');
const contractorsFile = () => path.join(config.dataDir, 'contractors.json');
const { cleanText: clean, cleanLines } = guard;
const DAY = 86_400_000;
const base = () => (process.env.PUBLIC_URL || '').replace(/\/$/, '');

/** Отказ мастеру: `key` — слова из tender-texts.js, страница скажет их на своём языке; `message` — по‑русски, в журнал. */
function refuse(status, key, ...args) {
  let i = 0;
  return Object.assign(new ApiError(status, TEXTS.ru.errors[key].replace(/%s/g, () => args[i++] ?? '')), { page: { key, args } });
}

function readTender(id) {
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(id))) throw new ApiError(404, 'Тендер не найден.');
  try { return JSON.parse(fs.readFileSync(path.join(dir(), `${id}.json`), 'utf8')); } catch { throw new ApiError(404, 'Тендер не найден.'); }
}
/** Тендер для страницы мастера: ссылка старая или с ошибкой — понятный ответ, что делать. */
function anyTender(id) {
  try { return readTender(id); } catch { throw refuse(404, 'gone'); }
}
/** Язык ссылки — тот, на котором заказчик её сделал (ссылки прежних версий — русские); запроса нет — null. */
export function languageOf(id) {
  try { return readTender(id).lang ?? 'ru'; } catch { return null; }
}
/** То же, пока заказчик не закрыл запрос (`stoppedAt`). Полученные до этого предложения остаются у него. */
function openTender(id) {
  const t = anyTender(id);
  if (t.stoppedAt) throw Object.assign(refuse(410, 'closed'), { code: 'closed' });
  return t;
}
function writeTender(t) {
  fs.mkdirSync(dir(), { recursive: true });
  const f = path.join(dir(), `${t.id}.json`);
  fs.writeFileSync(`${f}.tmp`, JSON.stringify(t));
  fs.renameSync(`${f}.tmp`, f);
  owners().set(t.id, note(t));
}
// Чей тендер и когда пришла последняя цена: файлы читаются один раз после запуска, дальше указатель меняется вместе с ними.
const note = (t) => ({ owner: t.owner ?? null, at: Date.parse(t.createdAt) || 0, bidAt: Math.max(0, ...(t.bids || []).map((b) => Date.parse(b.at) || 0)) });
let ownerOf = null;
let ownerDir = null;
function owners() {
  if (ownerOf && ownerDir === dir()) return ownerOf;
  ownerOf = new Map(); ownerDir = dir();
  let names = [];
  try { names = fs.readdirSync(dir()); } catch { /* тендеров ещё нет */ }
  for (const name of names) {
    if (!/^[A-Za-z0-9_-]{12}\.json$/.test(name)) continue;
    try { ownerOf.set(name.slice(0, -5), note(JSON.parse(fs.readFileSync(path.join(dir(), name), 'utf8')))); } catch { /* битый файл пропускаем */ }
  }
  return ownerOf;
}
const mineOf = (installId) => [...owners()].filter(([, { owner }]) => owner === installId).map(([id]) => id);
// План и фото к запросу — рядом с ним и живут столько же; закрытому запросу они не нужны.
const pictureDir = (id) => path.join(dir(), 'pictures', id);
const dropPictures = (id) => fs.rmSync(pictureDir(id), { recursive: true, force: true });
function dropTender(id) {
  dropPictures(id);
  fs.rmSync(path.join(dir(), `${id}.json`), { force: true });
  owners().delete(id);
}
const MAX_ALL = () => Number(process.env.TENDERS_MAX || 50_000);
/** Запросов на сервере слишком много: сначала уходят удалённые и те, на которые за три месяца никто не ответил. */
function makeRoom(now = Date.now()) {
  if (owners().size < MAX_ALL()) return;
  for (const [id, t] of [...owners()]) if (!t.owner || (!t.bidAt && now - t.at > 90 * DAY)) dropTender(id);
  if (owners().size >= MAX_ALL()) throw new ApiError(503, 'Тендеры временно недоступны.', { retryable: true });
}
/** Заказчик удалил запрос: предложений и телефонов больше нет, а мастер по старой ссылке увидит, что запрос закрыт. */
const eraseTender = (id) => { writeTender({ id, stoppedAt: new Date().toISOString(), lang: languageOf(id) ?? undefined }); dropPictures(id); };

/** Закрыть запрос: полученное остаётся, план и фото мастерам больше не видны. */
function stopTender(t) {
  const next = { ...t, stoppedAt: new Date().toISOString(), pictures: undefined };
  writeTender(next);
  dropPictures(t.id);
  return next;
}

/** Мастера и их приёмки. `change` — собираемся записать: файл не читается — отказ, а не пустой каталог поверх него. */
function contractors({ change = false } = {}) {
  try { return readState(contractorsFile()).state; } catch (error) {
    console.error('[tenders] contractors.json', error.message);
    if (change) throw new ApiError(503, 'Рейтинг сейчас не записывается. Попробуйте позже.', { retryable: true });
    return {};
  }
}
/** Ссылки этого вида для «Кто видит объект» (links.js). Срока у запроса цен нет: он открыт, пока его не закроют. */
export const links = {
  ids: () => namesIn(dir()).filter((f) => f.endsWith('.json')).map((f) => f.slice(0, -5)).filter(validId),
  raw(id) {
    try { const t = readTender(id); return { ...t, owner: t.owner ? ownerTag(t.owner) : null }; } catch { return null; }
  },
  alive(id) { const t = links.raw(id); return t && !t.stoppedAt ? t : null; },
  closed: (id) => Boolean(links.raw(id)?.stoppedAt),
  until: () => null,
  opened(id, agent) {
    const t = readTender(id);
    const next = t.stoppedAt ? null : openedNow(t, agent);
    if (next) writeTender(next);
  },
  close(id) {
    const t = readTender(id);
    if (!t.stoppedAt) stopTender(t);
  },
};
function saveContractors(all) {
  fs.mkdirSync(config.dataDir, { recursive: true });
  keepCopy(contractorsFile());
  writeWhole(contractorsFile(), all);
}
/** Цифры телефона: 8XXXXXXXXXX и 9XXXXXXXXX (без кода страны) → 7XXXXXXXXXX — один подрядчик, один номер, один рейтинг. */
export const phoneDigits = (p) => String(p ?? '').replace(/\D/g, '').replace(/^8(\d{10})$/, '7$1').replace(/^(9\d{9})$/, '7$1');
/** Российский номер (7 + 10 цифр) или номер другой страны, набранный с «+» (вместе с кодом страны — 8–15 цифр). */
const validPhone = (raw, digits) => /^7\d{10}$/.test(digits) || (String(raw ?? '').trim().startsWith('+') && /^[1-689]\d{7,14}$/.test(digits));
/** «8 (916) 123‑45‑67» → «+79161234567»; не номер — null. */
export const phoneFrom = (raw) => { const digits = phoneDigits(raw); return validPhone(raw, digits) ? `+${digits}` : null; };
export const contractorId = (phone) => crypto.createHash('sha256').update(`smetapro-contractor:${phoneDigits(phone)}`).digest('base64url').slice(0, 12);

function ratingOf(c) {
  if (!c || !c.reviews?.length) return null;
  const checks = c.reviews.reduce((s, r) => s + r.checks, 0), ok = c.reviews.reduce((s, r) => s + r.ok, 0);
  return { objects: c.reviews.length, checks, ok, share: checks ? ok / checks : null, defects: c.reviews.reduce((s, r) => s + r.defects, 0) };
}

const MIN_CATALOG_CUSTOMERS = 2;
/** Сколько разных заказчиков приняли работу подрядчика (старые отзывы без отметки — по одному на тендер). */
function distinctCustomers(c) {
  // Только приёмки, которые сервер пересчитал сам (списком проверок).
  return new Set((c?.reviews || []).filter((r) => r.counted).map((r) => r.by || `tender:${r.tender}`)).size;
}

/** Чья приёмка — хешем: сам номер установки в рейтинге мастеров не хранится. */
const customerMark = (installId) => crypto.createHash('sha256').update(`tender-owner:${installId}`).digest('hex').slice(0, 16);
/** Рейтинг по замерам: доля проверок в норме по всем приёмкам подрядчика. */
export function rating(cid) { return ratingOf(contractors()[cid]); }

// ---------- пределы ----------

/** Больше этого в тендере не бывает: объём, цена за единицу, итог, срок в днях, гарантия в месяцах. */
const MAX = { quantity: 10_000_000, price: 100_000_000, total: 1_000_000_000_000, days: 3650, warranty: 600 };
/** Число из файла в разумных пределах, иначе null: одно испорченное значение не должно прятать весь список у заказчика. */
const sane = (v, max) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= max ? v : null);
const whole = (v, max) => { const n = sane(v, max); return n ? Math.round(n) : null; };
/** Тендеров с одной установки: новых в сутки и всего на сервере. */
const MAX_TENDERS = 500;
const started = guard.limiter({ max: () => Number(process.env.TENDERS_PER_DAY || 20), ms: DAY });

// ---------- приложение заказчика ----------

/** `object` — номер объекта, для которого собирают цены; `lang` — язык приложения заказчика: на нём мастер увидит страницу. */
export function create(installId, body, { object, lang } = {}) {
  // Сначала отбор, потом номер строки: цены подрядчика хранятся по порядку строк тендера, номер i совпадает с позицией.
  const received = (Array.isArray(body?.lines) ? body.lines : []).slice(0, 5000).map((l) => ({
    name: clean(l?.name, 160), unit: clean(l?.unit, 16), quantity: Math.max(0, Number(l?.quantity) || 0),
    market: Number(l?.market) > 0 && Number(l.market) <= MAX.price ? Number(l.market) : null,
  })).filter((l) => l.name && l.quantity > 0);
  const lines = received.slice(0, 80).map((l, i) => ({ i, ...l }));
  if (lines.length < 1) throw new ApiError(400, 'В смете нет строк с объёмами.');
  const huge = lines.find((l) => l.quantity > MAX.quantity);
  if (huge) throw new ApiError(400, `Проверьте объём в строке «${huge.name}» — он слишком большой.`);
  if (started.full(installId)) throw new ApiError(429, 'Сегодня вы уже отправили много смет на сравнение цен. Попробуйте завтра.');
  if (mineOf(installId).length >= MAX_TENDERS) throw new ApiError(429, `На сервере уже ${MAX_TENDERS} ваших запросов цен. Старые удаляются через год.`);
  makeRoom();
  const tender = {
    id: crypto.randomBytes(9).toString('base64url'), owner: installId, createdAt: new Date().toISOString(),
    title: clean(body?.title, 120) || 'Работы на объекте', city: clean(body?.city, 60), about: cleanLines(body?.about, 1500),
    lines, bids: [], winner: null, closed: false, object: objectId(object), opens: 0, ...(lang ? { lang } : {}),
  };
  writeTender(tender);
  started.add(installId);
  return { id: tender.id, url: `${base()}/t/${tender.id}`, lines: lines.length, received: received.length };
}

/** Примечание к предложению на языке приложения: приложение показывает комментарий целиком, отдельного места для него нет. */
const SAME_PHONE = {
  ru: 'Примечание приложения: с этим телефоном прислали и другое предложение. Уточните у мастера, какое верное.',
  en: 'App note: another offer came with this phone number. Ask the tradesman which one is right.',
  es: 'Nota de la app: llegó otra oferta con este teléfono. Pregunte al profesional cuál es la correcta.',
  zh: '应用提示：还有一份报价使用同一电话号码。请向师傅确认哪一份有效。',
};
/** Предложение для заказчика: только то, что ему нужно, и числа, которые прочитает любое приложение. */
function bidView(b, t, all, lang) {
  const prices = t.lines.map((_, k) => sane(b.prices?.[k], MAX.price) || null);
  const total = t.lines.reduce((s, l, k) => s + (prices[k] ?? 0) * (sane(l.quantity, MAX.quantity) ?? 0), 0);
  const samePhone = t.bids.filter((x) => x.contractorId === b.contractorId).length;
  // Скобки оставлены примечанию приложения: в словах мастера их нет, и одно с другим не спутать.
  const said = String(b.comment || '').replaceAll('[', '(').replaceAll(']', ')');
  const note = samePhone > 1 && !b.confirmedAt ? `[${SAME_PHONE[lang] || SAME_PHONE.ru}]` : '';
  return {
    id: b.id, contractorId: b.contractorId, name: b.name, company: b.company, phone: b.phone, trades: b.trades || [],
    prices, total: Math.round(Math.min(total, MAX.total)), missing: prices.filter((p) => p === null).length,
    days: whole(b.days, MAX.days), warrantyMonths: whole(b.warrantyMonths, MAX.warranty), start: b.start || null,
    comment: [said, note].filter(Boolean).join(' '), at: b.at,
    // Сколько предложений с этим телефоном и подтвердил ли мастер номер кодом.
    samePhone, phoneConfirmed: Boolean(b.confirmedAt),
    rating: ratingOf(all[b.contractorId]), contractorUrl: `${base()}/c/${b.contractorId}`, works: all[b.contractorId]?.reviews?.length || 0,
  };
}

function ownerView(t, lang) {
  const all = contractors();
  return {
    id: t.id, url: `${base()}/t/${t.id}`, title: t.title, city: t.city, createdAt: t.createdAt, closed: t.closed, winner: t.winner,
    // Объект, из которого собирали цены: на другом телефоне аккаунта выбор запишется в него же.
    object: t.object || null,
    // Запрос закрыли раньше: новых предложений не будет, полученные — здесь.
    stoppedAt: t.stoppedAt || null,
    // Когда выбран подрядчик и с какого дня можно отправить приёмку — по часам сервера, одинаково на любом телефоне.
    chosenAt: t.winner ? (t.chosenAt || t.createdAt) : null,
    reviewFrom: t.winner ? new Date(Date.parse(t.chosenAt || t.createdAt) + reviewDays() * 86_400_000).toISOString() : null,
    lines: t.lines.map((l) => ({ ...l, quantity: Math.min(l.quantity, MAX.quantity) })),
    // Сколько картинок (план, фото) мастер видит на странице.
    pictures: picturesOf(t).length,
    bids: t.bids.map((b) => bidView(b, t, all, lang)),
  };
}

export function list(installId, lang) {
  const out = [];
  for (const id of mineOf(installId)) { try { out.push(readTender(id)); } catch { /* удалён параллельно */ } }
  return { tenders: out.sort((a, b) => b.createdAt.localeCompare(a.createdAt)).slice(0, 30).map((t) => ownerView(t, lang)) };
}

/** Цены, присланные после `time`, — для «Что нового» (news.js). `changed` — мастер прислал новые вместо прежних. */
export function news(installId, time) {
  return mineOf(installId).filter((id) => owners().get(id).bidAt > time).flatMap((id) => {
    let t;
    try { t = readTender(id); } catch { return []; }
    return t.bids.filter((b) => Date.parse(b.at) > time).map((b) => ({ kind: 'price', id: t.id, bid: b.id, title: t.title, name: b.name, total: Math.round(b.total) || 0, changed: Boolean(b.was?.length), at: b.at }));
  });
}

export const get = (installId, id, lang) => ownerView(ownTender(installId, id), lang);

/** Свой запрос цен; чужой и удалённый — одно и то же «не найден». */
function ownTender(installId, id) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  return t;
}
/** Закрыть запрос: мастера новых цен не пришлют, полученные остаются. То же поле закрывает ссылку в «Кто видит объект». */
export function close(installId, id, lang) {
  const t = ownTender(installId, id);
  return ownerView(t.stoppedAt ? t : stopTender(t), lang);
}
/** План и фото к запросу: не больше стольких и не тяжелее. */
export const MAX_PICTURES = 6, MAX_PICTURE_BYTES = 1_500_000;
const picturesOf = (t) => (Array.isArray(t.pictures) ? t.pictures.filter((n) => Number.isInteger(n) && n >= 1 && n <= MAX_PICTURES) : []);
/** Картинка под своим номером: повтор после обрыва заменяет её, а не добавляет вторую. Место съёмки из файла убираем. */
export function addPicture(installId, id, n, bytes) {
  const t = ownTender(installId, id);
  if (!(n >= 1 && n <= MAX_PICTURES)) throw new ApiError(400, `К запросу — не больше ${MAX_PICTURES} картинок.`);
  if (t.stoppedAt || t.closed) throw new ApiError(409, 'Запрос уже закрыт.');
  const picture = bytes?.length <= MAX_PICTURE_BYTES ? cleanJpeg(bytes) : null;
  if (!picture) throw new ApiError(400, 'Картинка не подошла: нужен JPEG до 1,5 МБ.');
  fs.mkdirSync(pictureDir(id), { recursive: true });
  const file = path.join(pictureDir(id), `${n}.jpg`);
  fs.writeFileSync(`${file}.tmp`, picture.data);
  fs.renameSync(`${file}.tmp`, file);
  t.pictures = [...new Set([...picturesOf(t), n])].sort((a, b) => a - b);
  writeTender(t);
  return { id, pictures: t.pictures.length };
}
/** Картинка для страницы мастера; закрытый запрос и чужой номер — «нет такой». */
export function picture(id, n) {
  const t = openTender(id);
  if (!picturesOf(t).includes(n)) throw refuse(404, 'gone');
  try { return fs.readFileSync(path.join(pictureDir(id), `${n}.jpg`)); } catch { throw refuse(404, 'gone'); }
}

/** Общий предел места (TENDER_PICTURES_CAP_MB, 2000): первыми уходят картинки запросов, где мастер уже выбран, потом — самых давних. */
export function capPictures() {
  const cap = Number(process.env.TENDER_PICTURES_CAP_MB || 2000) * 1024 * 1024;
  const all = namesIn(path.join(dir(), 'pictures')).filter(validId).map((id) => {
    let t = null;
    try { t = readTender(id); } catch { /* запроса уже нет */ }
    return { id, t, size: namesIn(pictureDir(id)).reduce((sum, name) => sum + (fs.statSync(path.join(pictureDir(id), name), { throwIfNoEntry: false })?.size ?? 0), 0) };
  }).sort((a, b) => Boolean(b.t?.closed) - Boolean(a.t?.closed) || String(a.t?.createdAt ?? '').localeCompare(String(b.t?.createdAt ?? '')));
  let used = all.reduce((sum, one) => sum + one.size, 0);
  for (const { id, t, size } of all) {
    if (t && used <= cap) continue;
    if (t) writeTender({ ...t, pictures: undefined });
    dropPictures(id);
    used -= size;
  }
}

/** Удалить запрос вместе с предложениями и телефонами мастеров. Приёмки остаются в рейтинге, а показанная работа с фото — нет: убрать её потом было бы нечем. */
export function remove(installId, id) {
  ownTender(installId, id);
  if (Object.values(contractors()).some((c) => c?.works?.some((w) => w.id === id))) {
    const all = contractors({ change: true });
    for (const [cid, c] of Object.entries(all)) if (c?.works?.some((w) => w.id === id)) dropWork(c, id, cid, { photos: true });
    saveContractors(all);
  }
  eraseTender(id);
  return { id, deleted: true };
}

/** Выбрать мастера; пустой `bidId` — передумал: выбор снят, мастера снова могут прислать цены. */
export function choose(installId, id, bidId, lang) {
  const t = ownTender(installId, id);
  if (!bidId) {
    if (Object.values(contractors()).some((c) => c?.reviews?.some((r) => r.tender === t.id))) throw new ApiError(409, 'Приёмка этих работ уже отправлена — выбор не снять.');
    Object.assign(t, { winner: null, closed: false, chosenAt: undefined });
    writeTender(t);
    return ownerView(t, lang);
  }
  if (!t.bids.some((b) => b.id === bidId)) {
    // Мастер успел поправить цены: выбирают то, что видели, а не то, что стало.
    if (t.bids.some((b) => b.was?.includes(bidId))) throw new ApiError(409, 'Мастер изменил это предложение. Обновите список и посмотрите новые цены.');
    throw new ApiError(400, 'Нет такого предложения.');
  }
  if (t.winner !== bidId) t.chosenAt = new Date().toISOString();
  t.winner = bidId; t.closed = true;
  writeTender(t);
  return ownerView(t, lang);
}

/** Не раньше скольких дней после выбора подрядчика принимается приёмка. */
const reviewDays = () => Math.max(0, Number(process.env.TENDER_REVIEW_DAYS ?? 7) || 0);

/**
 * Проверки приёмки: если приложение прислало их списком (`items`: отклонение и допуск в мм или «замечание»), «в норме»
 * сервер считает сам. Старые сборки присылают только числа: такая приёмка в рейтинг идёт,
 * но в открытый каталог — нет (`counted: false`).
 */
const MAX_REVIEW_ITEMS = 200;
/**
 * Потолки допуска по видам проверок приёмки — ориентир, не сверено с текстом СП 71.13330.2017 (значения «Сметы»;
 * подтверждены только пол «плитка 4 / ламинат 2» и вертикаль 1 мм/м). «В норме» — по min(присланный допуск, потолок).
 * perMeter — допуск на метр длины проверки: потолок = мм/м × lengthM (без lengthM пункт не считается).
 * Неизвестный вид не считается. 'defect' — замечание без мм.
 */
const TOLERANCE_MM = {
  flatness_wall_paint: { mm: 2 }, flatness_wall_tile: { mm: 3 }, flatness_floor_laminate: { mm: 2 }, flatness_floor_tile: { mm: 4 },
  flatness_ceiling: { mm: 2 }, vertical_wall: { perMeter: 1 }, slope_floor: { perMeter: 2 }, horizontal_ceiling: { perMeter: 1 },
  tile_joint: { mm: 0.5 }, tile_lippage: { mm: 1 },
};
/** Допуск пункта, мм: min(присланный, потолок вида); null — пункт не считается. */
function toleranceOf(it) {
  const rule = TOLERANCE_MM[it?.kind];
  const sent = Number(it?.toleranceMm);
  if (!rule || !(sent > 0)) return null;
  let ceiling = rule.mm;
  if (rule.perMeter) {
    const length = Number(it?.lengthM);
    if (!(length > 0 && length <= 30)) return null;
    ceiling = rule.perMeter * length;
  }
  return Math.min(sent, ceiling);
}
function countChecks(body) {
  if (Array.isArray(body?.items) && body.items.length > MAX_REVIEW_ITEMS) throw new ApiError(400, `Не больше ${MAX_REVIEW_ITEMS} проверок в одной приёмке.`);
  if (Array.isArray(body?.items) && body.items.some((it) => typeof it?.kind === 'string' && it.kind.length > 40)) throw new ApiError(400, 'Слишком длинный вид проверки.');
  const items = Array.isArray(body?.items) ? body.items : null;
  if (items?.length) {
    let ok = 0, defects = 0;
    let checks = 0;
    for (const it of items) {
      if (it?.kind === 'defect') { checks += 1; defects += 1; continue; }
      const dev = Number(it?.deviationMm), tol = toleranceOf(it);
      if (tol === null || !Number.isFinite(dev)) continue;
      checks += 1;
      if (Math.abs(dev) <= tol) ok += 1;
    }
    return { checks, ok, defects, counted: true };
  }
  const checks = Math.max(0, Math.min(500, Math.round(Number(body?.checks) || 0)));
  const ok = Math.max(0, Math.min(checks, Math.round(Number(body?.ok) || 0)));
  return { checks, ok, defects: Math.max(0, Math.round(Number(body?.defects) || 0)), counted: false };
}

/**
 * Итог приёмки лидаром → в рейтинг выбранного подрядчика (один раз на тендер, можно обновить). Только из подлинного
 * приложения (проверяет index.js) и не раньше TENDER_REVIEW_DAYS дней после выбора подрядчика.
 */
export function review(installId, id, body, now = Date.now()) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  const bid = t.bids.find((b) => b.id === t.winner);
  if (!bid) throw new ApiError(400, 'Сначала выберите подрядчика.');
  const chosen = Date.parse(t.chosenAt || t.createdAt);
  const wait = reviewDays() * 86_400_000 - (now - chosen);
  if (wait > 0) throw new ApiError(409, `Приёмку можно отправить через ${Math.ceil(wait / 86_400_000)} дн. после выбора подрядчика — когда работы сделаны.`);
  const { checks, ok, defects, counted } = countChecks(body);
  if (checks < 3) throw new ApiError(400, 'Нужно хотя бы 3 проверки приёмки.');
  const all = contractors({ change: true });
  // Имя и компания — только при первой записи (из предложения); отзыв их не меняет: имя каталога меняется с кодом.
  const c = all[bid.contractorId] ||= { reviews: [] };
  if (!c.name) { c.name = bid.name; c.company = bid.company; }
  // Один заказчик — одна приёмка этого подрядчика в рейтинге.
  const by = customerMark(installId);
  c.reviews = c.reviews.filter((r) => r.tender !== t.id && r.by !== by);
  // publish — заказчик отметил согласие на показ приёмки на открытой странице подрядчика (/c/…); без него — только в рейтинг.
  const publish = body?.publish === true;
  c.reviews.push({ tender: t.id, by, city: t.city, checks, ok, defects, counted, publish, at: new Date(now).toISOString() });
  // «Его работы»: показывает их заказчик, который эту работу принял, — своим согласием; без него прежние фото убираем.
  const work = publish ? workFrom(body?.work) : null;
  dropWork(c, t.id, bid.contractorId, { photos: !work, room: work ? 1 : 0 });
  if (work) (c.works ||= []).push({ ...work, id: t.id, by, city: t.city, checks, ok, at: new Date(now).toISOString() });
  saveContractors(all);
  return { rating: rating(bid.contractorId), contractorUrl: `${base()}/c/${bid.contractorId}` };
}

// ---------- «Его работы»: было, стало, сколько длилось и сколько стоило ----------

const WORKS = 12;
const worksDir = (cid) => path.join(config.dataDir, 'contractor-works', cid);
const workFile = (cid, id, side) => path.join(worksDir(cid), `${id}-${side}.jpg`);
const SIDES = new Set(['before', 'after']);

/** Что рассказал заказчик: название, дни и — если согласился — цена. Имени и адреса здесь нет. */
function workFrom(raw) {
  const title = clean(raw?.title, 80);
  if (!title) return null;
  return { title, days: whole(raw?.days, 1_000), price: whole(raw?.price, 1e9) };
}
/** Убрать работу; `room` — освободить место новой: самая давняя уходит вместе со своими фото. */
function dropWork(c, id, cid, { photos, room = 0 }) {
  const rest = (c.works || []).filter((w) => w.id !== id), extra = Math.max(0, rest.length + room - WORKS);
  c.works = rest.slice(extra);
  for (const gone of [...rest.slice(0, extra).map((w) => w.id), ...(photos ? [id] : [])]) for (const side of SIDES) fs.rmSync(workFile(cid, gone, side), { force: true });
}

/** Фото «до» или «после» — от заказчика, чья приёмка уже опубликована. Мастер сюда ничего прислать не может. */
export function addWorkPhoto(installId, id, side, buffer) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  const bid = t.bids.find((b) => b.id === t.winner), cid = bid?.contractorId;
  if (!SIDES.has(side) || !contractors()[cid]?.works?.some((w) => w.id === id)) throw new ApiError(409, 'Сначала отправьте приёмку с согласием на показ.');
  const jpeg = cleanJpeg(buffer);
  if (!jpeg || jpeg.data.length > 1_500_000) throw new ApiError(400, 'Нужно фото JPEG до 1,5 МБ.');
  fs.mkdirSync(worksDir(cid), { recursive: true });
  fs.writeFileSync(workFile(cid, id, side), jpeg.data);
  return { ok: true };
}

/** Работы для каталога и страницы мастера: только пока он сам согласен быть в каталоге. */
function worksOf(cid, c) {
  if (!c?.listed) return [];
  const photo = (id, side) => (fs.existsSync(workFile(cid, id, side)) ? `${base()}/c/${cid}/w/${id}-${side}.jpg` : null);
  return (c.works || []).slice().reverse().map((w) => ({ title: w.title, city: w.city, days: w.days, price: w.price, checks: w.checks, ok: w.ok, at: w.at, before: photo(w.id, 'before'), after: photo(w.id, 'after') }));
}

/** Фото работы по открытой ссылке; мастер ушёл из каталога — его нет. */
export function workPhoto(cid, name) {
  const [, id, side] = /^([A-Za-z0-9_-]{12})-(before|after)\.jpg$/.exec(String(name)) || [];
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(cid)) || !id || !contractors()[cid]?.listed || !contractors()[cid].works?.some((w) => w.id === id)) return null;
  try { return fs.readFileSync(workFile(cid, id, side)); } catch { return null; }
}

// ---------- страница подрядчика (браузер, без приложения) ----------

// Своё предложение меняет тот, кто его прислал. Признак — ключ: он в форме, в браузере мастера и в его личной ссылке,
// а на сервере только отпечаток. Другой отправитель с тем же телефоном — отдельное предложение, заказчик видит оба.
const KEY = /^[A-Za-z]{24}$/;
const LETTERS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
export const newKey = () => Array.from({ length: 24 }, () => LETTERS[crypto.randomInt(LETTERS.length)]).join('');
export const readKey = (value) => (KEY.test(String(value ?? '')) ? String(value) : null);
const markOf = (t, key) => crypto.createHash('sha256').update(`bid:${t.id}:${key}`).digest('base64url').slice(0, 22);
const ownBid = (t, key) => (key ? t.bids?.find((b) => b.mark === markOf(t, key)) : undefined);
/** Личная ссылка мастера (?k=): ключ, если по нему есть предложение, иначе null. */
export function knownKey(id, value) {
  const key = readKey(value);
  return ownBid(anyTender(id), key) ? key : null;
}

/** Сколько предложений в одном тендере: всего, с одним телефоном и с одного адреса. */
const MAX_BIDS = 30, MAX_PER_PHONE = 5, MAX_PER_ADDRESS = 6;
/** Новых предложений и правок своего с одного адреса в час. */
const sends = guard.limiter({ max: 10, ms: 3_600_000 });
const edits = guard.limiter({ max: 40, ms: 3_600_000 });

/** Ошибка в форме: `field` — какое поле поправить (страница покажет его и сохранит остальное). */
const wrong = (field, key, ...args) => Object.assign(refuse(400, key, ...args), { field });
/** Целое число словами мастера: «14», «14 дней», «12 мес.»; пусто или 0 — null, непонятное — NaN. */
function count(value) {
  const s = String(value ?? '').replace(/\s/g, '');
  const n = /^(\d+)(дн(ей|я|\.)?|день|мес(яц(а|ев)?|\.)?)?$/i.exec(s);
  return !s ? null : n ? Number(n[1]) || null : NaN;
}

/** Предложение из формы; непонятное не выбрасываем молча, а называем строку. */
function readBid(t, form) {
  const phone = phoneDigits(form.get('phone'));
  if (!phone) throw wrong('phone', 'noPhone');
  if (!validPhone(form.get('phone'), phone)) throw wrong('phone', 'phone');
  const name = clean(form.get('name'), 80);
  if (!name) throw wrong('name', 'name');
  const prices = t.lines.map((l) => {
    const v = pages.priceOf(form.get(`p${l.i}`));
    if (Number.isNaN(v)) throw wrong(`p${l.i}`, 'price', l.name);
    if (v > MAX.price) throw wrong(`p${l.i}`, 'bigPrice', l.name);
    return v > 0 ? Math.round(v * 100) / 100 : null;
  });
  const priced = prices.filter((p) => p != null).length;
  if (priced < Math.ceil(t.lines.length / 2)) throw wrong(`p${t.lines[prices.indexOf(null)].i}`, 'half');
  const total = t.lines.reduce((s, l, k) => s + (prices[k] ?? 0) * l.quantity, 0);
  if (total > MAX.total) throw wrong('', 'bigTotal');
  const days = count(form.get('days')), warranty = count(form.get('warranty'));
  if (Number.isNaN(days) || days > MAX.days) throw wrong('days', 'days');
  if (Number.isNaN(warranty) || warranty > MAX.warranty) throw wrong('warranty', 'warranty');
  return {
    contractorId: contractorId(phone), name, company: clean(form.get('company'), 120), phone: `+${phone}`,
    trades: [...new Set(form.getAll('trade').map(String))].filter((k) => TRADE_KEYS.includes(k)).slice(0, 8),
    prices, total: Math.round(total), missing: t.lines.length - priced, days, warrantyMonths: warranty,
    start: /^\d{4}-\d{2}-\d{2}$/.test(form.get('start') || '') ? form.get('start') : clean(form.get('start'), 20) || null,
    comment: cleanLines(form.get('comment'), 1500),
  };
}
/** Для каталога, по желанию: когда свободен и цена «от». Прошедший день и пустое — не показываем. */
function offerOf(form) {
  const free = String(form.get('free') || ''), from = Math.round(Number(String(form.get('from') || '').replace(/[^\d]/g, '')) || 0);
  return {
    ...(/^\d{4}-\d{2}-\d{2}$/.test(free) && !Number.isNaN(Date.parse(free)) ? { free } : {}),
    ...(from > 0 && from < 10_000_000 ? { from, per: clean(form.get('per'), 12) || 'м²' } : {}),
  };
}
const SAID = ['contractorId', 'name', 'company', 'phone', 'trades', 'prices', 'days', 'warrantyMonths', 'start', 'comment'];
const sameWords = (a, b) => SAID.every((k) => JSON.stringify(a[k] ?? null) === JSON.stringify(b[k] ?? null));

/** Предложение со страницы. `cookie` — ключ из браузера мастера, если в форме его нет. */
export async function bid(id, form, ip, { cookie } = {}) {
  const t = openTender(id);
  if (t.closed) throw refuse(409, 'chosen');
  let key = readKey(form.get('key')) || readKey(cookie) || newKey();
  const before = ownBid(t, key);
  if ((before ? edits : sends).full(ip)) throw refuse(429, 'often');
  const said = readBid(t, form);
  // Номер другой — и ключ новый: прежняя личная ссылка это предложение больше не открывает.
  if (before && before.contractorId !== said.contractorId) key = newKey();
  if (!before || !sameWords(before, said)) {
    const entry = { id: crypto.randomBytes(6).toString('base64url'), ...said, at: new Date().toISOString(), mark: markOf(t, key), from: guard.fingerprint(`bid:${t.id}`, ip) };
    if (before) {
      entry.was = [...(before.was || []), before.id].slice(-20);
      // Номер подтверждён кодом — отметка остаётся, пока номер тот же.
      if (before.confirmedAt && before.contractorId === entry.contractorId) entry.confirmedAt = before.confirmedAt;
      t.bids[t.bids.indexOf(before)] = entry;
    } else {
      if (t.bids.length >= MAX_BIDS) throw refuse(409, 'full');
      if (t.bids.filter((b) => b.contractorId === entry.contractorId).length >= MAX_PER_PHONE) throw refuse(409, 'samePhone');
      if (t.bids.filter((b) => b.from === entry.from).length >= MAX_PER_ADDRESS) throw refuse(429, 'sameNet');
      t.bids.push(entry);
    }
    writeTender(t);
  }
  (before ? edits : sends).add(ip);
  // Каталог «Проверено замерами»: только с галочки согласия И кодом на этот номер (152‑ФЗ: согласие владельца номера,
  // а не того, кто заполнил форму). Предложение без галочки каталог не трогает — чужой номер никого из него не убирает.
  const cid = said.contractorId;
  const listed = ['1', 'on', 'yes'].includes(String(form.get('listed') || ''));
  let verify = null;
  if (listed) {
    const current = contractors()[cid]?.listed;
    // Дату и цену каталога форма не показывает: пустое поле — «не менял».
    const kept = current?.verified ? { ...(current.free ? { free: current.free } : {}), ...(current.from ? { from: current.from, per: current.per } : {}) } : {};
    const wanted = { city: t.city, trades: said.trades, name: said.name, company: said.company, phone: said.phone, ...kept, ...offerOf(form) };
    const same = current?.verified && ['city', 'name', 'company', 'phone', 'free', 'from', 'per'].every((k) => (current[k] || '') === (wanted[k] || ''))
      && JSON.stringify(current.trades || []) === JSON.stringify(said.trades);
    if (!same) {
      const purpose = { action: 'list', cid, listing: wanted, tender: t.id, mark: markOf(t, key) };
      try {
        // Кодов отправить нечем — заявка: менеджер позвонит по номеру и подтвердит.
        verify = phoneVerify.available() ? { id: await phoneVerify.send(phoneDigits(said.phone), ip, purpose), phone: said.phone } : apply(cid, wanted);
      } catch (error) { verify = { error }; }
    }
  }
  return { total: said.total, missing: said.missing, listed, verify, key, updated: Boolean(before), phone: said.phone, confirmed: Boolean(ownBid(t, key)?.confirmedAt) };
}

/** Мастер убирает своё предложение. */
export function withdraw(id, form, { cookie, lang = 'ru' } = {}) {
  const t = anyTender(id);
  const mine = ownBid(t, readKey(form.get('key')) || readKey(cookie));
  if (!mine) throw refuse(404, 'noBid');
  if (t.winner === mine.id) throw refuse(409, 'chosenYou');
  t.bids = t.bids.filter((b) => b !== mine);
  writeTender(t);
  return pages.removedPage(lang, t);
}

/** Код на номер из своего предложения: владелец номера оставляет одно верное. */
export async function requestConfirm(id, form, ip, { cookie } = {}) {
  const t = openTender(id);
  const mine = ownBid(t, readKey(form.get('key')) || readKey(cookie));
  if (!mine || t.closed) throw refuse(409, 'confirmLate');
  return { id: await phoneVerify.send(phoneDigits(mine.phone), ip, { action: 'bid', cid: mine.contractorId, tender: t.id, mark: mine.mark }), phone: mine.phone };
}
/** Код подошёл: предложение отмечено, другие с этим номером убраны. false — предложения уже нет или мастера выбрали. */
function confirmBid({ tender, mark, cid }) {
  let t;
  try { t = readTender(tender); } catch { return false; }
  const mine = t.bids.find((b) => b.mark === mark && b.contractorId === cid);
  if (!mine || t.closed) return false;
  mine.confirmedAt = new Date().toISOString();
  t.bids = t.bids.filter((b) => b === mine || b.contractorId !== cid);
  writeTender(t);
  return true;
}

/** Код из SMS → запись в каталог (или её удаление). Согласие хранится с временем и отметкой подтверждения. */
export function confirmListing(form) {
  const { phone, purpose } = phoneVerify.confirm(form.get('request'), form.get('code'));
  if (!purpose?.cid || contractorId(phone) !== purpose.cid) throw refuse(400, 'codeOther');
  if (purpose.action === 'bid') {
    if (!confirmBid(purpose)) throw refuse(409, 'bidChanged');
    return { action: 'bid', tender: purpose.tender };
  }
  const all = contractors({ change: true });
  const at = new Date().toISOString();
  if (purpose.action === 'unlist') {
    if (all[purpose.cid]) { delete all[purpose.cid].listed; all[purpose.cid].unlistedAt = at; saveContractors(all); }
    return { action: 'unlist', cid: purpose.cid };
  }
  const c = all[purpose.cid] ||= { name: purpose.listing.name, company: purpose.listing.company, reviews: [] };
  c.listed = { ...purpose.listing, at: c.listed?.at || at, verified: true, consent: { at, phone: purpose.listing.phone, by: 'sms' } };
  // Имя подрядчика меняется только так — с кодом на его номер.
  c.name = purpose.listing.name; c.company = purpose.listing.company;
  saveContractors(all);
  // Номер подтверждён и для самого предложения.
  if (purpose.mark) confirmBid(purpose);
  return { action: 'list', cid: purpose.cid };
}

/** «Убрать меня из каталога»: код на номер этой записи; без кода запись никто не уберёт и не изменит. */
export async function requestUnlist(cid, form, ip) {
  const c = contractors()[cid];
  if (!c?.listed) throw refuse(404, 'notListed');
  const phone = phoneDigits(form.get('phone'));
  if (!phone || contractorId(phone) !== cid) throw refuse(400, 'otherPhone');
  if (!phoneVerify.available()) {
    const all = contractors({ change: true });
    const asked = !all[cid].leaving;
    if (asked) { all[cid].leaving = new Date().toISOString(); saveContractors(all); }
    return { asked, phone: `+${phone}` };
  }
  return { id: await phoneVerify.send(phone, ip, { action: 'unlist', cid }), phone: `+${phone}` };
}

// ---------- заявки в каталог: менеджер звонит и подтверждает (/support/admin/catalog) ----------

const MAX_APPLICATIONS = 2_000, KEEP_APPLICATION_DAYS = 180;
const sameListing = (a, b) => ['city', 'name', 'company', 'phone', 'trades', 'free', 'from', 'per'].every((k) => JSON.stringify(a?.[k] ?? '') === JSON.stringify(b?.[k] ?? ''));
/** Мастер просит показать его в каталоге. Уже показанная запись до решения менеджера не меняется. */
function apply(cid, wanted) {
  const all = contractors({ change: true });
  if (sameListing(all[cid]?.asked, wanted)) return { asked: false, phone: wanted.phone };
  if (!all[cid]?.asked && Object.values(all).filter((c) => c?.asked).length >= MAX_APPLICATIONS) throw refuse(503, 'manyAsked');
  (all[cid] ||= { reviews: [] }).asked = { ...wanted, at: new Date().toISOString() };
  saveContractors(all);
  return { asked: true, phone: wanted.phone };
}
/** Кто ждёт звонка: в каталог или из него; давние — первыми. */
export function applications() {
  return Object.entries(contractors()).filter(([, c]) => c?.asked || (c?.leaving && c.listed)).map(([cid, c]) => {
    const { name, company, phone, city, trades = [], at } = c.asked ?? { ...c.listed, at: c.leaving };
    return { cid, action: c.asked ? 'list' : 'unlist', name, company, phone, city, trades: trades.map((k) => tradeTitle(k)).filter(Boolean), at, listed: Boolean(c.listed?.verified),
      rating: ratingOf(c), customers: distinctCustomers(c), needed: MIN_CATALOG_CUSTOMERS };
  }).sort((a, b) => String(a.at).localeCompare(String(b.at)));
}
/** Менеджер позвонил: `yes` — подтвердил (записать или убрать), иначе отказ. Кто и когда решил — в catalog.log. */
export function decide(cid, action, yes, who) {
  const all = contractors({ change: true }), c = all[cid], at = new Date().toISOString();
  const asked = action === 'list' ? c?.asked : c?.leaving && c.listed;
  if (!asked) return null;
  if (action === 'list') {
    const { at: askedAt, ...wanted } = c.asked;
    if (yes) {
      c.listed = { ...wanted, at: c.listed?.at || at, verified: true, consent: { at, phone: wanted.phone, by: 'call', who, askedAt } };
      c.name = wanted.name; c.company = wanted.company;
    }
    delete c.asked;
  } else {
    delete c.leaving;
    if (yes) { delete c.listed; c.unlistedAt = at; }
  }
  if (!c.reviews?.length && !c.listed && !c.asked) delete all[cid];
  saveContractors(all);
  fs.appendFileSync(path.join(config.dataDir, 'catalog.log'), `${JSON.stringify({ at, who, cid, action, yes })}\n`);
  return { name: asked.name };
}

// ---------- каталог «Проверено замерами» (для приложения заказчика) ----------

const directoryCalls = guard.limiter({ max: 60, ms: 3_600_000 });

/**
 * Подрядчики города, которые сами согласились быть в каталоге и прошли хотя бы одну приёмку по замерам.
 * Порядок — по доле проверок в норме, потом по числу проверок. Не больше 10. Рейтинг — по замерам, не по отзывам.
 */
export function directory({ city, trade, installId } = {}) {
  if (installId && !directoryCalls.take(installId)) throw new ApiError(429, 'Слишком много запросов — попробуйте через час.');
  const want = normalizePlace(city);
  if (!want) return { contractors: [] };
  const wantTrade = TRADE_KEYS.includes(String(trade || '')) ? String(trade) : '';
  const out = [];
  for (const [cid, c] of Object.entries(contractors())) {
    const l = c?.listed;
    const r = ratingOf(c);
    if (!l?.verified || !r || normalizePlace(l.city) !== want) continue;
    // В открытый каталог (с телефоном) — после приёмок у двух разных заказчиков: в нём мастера, чьи работы уже приняли.
    if (distinctCustomers(c) < MIN_CATALOG_CUSTOMERS) continue;
    if (wantTrade && !(l.trades || []).includes(wantTrade)) continue;
    out.push({
      id: cid, name: l.name || c.name, company: l.company || c.company || null, phone: l.phone, trades: l.trades || [],
      rating: r, contractorUrl: `${base()}/c/${cid}`, listedAt: l.at,
      // Прошедший день не говорим: «свободен» тогда — неправда.
      freeFrom: l.free && l.free >= new Date().toISOString().slice(0, 10) ? l.free : null, priceFrom: l.from || null, priceUnit: l.from ? l.per : null,
      works: worksOf(cid, c).slice(0, 8),
    });
  }
  out.sort((a, b) => (b.rating.share ?? 0) - (a.rating.share ?? 0) || b.rating.checks - a.rating.checks);
  return { contractors: out.slice(0, 10) };
}

// ---------- страницы (вид — tender-pages.js) ----------

/** Введённое в форме или своё прежнее предложение — чтобы ничего не набирать заново. */
function filled(t, mine, form) {
  if (form) return { values: Object.fromEntries([...form].filter(([k]) => k !== 'trade')), checked: form.getAll('trade') };
  if (!mine) return { values: {}, checked: [] };
  const text = (v) => (v == null ? '' : String(v).replace('.', ','));
  const values = { name: mine.name, company: mine.company, phone: pages.phoneText(mine.phone), days: text(mine.days), warranty: text(mine.warrantyMonths), start: mine.start || '', comment: mine.comment };
  t.lines.forEach((l, k) => { values[`p${l.i}`] = text(mine.prices?.[k]); });
  return { values, checked: mine.trades || [] };
}

/** Страница мастера. `key` — ключ его браузера, `form` и `error` — отправка не прошла: введённое остаётся на месте. */
export function page(id, { key, form, error, lang = 'ru' } = {}) {
  const own = readKey(key);
  const mine = ownBid(anyTender(id), own);
  // Запрос закрыт: своё предложение мастер всё ещё видит и может убрать.
  const t = mine ? anyTender(id) : openTender(id);
  const extra = mine && !mine.confirmedAt && !t.closed && phoneVerify.available() ? pages.askCodeForm(lang, t, own, mine.phone) : '';
  return pages.offerPage(lang, t, { key: own || newKey(), mine, ...filled(t, mine, form), error: error && pages.errorText(lang, error), wrong: error?.field, extra: extra + seenScript(`/t/${t.id}`), byCall: !phoneVerify.available() });
}

export function thanks(id, result, lang = 'ru') {
  const t = openTender(id), { verify } = result;
  const ask = phoneVerify.available() && result.key && !result.confirmed && !verify?.id ? pages.askCodeForm(lang, t, result.key, result.phone) : '';
  const extra = verify?.id ? pages.codeForm(lang, verify, 'listing') : verify?.phone ? pages.appliedCard(lang, verify.phone) : `${verify?.error ? pages.catalogErrorCard(lang, verify.error) : ''}${ask}`;
  return pages.sentPage(lang, t, { ...result, link: `${base()}/t/${t.id}?k=${result.key}`, extra });
}

export const codePage = (id, verify, lang = 'ru') => pages.codePage(lang, verify, 'confirming', `/t/${id}`);
const ratingLink = (cid, lang) => `/c/${cid}?lang=${lang}`;
export const unlistPage = (cid, verify, lang = 'ru') => (verify.id ? pages.codePage(lang, verify, 'unlisting', ratingLink(cid, lang))
  : pages.donePage(lang, 'unlistAsked', { phone: verify.phone, href: ratingLink(cid, lang), title: 'ratingPage' }));
export const { errorPage, closedPage } = pages;

export function confirmedPage(result, lang = 'ru') {
  if (result.action === 'bid') return pages.donePage(lang, 'numberDone', { href: `/t/${result.tender}`, title: 'open' });
  return pages.donePage(lang, result.action === 'unlist' ? 'unlistedDone' : 'listedDone', { href: ratingLink(result.cid, lang), title: 'ratingPage' });
}

export function contractorPage(cid, lang = 'ru') {
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(cid))) throw refuse(404, 'noRating');
  const c = contractors()[cid];
  // На открытой странице — только приёмки с согласием заказчика на публикацию (publish).
  const shown = (c?.reviews || []).filter((x) => x.publish === true);
  const rating = ratingOf({ reviews: shown });
  if (!c || (!rating && !c.listed)) throw refuse(404, 'noRating');
  return pages.ratingPage(lang, { cid, name: c.name, company: c.company, rating, listed: c.listed, shown, byCall: !phoneVerify.available(), works: worksOf(cid, c) });
}

// ---------- удаление и уборка ----------

/** «Удалить данные» заказчика: его тендеры с предложениями. Приёмки остаются в рейтинге мастеров — без следа заказчика. */
/** Гость вошёл в аккаунт: его запросы цен и отзывы — аккаунта. */
export function moveInstall(from, to) {
  for (const id of mineOf(from)) writeTender({ ...readTender(id), owner: to });
  const was = customerMark(from), by = customerMark(to), all = contractors({ change: true });
  const mine = Object.values(all).flatMap((c) => [...(c?.reviews || []), ...(c?.works || [])]).filter((r) => r.by === was);
  for (const r of mine) r.by = by;
  if (mine.length) saveContractors(all);
}
export function forgetInstall(installId, { dry = false } = {}) {
  const mine = mineOf(installId);
  if (dry) return mine.length;
  for (const id of mine) eraseTender(id);
  const by = customerMark(installId), all = contractors({ change: true });
  let changed = false;
  for (const [cid, c] of Object.entries(all)) {
    // Фото своего дома заказчик забирает совсем.
    for (const w of (c?.works || []).filter((x) => x.by === by || mine.includes(x.id))) { dropWork(c, w.id, cid, { photos: true }); changed = true; }
    for (const r of c?.reviews || []) {
      if (r.by !== by && !mine.includes(r.tender)) continue;
      Object.assign(r, { by: crypto.randomBytes(8).toString('hex'), tender: crypto.randomBytes(9).toString('base64url'), publish: false });
      changed = true;
    }
  }
  if (changed) { saveContractors(all); renewCopies(contractorsFile()); }
  return mine.length;
}

/** Сколько хранится тендер после последнего события: без выбранного мастера — год, с выбранным — три (гарантия, приёмка). */
const KEEP_DAYS = 365, KEEP_CHOSEN_DAYS = 3 * 365;
export function cleanup(now = Date.now()) {
  let removed = 0;
  for (const id of [...owners().keys()]) {
    try {
      const t = readTender(id);
      const last = Math.max(...[t.createdAt, t.chosenAt, t.stoppedAt, ...(t.bids || []).map((b) => b.at)].map((at) => Date.parse(at) || 0));
      if (now - last > (t.winner ? KEEP_CHOSEN_DAYS : KEEP_DAYS) * DAY) { dropTender(id); removed += 1; }
    } catch { owners().delete(id); }
  }
  // Заявка в каталог, на которую полгода не ответили, — тоже чужие имя и телефон.
  const all = contractors();
  const stale = Object.entries(all).filter(([, c]) => c?.asked && now - Date.parse(c.asked.at) > KEEP_APPLICATION_DAYS * DAY);
  for (const [cid, c] of stale) { delete c.asked; if (!c.reviews?.length && !c.listed) delete all[cid]; }
  if (stale.length) saveContractors(all);
  // Фото работ, которых на странице мастера уже нет.
  if (Object.keys(all).length) for (const cid of namesIn(path.dirname(worksDir('-')))) {
    for (const name of namesIn(worksDir(cid))) if (!all[cid]?.works?.some((w) => name.startsWith(`${w.id}-`))) fs.rmSync(path.join(worksDir(cid), name), { force: true });
  }
  return removed;
}
