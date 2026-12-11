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
  return new Set((c?.reviews || []).map((r) => r.by || `tender:${r.tender}`)).size;
}

/** Рейтинг по замерам: доля проверок в норме по всем приёмкам подрядчика. */
export function rating(cid) { return ratingOf(contractors()[cid]); }

// ---------- приложение заказчика ----------

export function create(installId, body) {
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
    lines, bids: [], winner: null, closed: false,
  };
  writeTender(tender);
  return { id: tender.id, url: `${base()}/t/${tender.id}`, lines: lines.length, received: received.length };
}

function ownerView(t) {
  const all = contractors();
  return {
    id: t.id, url: `${base()}/t/${t.id}`, title: t.title, city: t.city, createdAt: t.createdAt, closed: t.closed, winner: t.winner,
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
  t.winner = bidId; t.closed = true;
  writeTender(t);
  return ownerView(t);
}

/** Итог приёмки лидаром → в рейтинг выбранного подрядчика (один раз на тендер, можно обновить). */
export function review(installId, id, body) {
  const t = readTender(id);
  if (t.owner !== installId) throw new ApiError(404, 'Тендер не найден.');
  const bid = t.bids.find((b) => b.id === t.winner);
  if (!bid) throw new ApiError(400, 'Сначала выберите подрядчика.');
  const checks = Math.max(0, Math.min(500, Math.round(Number(body?.checks) || 0)));
  const ok = Math.max(0, Math.min(checks, Math.round(Number(body?.ok) || 0)));
  if (checks < 3) throw new ApiError(400, 'Нужно хотя бы 3 проверки приёмки.');
  const all = contractors();
  const c = all[bid.contractorId] ||= { name: bid.name, company: bid.company, reviews: [] };
  c.name = bid.name; c.company = bid.company;
  // Один заказчик — одна приёмка этого подрядчика в рейтинге (раньше рейтинг накручивался своими тендерами).
  const by = crypto.createHash('sha256').update(`tender-owner:${installId}`).digest('hex').slice(0, 16);
  c.reviews = c.reviews.filter((r) => r.tender !== t.id && r.by !== by);
  c.reviews.push({ tender: t.id, by, city: t.city, checks, ok, defects: Math.max(0, Math.round(Number(body?.defects) || 0)), at: new Date().toISOString() });
  saveContractors(all);
  return { rating: rating(bid.contractorId), contractorUrl: `${base()}/c/${bid.contractorId}` };
}

// ---------- страница подрядчика (браузер, без приложения) ----------

export function bid(id, form, ip) {
  const t = readTender(id);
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
  // Каталог «Проверено замерами»: только с явной галочки согласия (152‑ФЗ). Без галочки — подрядчик из каталога уходит.
  const listed = ['1', 'on', 'yes'].includes(String(form.get('listed') || ''));
  const all = contractors();
  if (listed) {
    const c = all[cid] ||= { name, company: entry.company, reviews: [] };
    c.listed = { at: c.listed?.at || new Date().toISOString(), city: t.city, trades, name, company: entry.company, phone: entry.phone };
    saveContractors(all);
  } else if (all[cid]?.listed) {
    delete all[cid].listed;
    saveContractors(all);
  }
  return { total: entry.total, missing: entry.missing, listed };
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
    if (!l || !r || normalizePlace(l.city) !== want) continue;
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
  const t = readTender(id);
  const rows = t.lines.map((l) => `<div class="row"><div class="name">${esc(l.name)}<div class="qty">${esc(String(l.quantity).replace('.', ','))} ${esc(l.unit)}</div></div>
<input class="price" name="p${l.i}" inputmode="decimal" placeholder="₽ за ${esc(l.unit || 'ед.')}" data-q="${l.quantity}"></div>`).join('');
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>${esc(t.title)} — тендер СметаПро</title>${style}</head><body><header><small>ТЕНДЕР ПО ТОЧНОЙ СМЕТЕ</small><h1>${esc(t.title)}</h1>
<div>${esc(t.city)}${t.closed ? ' · <b>подрядчик уже выбран</b>' : ''}</div></header><main>
${t.about ? `<div class="card">${esc(t.about).replace(/\n/g, '<br>')}</div>` : ''}
<div class="card muted">Объёмы посчитаны по 3D‑обмеру объекта в приложении СметаПро. Впишите вашу цену за единицу (работа + материалы, если покупаете вы) — заказчик сравнит предложения. Ваш рейтинг строится по замерам приёмки, а не по отзывам.</div>
<form method="post" action="/t/${t.id}"><div class="card">${rows}<div class="row"><div class="name"><b>Итого</b></div><div class="total" id="total">0 ₽</div></div></div>
<div class="card"><div class="grid"><div><label>Имя или бригада*</label><input name="name" required></div><div><label>Компания</label><input name="company"></div>
<div><label>Телефон*</label><input name="phone" inputmode="tel" required></div><div><label>Срок работ, дней</label><input name="days" inputmode="numeric"></div>
<div><label>Можем начать</label><input name="start" type="date"></div><div><label>Гарантия, мес.</label><input name="warranty" inputmode="numeric"></div></div>
<label>Комментарий: что входит, что нет</label><textarea name="comment" rows="3"></textarea></div>
<div class="card"><label>Мои специальности</label><div class="trades">${TRADES.map(([k, title]) => `<label class="chip"><input type="checkbox" name="trade" value="${k}">${esc(title)}</label>`).join('')}</div>
<label class="check" style="margin-top:14px"><input type="checkbox" name="listed" value="1"><span>Показывать моё имя, телефон и рейтинг по замерам другим заказчикам СметаПро в моём городе</span></label>
<p class="muted">Необязательно. В каталог «Проверено замерами» попадают имя, компания, телефон, специальности и рейтинг по замерам приёмки — чтобы заказчики вашего города могли вам позвонить. Показываем только после первой приёмки. Убрать себя — отправьте любое предложение без этой галочки.</p>
<button ${t.closed ? 'disabled' : ''}>Отправить предложение</button></div></form>
<p class="muted">Подготовлено в приложении СметаПро.</p></main>
<script>const f=document.querySelector('form');function sum(){let s=0;document.querySelectorAll('.price').forEach(i=>{const v=parseFloat((i.value||'').replace(/\\s/g,'').replace(',','.'));if(v>0)s+=v*parseFloat(i.dataset.q)});document.getElementById('total').textContent=Math.round(s).toLocaleString('ru-RU')+' ₽'}f.addEventListener('input',sum)</script>
</body></html>`;
}

export function thanks(id, result) {
  const t = readTender(id);
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Спасибо</title>${style}</head>
<body><header><small>ПРЕДЛОЖЕНИЕ ОТПРАВЛЕНО</small><h1>${esc(t.title)}</h1></header><main><div class="card"><p class="ok">Готово — заказчик видит ваше предложение.</p>
<p>Итого: <span class="total">${money(result.total)}</span></p>${result.missing ? `<p class="muted">Без цены строк: ${result.missing}.</p>` : ''}
<p class="muted">Чтобы изменить цену — отправьте форму ещё раз с тем же телефоном.</p><p><a href="/t/${t.id}">← к смете</a></p></div></main></body></html>`;
}

export function errorPage(message) {
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Ошибка</title>${style}</head>
<body><header><small>СМЕТАПРО</small><h1>Не получилось</h1></header><main><div class="card">${esc(message)}<p><a href="javascript:history.back()">← назад</a></p></div></main></body></html>`;
}

export function contractorPage(cid) {
  if (!/^[A-Za-z0-9_-]{12}$/.test(String(cid))) throw new ApiError(404, 'Не найдено.');
  const c = contractors()[cid];
  const r = rating(cid);
  if (!c || !r) throw new ApiError(404, 'У подрядчика ещё нет приёмок.');
  const share = r.share == null ? '—' : `${Math.round(r.share * 100)} %`;
  const listed = c.listed ? `<div class="card muted">В каталоге «Проверено замерами» с ${esc(String(c.listed.at || '').slice(0, 10))}${c.listed.city ? ` · ${esc(c.listed.city)}` : ''}. Чтобы убрать себя из каталога, отправьте любое предложение в тендере без галочки «Показывать моё имя…».</div>` : '';
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(c.name)} — рейтинг по замерам</title>${style}</head>
<body><header><small>РЕЙТИНГ ПО ЗАМЕРАМ</small><h1>${esc(c.name)}</h1><div>${esc(c.company || '')}</div></header><main>
<div class="card"><div class="total">${share} проверок в норме</div><p class="muted">${r.checks} проверок на ${r.objects} объектах · замечаний ${r.defects}. Проверки — лидаром iPhone по нормам СП 71.13330 при приёмке работ заказчиком, не отзывы.</p></div>
${listed}
${c.reviews.slice(-10).reverse().map((x) => `<div class="card row"><div class="name">${esc(x.city || 'Объект')} · ${esc(x.at.slice(0, 10))}</div><div>${x.ok} из ${x.checks} в норме</div></div>`).join('')}
<p class="muted">Подготовлено в приложении СметаПро.</p></main></body></html>`;
}
