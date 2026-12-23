// «Стройка без обмана», шаг 1–2: тендер по точной смете и рейтинг подрядчиков по замерам.
// Заказчик отправляет из приложения строки сметы (объёмы из 3D‑обмера/скана) → ссылка /t/<id> для подрядчиков.
// Подрядчик в браузере вписывает цену за единицу по каждой строке, сроки, гарантию и телефон → предложение у заказчика.
// Рыночные цены подрядчику не показываем (не подстраивался). После работ заказчик отправляет итог приёмки лидаром —
// у подрядчика появляется рейтинг «по замерам»: какая доля проверок в норме. Его не накрутить отзывами.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { normalizePlace } from './market.js';
import * as phoneVerify from './phone-verify.js';
import { objectId, openedNow, ownerTag, seenScript, validId } from './link-kit.js';

const dir = () => path.join(config.dataDir, 'tenders');
const contractorsFile = () => path.join(config.dataDir, 'contractors.json');
const recentBids = new Map();
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const clean = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n);
const money = (v) => `${Math.round(v).toLocaleString('ru-RU')} ₽`;
const base = () => (process.env.PUBLIC_URL || '').replace(/\/$/, '');

function readTender(id) {
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(id))) throw new ApiError(404, 'Тендер не найден.');
  try { return JSON.parse(fs.readFileSync(path.join(dir(), `${id}.json`), 'utf8')); } catch { throw new ApiError(404, 'Тендер не найден.'); }
}
function writeTender(t) {
  fs.mkdirSync(dir(), { recursive: true });
  const f = path.join(dir(), `${t.id}.json`);
  fs.writeFileSync(`${f}.tmp`, JSON.stringify(t));
  fs.renameSync(`${f}.tmp`, f);
}
/** Запрос цен для страницы мастера: ссылку закрыли — страница и новые предложения закрыты, полученные остаются у заказчика. */
function openTender(id) {
  const t = readTender(id);
  if (t.stoppedAt) throw new ApiError(410, 'Заказчик закрыл эту ссылку.', { code: 'closed' });
  return t;
}
/** Ссылки этого вида для «Кто видит объект» (links.js). Срока у запроса цен нет: он открыт, пока его не закроют. */
export const links = {
  ids() { try { return fs.readdirSync(dir()).filter((f) => f.endsWith('.json')).map((f) => f.slice(0, -5)).filter(validId); } catch { return []; } },
  raw(id) {
    try { const t = readTender(id); return { ...t, owner: ownerTag(t.owner) }; } catch { return null; }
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
    if (!t.stoppedAt) writeTender({ ...t, stoppedAt: new Date().toISOString() });
  },
};
function contractors() { try { return JSON.parse(fs.readFileSync(contractorsFile(), 'utf8')); } catch { return {}; } }
function saveContractors(all) {
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(`${contractorsFile()}.tmp`, JSON.stringify(all));
  fs.renameSync(`${contractorsFile()}.tmp`, contractorsFile());
}
/** Цифры телефона: 8XXXXXXXXXX и 9XXXXXXXXX (без кода страны) → 7XXXXXXXXXX — один подрядчик, один номер, один рейтинг. */
export const phoneDigits = (p) => String(p ?? '').replace(/\D/g, '').replace(/^8(\d{10})$/, '7$1').replace(/^(9\d{9})$/, '7$1');
/** Российский номер (7 + 10 цифр) или иностранный, набранный с «+» (11–15 цифр). */
const validPhone = (raw, digits) => /^7\d{10}$/.test(digits) || (String(raw ?? '').trim().startsWith('+') && /^[1-9]\d{10,14}$/.test(digits));
export const contractorId = (phone) => crypto.createHash('sha256').update(`smetapro-contractor:${phoneDigits(phone)}`).digest('base64url').slice(0, 12);

/** Специальности для каталога — те же коды, что у Trade в приложении (Core/Craftsmen.swift). */
export const TRADES = [
  ['general', 'Ремонт под ключ'], ['demolition', 'Демонтаж'], ['mason', 'Кладка'], ['concrete', 'Бетон и фундамент'],
  ['plasterer', 'Штукатурка'], ['drywall', 'Гипсокартон'], ['tiler', 'Плитка'], ['painter', 'Малярные работы'], ['floorer', 'Полы'],
  ['electrician', 'Электрика'], ['plumber', 'Сантехника'], ['windows', 'Окна'], ['doors', 'Двери'], ['carpenter', 'Столярные работы'],
  ['roofer', 'Кровля'], ['facade', 'Фасад'], ['heating', 'Отопление'], ['furniture', 'Мебель'], ['cleaning', 'Уборка'],
];
const TRADE_KEYS = new Set(TRADES.map(([k]) => k));

function ratingOf(c) {
  if (!c || !c.reviews?.length) return null;
  const checks = c.reviews.reduce((s, r) => s + r.checks, 0), ok = c.reviews.reduce((s, r) => s + r.ok, 0);
  return { objects: c.reviews.length, checks, ok, share: checks ? ok / checks : null, defects: c.reviews.reduce((s, r) => s + r.defects, 0) };
}

const MIN_CATALOG_CUSTOMERS = 2;
/** Сколько разных заказчиков приняли работу подрядчика (старые отзывы без отметки — по одному на тендер). */
function distinctCustomers(c) {
  // Только приёмки, которые сервер пересчитал сам (списком проверок), — присланным итогом каталог не накрутить.
  return new Set((c?.reviews || []).filter((r) => r.counted).map((r) => r.by || `tender:${r.tender}`)).size;
}

/** Рейтинг по замерам: доля проверок в норме по всем приёмкам подрядчика. */
export function rating(cid) { return ratingOf(contractors()[cid]); }

// ---------- приложение заказчика ----------

/** `object` — номер объекта, для которого собирают цены. */
export function create(installId, body, { object } = {}) {
  // Сначала отбор, потом номер строки: цены подрядчика хранятся по порядку строк тендера, номер i совпадает с позицией.
  const received = (Array.isArray(body?.lines) ? body.lines : []).map((l) => ({
    name: clean(l?.name, 160), unit: clean(l?.unit, 16), quantity: Math.max(0, Number(l?.quantity) || 0),
    market: Number.isFinite(Number(l?.market)) && Number(l.market) > 0 ? Number(l.market) : null,
  })).filter((l) => l.name && l.quantity > 0);
  const lines = received.slice(0, 80).map((l, i) => ({ i, ...l }));
  if (lines.length < 1) throw new ApiError(400, 'В смете нет строк с объёмами.');
  const mine = fs.existsSync(dir()) ? fs.readdirSync(dir()).length : 0;
  if (mine > 50_000) throw new ApiError(503, 'Тендеры временно недоступны.');
  const tender = {
    id: crypto.randomBytes(9).toString('base64url'), owner: installId, createdAt: new Date().toISOString(),
    title: clean(body?.title, 120) || 'Работы на объекте', city: clean(body?.city, 60), about: clean(body?.about, 1500),
    lines, bids: [], winner: null, closed: false, object: objectId(object), opens: 0,
  };
  writeTender(tender);
  return { id: tender.id, url: `${base()}/t/${tender.id}`, lines: lines.length, received: received.length };
}

function ownerView(t) {
  const all = contractors();
  return {
    id: t.id, url: `${base()}/t/${t.id}`, title: t.title, city: t.city, createdAt: t.createdAt, closed: t.closed, winner: t.winner,
    // Ссылку закрыли раньше срока: новых предложений не будет, полученные — здесь.
    stoppedAt: t.stoppedAt || null,
    // Когда выбран подрядчик и с какого дня можно отправить приёмку — по часам сервера, одинаково на любом телефоне.
    chosenAt: t.winner ? (t.chosenAt || t.createdAt) : null,
    reviewFrom: t.winner ? new Date(Date.parse(t.chosenAt || t.createdAt) + reviewDays() * 86_400_000).toISOString() : null,
    lines: t.lines,
    bids: t.bids.map((b) => ({ ...b, rating: ratingOf(all[b.contractorId]), contractorUrl: `${base()}/c/${b.contractorId}`, works: all[b.contractorId]?.reviews?.length || 0 })),
  };
}

export function list(installId) {
  if (!fs.existsSync(dir())) return { tenders: [] };
  const out = [];
  for (const f of fs.readdirSync(dir())) {
    if (!f.endsWith('.json')) continue;
    try {
      const t = JSON.parse(fs.readFileSync(path.join(dir(), f), 'utf8'));
      if (t.owner === installId) out.push(ownerView(t));
    } catch { /* битый файл пропускаем */ }
  }
  return { tenders: out.sort((a, b) => b.createdAt.localeCompare(a.createdAt)).slice(0, 30) };
}

export function get(installId, id) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  return ownerView(t);
}

export function choose(installId, id, bidId) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  if (!t.bids.some((b) => b.id === bidId)) throw new ApiError(400, 'Нет такого предложения.');
  if (t.winner !== bidId) t.chosenAt = new Date().toISOString();
  t.winner = bidId; t.closed = true;
  writeTender(t);
  return ownerView(t);
}

/** Не раньше скольких дней после выбора подрядчика принимается приёмка (рейтинг не накрутить «приёмкой» в тот же день). */
const reviewDays = () => Math.max(0, Number(process.env.TENDER_REVIEW_DAYS ?? 7) || 0);

/**
 * Проверки приёмки: если приложение прислало их списком (`items`: отклонение и допуск в мм или «замечание»), «в норме»
 * сервер считает сам — присланному итогу не верим. Старые сборки присылают только числа: такая приёмка в рейтинг идёт,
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
  const all = contractors();
  // Имя и компания — только при первой записи (из предложения); отзыв их не меняет: имя каталога меняется с кодом.
  const c = all[bid.contractorId] ||= { name: bid.name, company: bid.company, reviews: [] };
  // Один заказчик — одна приёмка этого подрядчика в рейтинге (раньше рейтинг накручивался своими тендерами).
  const by = crypto.createHash('sha256').update(`tender-owner:${installId}`).digest('hex').slice(0, 16);
  c.reviews = c.reviews.filter((r) => r.tender !== t.id && r.by !== by);
  // publish — заказчик отметил согласие на показ приёмки на открытой странице подрядчика (/c/…); без него — только в рейтинг.
  c.reviews.push({ tender: t.id, by, city: t.city, checks, ok, defects, counted, publish: body?.publish === true, at: new Date(now).toISOString() });
  saveContractors(all);
  return { rating: rating(bid.contractorId), contractorUrl: `${base()}/c/${bid.contractorId}` };
}

// ---------- страница подрядчика (браузер, без приложения) ----------

export async function bid(id, form, ip) {
  const t = openTender(id);
  if (t.closed) throw new ApiError(409, 'Тендер закрыт — заказчик уже выбрал подрядчика.');
  const now = Date.now();
  const recent = (recentBids.get(ip) || []).filter((x) => now - x < 3_600_000);
  if (recent.length >= 10) throw new ApiError(429, 'Слишком много отправок — попробуйте через час.');
  const phone = phoneDigits(form.get('phone'));
  if (!phone) throw new ApiError(400, 'Укажите телефон — заказчик свяжется с вами.');
  if (!validPhone(form.get('phone'), phone)) throw new ApiError(400, 'Укажите телефон полностью: +7 и 10 цифр.');
  const name = clean(form.get('name'), 80);
  if (!name) throw new ApiError(400, 'Укажите имя или название бригады.');
  const prices = t.lines.map((l) => {
    const v = Number(String(form.get(`p${l.i}`) ?? '').replace(/\s/g, '').replace(',', '.'));
    return Number.isFinite(v) && v > 0 ? Math.round(v * 100) / 100 : null;
  });
  const priced = prices.filter((p) => p != null).length;
  if (priced < Math.ceil(t.lines.length / 2)) throw new ApiError(400, 'Укажите цену хотя бы для половины строк.');
  const total = t.lines.reduce((s, l, k) => s + (prices[k] ?? 0) * l.quantity, 0);
  const cid = contractorId(phone);
  const trades = [...new Set(form.getAll('trade').map(String))].filter((k) => TRADE_KEYS.has(k)).slice(0, 8);
  const entry = {
    id: crypto.randomBytes(6).toString('base64url'), contractorId: cid, name, company: clean(form.get('company'), 120), phone: `+${phone}`,
    trades,
    prices, total: Math.round(total), missing: t.lines.length - priced, days: Math.max(0, Math.round(Number(form.get('days')) || 0)) || null,
    warrantyMonths: Math.max(0, Math.round(Number(form.get('warranty')) || 0)) || null, start: clean(form.get('start'), 20) || null,
    comment: clean(form.get('comment'), 1500), at: new Date().toISOString(),
  };
  // Тот же телефон — обновляет своё предложение.
  t.bids = t.bids.filter((b) => b.contractorId !== cid);
  if (t.bids.length >= 30) throw new ApiError(409, 'Предложений уже достаточно.');
  t.bids.push(entry);
  writeTender(t);
  recent.push(now); recentBids.set(ip, recent);
  // Каталог «Проверено замерами»: только с галочки согласия И кодом на этот номер (152‑ФЗ: согласие владельца номера,
  // а не того, кто заполнил форму). Предложение без галочки каталог не трогает — чужой номер никого из него не убирает.
  const listed = ['1', 'on', 'yes'].includes(String(form.get('listed') || ''));
  let verify = null;
  if (listed) {
    const wanted = { city: t.city, trades, name, company: entry.company, phone: entry.phone };
    const current = contractors()[cid]?.listed;
    const same = current?.verified && ['city', 'name', 'company', 'phone'].every((k) => (current[k] || '') === (wanted[k] || ''))
      && JSON.stringify(current.trades || []) === JSON.stringify(trades);
    if (!same) {
      const purpose = { action: 'list', cid, listing: wanted, tender: t.id };
      try { verify = { id: await phoneVerify.send(phone, ip, purpose), phone: entry.phone }; } catch (error) { verify = { error: error.message }; }
    }
  }
    return { total: entry.total, missing: entry.missing, listed, verify };
}

/** Код из SMS → запись в каталог (или её удаление). Согласие хранится с временем и отметкой подтверждения. */
export function confirmListing(form) {
  const { phone, purpose } = phoneVerify.confirm(form.get('request'), form.get('code'));
  if (!purpose?.cid || contractorId(phone) !== purpose.cid) throw new ApiError(400, 'Код не подходит к этому номеру.');
  const all = contractors();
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
  return { action: 'list', cid: purpose.cid };
}

/** «Убрать меня из каталога»: код на номер этой записи; без кода запись никто не уберёт и не изменит. */
export async function requestUnlist(cid, form, ip) {
  const c = contractors()[cid];
  if (!c?.listed) throw new ApiError(404, 'Этого подрядчика нет в каталоге.');
  const phone = phoneDigits(form.get('phone'));
  if (!phone || contractorId(phone) !== cid) throw new ApiError(400, 'Номер не совпадает с номером в каталоге.');
  return { id: await phoneVerify.send(phone, ip, { action: 'unlist', cid }), phone: `+${phone}` };
}

// ---------- каталог «Проверено замерами» (для приложения заказчика) ----------

const directoryCalls = new Map();

/**
 * Подрядчики города, которые сами согласились быть в каталоге и прошли хотя бы одну приёмку по замерам.
 * Порядок — по доле проверок в норме, потом по числу проверок. Не больше 10. Рейтинг — по замерам, не по отзывам.
 */
export function directory({ city, trade, installId } = {}) {
  if (installId) {
    const now = Date.now();
    const recent = (directoryCalls.get(installId) || []).filter((x) => now - x < 3_600_000);
    if (recent.length >= 60) throw new ApiError(429, 'Слишком много запросов — попробуйте через час.');
    recent.push(now); directoryCalls.set(installId, recent);
    if (directoryCalls.size > 20_000) directoryCalls.delete(directoryCalls.keys().next().value);
  }
  const want = normalizePlace(city);
  if (!want) return { contractors: [] };
  const wantTrade = TRADE_KEYS.has(String(trade || '')) ? String(trade) : '';
  const out = [];
  for (const [cid, c] of Object.entries(contractors())) {
    const l = c?.listed;
    const r = ratingOf(c);
    if (!l?.verified || !r || normalizePlace(l.city) !== want) continue;
    // В открытый каталог (с телефоном) — только после приёмок у двух разных заказчиков: чужой номер, вписанный
    // в предложение, или рейтинг от своих же тендеров туда не попадают (152‑ФЗ).
    if (distinctCustomers(c) < MIN_CATALOG_CUSTOMERS) continue;
    if (wantTrade && !(l.trades || []).includes(wantTrade)) continue;
    out.push({
      id: cid, name: l.name || c.name, company: l.company || c.company || null, phone: l.phone, trades: l.trades || [],
      rating: r, contractorUrl: `${base()}/c/${cid}`, listedAt: l.at,
    });
  }
  out.sort((a, b) => (b.rating.share ?? 0) - (a.rating.share ?? 0) || b.rating.checks - a.rating.checks);
  return { contractors: out.slice(0, 10) };
}

const style = `<style>body{margin:0;font:16px/1.45 -apple-system,system-ui,sans-serif;background:#F3F0E8;color:#16241F}
header{background:linear-gradient(160deg,#116651,#07312A);color:#fff;padding:26px 20px}header small{color:#E6C888;letter-spacing:2px;font-weight:700}
h1{margin:6px 0 4px;font:700 25px Georgia,serif}main{max-width:820px;margin:0 auto;padding:14px 16px 40px}
.card{background:#FDFCF8;border-radius:18px;padding:16px;margin:12px 0;box-shadow:0 6px 18px rgba(64,51,26,.08)}
.row{display:flex;gap:10px;align-items:center;padding:10px 0;border-bottom:1px solid #eee5d6}.row:last-child{border:0}
.name{flex:1}.qty{color:#66645C;font-size:14px;white-space:nowrap}input,textarea{font:inherit;border:1px solid #d8d1c2;border-radius:12px;padding:10px;background:#fff;width:100%;box-sizing:border-box}
.price{width:120px;text-align:right}.grid{display:grid;grid-template-columns:1fr 1fr;gap:10px}label{font-size:13px;color:#66645C}
button{width:100%;font:700 17px -apple-system,sans-serif;color:#fff;background:linear-gradient(#187C63,#0D5E4B);border:0;border-radius:16px;padding:16px;margin-top:12px}
.total{font:700 22px Georgia,serif}.muted{color:#66645C;font-size:13px}.ok{color:#1E8F54;font-weight:700}a{color:#0F6B55}
input[type=checkbox]{width:auto;margin:0 8px 0 0;vertical-align:middle}.check{display:flex;align-items:flex-start;gap:4px;font-size:15px;color:#16241F;margin:4px 0 8px}
.trades{display:flex;flex-wrap:wrap;gap:8px;margin-top:6px}.chip{border:1px solid #d8d1c2;border-radius:999px;padding:6px 12px;background:#fff;font-size:14px;color:#16241F}</style>`;

export function page(id) {
  const t = openTender(id);
  const rows = t.lines.map((l) => `<div class="row"><div class="name">${esc(l.name)}<div class="qty">${esc(String(l.quantity).replace('.', ','))} ${esc(l.unit)}</div></div>
<input class="price" name="p${l.i}" inputmode="decimal" placeholder="₽ за ${esc(l.unit || 'ед.')}" data-q="${l.quantity}"></div>`).join('');
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>${esc(t.title)} — тендер СтройПлан 3D</title>${style}</head><body><header><small>ТЕНДЕР ПО ТОЧНОЙ СМЕТЕ</small><h1>${esc(t.title)}</h1>
<div>${esc(t.city)}${t.closed ? ' · <b>подрядчик уже выбран</b>' : ''}</div></header><main>
${t.about ? `<div class="card">${esc(t.about).replace(/\n/g, '<br>')}</div>` : ''}
<div class="card muted">Объёмы посчитаны по 3D‑скану объекта в приложении СтройПлан 3D. Впишите вашу цену за единицу (работа + материалы, если покупаете вы) — заказчик сравнит предложения. Ваш рейтинг строится по замерам приёмки, а не по отзывам.</div>
<form method="post" action="/t/${t.id}"><div class="card">${rows}<div class="row"><div class="name"><b>Итого</b></div><div class="total" id="total">0 ₽</div></div></div>
<div class="card"><div class="grid"><div><label>Имя или бригада*</label><input name="name" required></div><div><label>Компания</label><input name="company"></div>
<div><label>Телефон*</label><input name="phone" inputmode="tel" required></div><div><label>Срок работ, дней</label><input name="days" inputmode="numeric"></div>
<div><label>Можем начать</label><input name="start" type="date"></div><div><label>Гарантия, мес.</label><input name="warranty" inputmode="numeric"></div></div>
<label>Комментарий: что входит, что нет</label><textarea name="comment" rows="3"></textarea></div>
<div class="card"><label>Мои специальности</label><div class="trades">${TRADES.map(([k, title]) => `<label class="chip"><input type="checkbox" name="trade" value="${k}">${esc(title)}</label>`).join('')}</div>
<label class="check" style="margin-top:14px"><input type="checkbox" name="listed" value="1"><span>Показывать моё имя, телефон и рейтинг по замерам другим заказчикам СтройПлан 3D в моём городе</span></label>
<p class="muted">Необязательно. В каталог «Проверено замерами» попадают имя, компания, телефон, специальности и рейтинг по замерам приёмки — чтобы заказчики вашего города могли вам позвонить. На этот номер придёт код — запись появится только после его ввода. Показываем после приёмок у двух разных заказчиков. Убрать себя — на вашей странице рейтинга, тоже по коду.</p>
<button ${t.closed ? 'disabled' : ''}>Отправить предложение</button></div></form>
<p class="muted">Подготовлено в приложении СтройПлан 3D.</p></main>
<script>const f=document.querySelector('form');function sum(){let s=0;document.querySelectorAll('.price').forEach(i=>{const v=parseFloat((i.value||'').replace(/\\s/g,'').replace(',','.'));if(v>0)s+=v*parseFloat(i.dataset.q)});document.getElementById('total').textContent=Math.round(s).toLocaleString('ru-RU')+' ₽'}f.addEventListener('input',sum)</script>${seenScript(`/t/${t.id}`)}
</body></html>`;
}

export function thanks(id, result) {
  const t = readTender(id);
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Спасибо</title>${style}</head>
<body><header><small>ПРЕДЛОЖЕНИЕ ОТПРАВЛЕНО</small><h1>${esc(t.title)}</h1></header><main><div class="card"><p class="ok">Готово — заказчик видит ваше предложение.</p>
<p>Итого: <span class="total">${money(result.total)}</span></p>${result.missing ? `<p class="muted">Без цены строк: ${result.missing}.</p>` : ''}
<p class="muted">Чтобы изменить цену — отправьте форму ещё раз с тем же телефоном.</p><p><a href="/t/${t.id}">← к смете</a></p></div>
${result.verify?.id ? codeForm(result.verify, 'Запись в каталог «Проверено замерами»') : result.verify?.error ? `<div class="card muted">Каталог: ${esc(result.verify.error)}</div>` : ''}</main></body></html>`;
}

/** Форма ввода кода из SMS. */
export function codeForm(verify, what) {
  return `<form class="card" method="post" action="/verify"><b>${esc(what)}</b><p class="muted">Мы отправили код на ${esc(verify.phone)}. Введите его — без кода запись не изменится.</p>
<input type="hidden" name="request" value="${esc(verify.id)}"><input name="code" inputmode="numeric" autocomplete="one-time-code" placeholder="Код из SMS" required><button>Подтвердить</button></form>`;
}

export function confirmedPage(result) {
  const text = result.action === 'unlist' ? 'Вы убраны из каталога «Проверено замерами».' : 'Номер подтверждён — запись в каталоге «Проверено замерами» сохранена. Её увидят заказчики после приёмок у двух разных заказчиков.';
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Готово</title>${style}</head>
<body><header><small>СТРОЙПЛАН 3D</small><h1>Готово</h1></header><main><div class="card"><p class="ok">${esc(text)}</p><p><a href="/c/${esc(result.cid)}">Страница рейтинга</a></p></div></main></body></html>`;
}

export function unlistPage(cid, verify) {
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Убрать из каталога</title>${style}</head>
<body><header><small>СТРОЙПЛАН 3D</small><h1>Убрать из каталога</h1></header><main>${codeForm(verify, 'Удаление из каталога')}<p><a href="/c/${esc(cid)}">← назад</a></p></main></body></html>`;
}

export function errorPage(message) {
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Ошибка</title>${style}</head>
<body><header><small>СТРОЙПЛАН 3D</small><h1>Не получилось</h1></header><main><div class="card">${esc(message)}<p><a href="javascript:history.back()">← назад</a></p></div></main></body></html>`;
}

export function contractorPage(cid) {
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(cid))) throw new ApiError(404, 'Не найдено.');
  const c = contractors()[cid];
  // На открытой странице — только приёмки с согласием заказчика на публикацию (publish).
  const shown = (c?.reviews || []).filter((x) => x.publish === true);
  const r = ratingOf({ reviews: shown });
  if (!c || (!r && !c.listed)) throw new ApiError(404, 'У подрядчика ещё нет приёмок.');
  const share = r?.share == null ? '—' : `${Math.round(r.share * 100)} %`;
  const listed = c.listed ? `<div class="card muted">В каталоге «Проверено замерами» с ${esc(String(c.listed.at || '').slice(0, 10))}${c.listed.city ? ` · ${esc(c.listed.city)}` : ''}. </div>
<form class="card" method="post" action="/c/${esc(cid)}/unlist"><b>Это вы? Убрать себя из каталога</b><p class="muted">Введите номер из записи — придёт код.</p><input name="phone" inputmode="tel" required><button>Получить код</button></form>` : '';
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(c.name)} — рейтинг по замерам</title>${style}</head>
<body><header><small>РЕЙТИНГ ПО ЗАМЕРАМ</small><h1>${esc(c.name)}</h1><div>${esc(c.company || '')}</div></header><main>
<div class="card"><div class="total">${share} проверок в норме</div><p class="muted">${r ? `${r.checks} проверок на ${r.objects} объектах · замечаний ${r.defects}` : 'Приёмок пока нет'}. Проверки — лидаром iPhone по нормам СП 71.13330 при приёмке работ заказчиком, не отзывы.</p></div>
${listed}
${shown.slice(-10).reverse().map((x) => `<div class="card row"><div class="name">${esc(x.city || 'Объект')} · ${esc(x.at.slice(0, 10))}</div><div>${x.ok} из ${x.checks} в норме</div></div>`).join('')}
<p class="muted">Подготовлено в приложении СтройПлан 3D.</p></main></body></html>`;
}
