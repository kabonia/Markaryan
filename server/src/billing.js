// Credits and plans: every paid AI function costs credits, credits come from plans and packs
// bought on the website (ЮKassa: СБП and cards, Russia) or in the app (App Store in‑app purchases, USA and the rest).
// Off until BILLING_ENABLED=1, so the app keeps working while payments are being connected.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError } from './util.js';
import * as pricing from './pricing.js';
import { fingerprint } from './guard.js';
import * as aliases from './aliases.js';
import { keepCopy, readState, renewCopies, rewriteLog } from './files.js';

export const enabled = () => process.env.BILLING_ENABLED === '1';
export const WELCOME_CREDITS = Number(process.env.BILLING_WELCOME || 10);
/**
 * Вопрос Нике — голосом, текстом или в «Помощи» — везде одинаково: столько в день бесплатно, дальше PRICES.helper кредит за
 * ответ. Озвученный ответ входит в вопрос (answer-voice.js): отдельно голос не считается и не списывается.
 */
export const HELPER_FREE_PER_DAY = Number(process.env.BILLING_HELPER_FREE || 20);
/** Бесплатно в день — вопросы Нике; остальные функции — за кредиты с первого раза. */
export const FREE_PER_DAY = { helper: HELPER_FREE_PER_DAY };
/**
 * Чья бесплатная квота дня: голосовой помощник (assistant) — это тот же помощник, только голосом и с действиями в
 * приложении, поэтому он тратит общую с помощником квоту (BILLING_HELPER_FREE в день на всё вместе), а не свою.
 */
export const FREE_POOL = { assistant: 'helper' };
/** Прежние версии считали в той же квоте и озвучку (tts): её незаконченные записи возвращаются туда же. */
const freeKind = (kind) => (kind === 'tts' ? 'helper' : FREE_POOL[kind] ?? kind);
/** Вопрос Нике или помощнику поддержки (одна цена, одна квота, голос ответа внутри). */
export const isQuestion = (kind) => kind === 'helper' || FREE_POOL[kind] === 'helper';
/**
 * Подарочные кредиты — подлинному приложению на настоящем iPhone (App Attest), не больше WELCOME_PER_IP новых установок с
 * одного адреса за 30 дней и не больше дневного лимита на всех (дальше — на следующий день).
 */
const WELCOME_PER_IP = 10;
const WELCOME_PER_DAY = Number(process.env.BILLING_WELCOME_PER_DAY || 40);
/** Бесплатных вызовов по дневным квотам (помощник, примерка, 4K) в сутки на всех вместе; дальше — по цене. */
const FREE_CALLS_PER_DAY = Number(process.env.BILLING_FREE_CALLS_PER_DAY || 3000);

// ---------- бюджет вызова ----------
/**
 * Комиссия App Store (APPLE_SMALL_BUSINESS=1 — программа Small Business) и CREDIT_FLOOR_RUB — нижняя опора кредита. Бюджет вызова
 * ИИ = кредиты вызова × CREDIT_FLOOR_RUB: ни один вызов не выходит за свою цену, при любой модели и длине ответа.
 */
export const APPLE_COMMISSION = pricing.APPLE_COMMISSION;
export const CREDIT_FLOOR_RUB = pricing.CREDIT_FLOOR_RUB;
/** Рублей в долларе: при пересчёте расхода на ИИ и при учёте покупок App Store. */
export const RUB_PER_USD_COST = Number(process.env.BILLING_RUB_PER_USD_COST || 90);
export const RUB_PER_USD_INCOME = Number(process.env.BILLING_RUB_PER_USD_INCOME || 80);
const TAX = 0.06;
const YOOKASSA_FEE = 0.035;
/** Сложный ответ может стоить сверх цены ещё до столько же кредитов (смета — до половины), только из баланса и по факту. */
const EXTRA_SHARE = { smeta: 0.5 };
/** Потолок одного бесплатного вызова (помощник по дневной квоте), ₽. */
const FREE_CALL_RUB = 2;
/** Пробный период подписки: кредиты на пробу (один раз на аккаунт), полный пакет — с первой оплатой. */
export const TRIAL_CREDITS = Number(process.env.BILLING_TRIAL_CREDITS ?? 20);
export const TRIAL_DAYS = Number(process.env.BILLING_TRIAL_DAYS || 7);
const round2 = (x) => Math.round(x * 100) / 100;
/** Уже потраченное на ИИ ($) — в кредитах, по нижней опоре. */
export const creditsFor = (usd) => Math.max(0, Math.ceil((Number(usd) || 0) * RUB_PER_USD_COST / CREDIT_FLOOR_RUB - 1e-9));

/**
 * Credits per use — цены функций в кредитах: сборкам без цены по размеру задачи и как единица пакета. Меньше 1 кредита цены не
 * бывает. Как меняется средний расход — `node scripts/cost-report.mjs 7`.
 */
export const PRICES = {
  helper: 1,          // вопрос после HELPER_FREE_PER_DAY бесплатных — вместе с озвученным ответом (меньше 1 кредита нельзя)
  assistant: 1,       // тот же вопрос голосом: общая бесплатная квота дня, потом 1 кредит
  chat: 2,            // вопрос сильной модели
  material: 1,        // «свой материал»
  priceEstimate25: 7, // цены по рынку со ссылками: лист до 25 строк
  imageEdit: 4,       // фотореалистичный кадр
  image: 4,
  vision: 3,          // счёт и анализ по фото
  json: 7,            // дизайн‑концепция комнаты и план по картинке
  smeta: 18,          // смета по документам до 2 листов / 6 000 знаков
  smetaPage: 8,       // каждый следующий лист
  houseRoof: 1,       // только прямой вызов API: в приложении крыша по фото входит в «Макет дома снаружи»
  houseScan: 7,       // макет дома снаружи (раньше «3D‑обмер дома») с крышей по фото; при неудаче — возврат
  photo3d: 6,         // фото‑3D скан на видеокарте; при неудаче — возврат
  walk4: 1,           // «Кино‑прогулка»: 1 кредит за каждые 4 кадра
  enhance: 1,         // «Улучшить до 4K» на видеокарте
  finish: 1,          // «Примерка отделки» на видеокарте
};
/** Бюджет кадра из пакета: пакеты собраны, когда кадр стоил 2 кредита. За кредиты — по новой цене. */
export const PACK_UNIT_CREDITS = { imageEdit: 2, image: 2 };
export const SMETA_MAX_PAGES = 100;
export const TEXT_PER_PAGE = 6000;

/**
 * Price of one call. units: {pages, textChars} for estimates from documents, {items} for market estimates.
 * Цена по размеру задачи (units.v2, новые сборки): кредиты уже посчитаны для этой задачи (pricing.quote).
 */
export function price(kind, units = {}) {
  // Вопрос Нике — всегда по одной цене, какой бы длинной ни была переписка: её и показывает приложение.
  if (isQuestion(kind)) return PRICES[kind];
  if (units?.v2 && Number.isFinite(units.credits)) return Math.max(1, Math.round(units.credits));
  if (kind === 'smeta') {
    const sheets = Math.min(units.pages || 0, SMETA_MAX_PAGES) + Math.ceil((units.textChars || 0) / TEXT_PER_PAGE);
    return PRICES.smeta + Math.max(0, sheets - 2) * PRICES.smetaPage;
  }
  if (kind === 'priceEstimate') return Math.max(1, Math.ceil((units.items || 0) / 25)) * PRICES.priceEstimate25;
  if (kind === 'walk') return Math.max(1, Math.ceil((units.frames || 8) / 4)) * PRICES.walk4;
  return PRICES[kind] ?? 0;
}

/** What can be bought. Russia: rubles on the website (ЮKassa); App Store: the apple ids (set up in App Store Connect). */
export const PRODUCTS = [
  // Подписка выгоднее пакетов: Про‑месяц — 100 кр. за $12,99 ($0,130 за кредит; 100 кредитов отдельно — $0,150),
  // Про‑год и Бизнес — $0,125 за кредит.
  { id: 'pro_month', title: 'СтройПлан 3D Про — 1 месяц', titleEn: 'BuildPlan 3D Pro — monthly', plan: 'pro', days: 31, credits: 100, rub: 990, usd: 12.99, apple: 'smetapro.pro.monthly2', appleOld: ['smetapro.pro.monthly'] },
  { id: 'pro_year', title: 'СтройПлан 3D Про — 1 год', titleEn: 'BuildPlan 3D Pro — yearly', plan: 'pro', days: 366, credits: 80, monthly: true, rub: 9490, usd: 119.99, apple: 'smetapro.pro.yearly2', appleOld: ['smetapro.pro.yearly'] },
  { id: 'business_month', title: 'СтройПлан 3D Бизнес — 1 месяц', titleEn: 'BuildPlan 3D Business — monthly', plan: 'business', days: 31, credits: 360, rub: 3490, usd: 44.99, apple: 'smetapro.business.monthly2', appleOld: ['smetapro.business.monthly'] },
  { id: 'credits_100', title: '100 кредитов', titleEn: '100 credits', credits: 100, rub: 1190, usd: 14.99, apple: 'smetapro.v2.credits.100', appleOld: ['smetapro.credits.100'] },
  { id: 'credits_500', title: '500 кредитов', titleEn: '500 credits', credits: 500, rub: 5490, usd: 69.99, apple: 'smetapro.v2.credits.500', appleOld: ['smetapro.credits.500'] },
  { id: 'credits_1500', title: '1500 кредитов', titleEn: '1500 credits', credits: 1500, rub: 14990, usd: 189.99, apple: 'smetapro.v2.credits.1500', appleOld: ['smetapro.credits.1500'] },
];
/**
 * Пакеты функций (01.12 — два на продажу): человек покупает набор под задачу, а не кредиты. Пока в пакете есть единицы
 * функции — кредиты не тратятся; ИИ не справился — единица возвращается. В пакете дешевле, чем те же функции за кредиты.
 */
export const PACKS = [
  { id: 'pack_renovation', title: 'Ремонт квартиры', titleEn: 'Apartment renovation', rub: 1790, usd: 22.99, apple: 'smetapro.v2.pack.renovation', appleOld: ['smetapro.pack.renovation'],
    grants: { json: 6, imageEdit: 20, priceEstimateItem: 100, smeta: 1, smetaPage: 4, vision: 5 },
    includes: '6 дизайн‑концепций, 20 фотореалистичных кадров, цены рынка на 100 позиций, 1 смета по документам до 260 позиций, 5 разборов фото' },
  { id: 'pack_smeta', title: 'Смета по проекту', titleEn: 'Project estimate', rub: 990, usd: 13.99, apple: 'smetapro.v2.pack.smeta', appleOld: ['smetapro.pack.smeta'],
    grants: { smeta: 1, smetaPage: 8, priceEstimateItem: 40 },
    includes: '1 смета по документам до 420 позиций, цены рынка на 40 позиций' },
];
/**
 * Сняты с продажи 01.12: у купивших остаются единицы, покупка, которую App Store пришлёт позже, тоже засчитается,
 * но в списке товаров их нет.
 */
export const RETIRED_PACKS = [
  { id: 'pack_house', title: 'Макет дома снаружи', titleEn: 'House exterior model', rub: 390, usd: 5.49, apple: 'smetapro.pack.house',
    grants: { houseScan: 1, imageEdit: 6, chat: 3 } },
  { id: 'pack_room', title: 'Дизайн комнаты', titleEn: 'Room design', rub: 790, usd: 10.99, apple: 'smetapro.pack.room',
    grants: { json: 3, imageEdit: 10, priceEstimateItem: 30, material: 5 } },
  { id: 'pack_smeta3', title: '3 сметы по проектам', titleEn: '3 project estimates', rub: 4290, usd: 59.99, apple: 'smetapro.pack.smeta3',
    grants: { smeta: 3, smetaPage: 24, priceEstimateItem: 120 } },
  { id: 'pack_object', title: 'Объект под ключ', titleEn: 'Turnkey project', rub: 1090, usd: 14.99, apple: 'smetapro.pack.object',
    grants: { houseScan: 1, json: 2, imageEdit: 10, priceEstimateItem: 100, vision: 5, chat: 5 } },
  { id: 'pack_foreman', title: 'Прораб на месяц', titleEn: 'Site manager — month', rub: 1390, usd: 18.99, apple: 'smetapro.pack.foreman',
    grants: { vision: 20, chat: 20, material: 10, helper: 300 } },
];
for (const pack of PACKS) PRODUCTS.push({ ...pack, credits: 0 });

/**
 * Не показывать в приложении, пока Apple их не одобрил (01.12 на проверке только 100 и 500 кредитов и пакет «Смета»):
 * проверяющий видит только то, что можно купить. Покупка по ним всё равно засчитается. Список — BILLING_HIDDEN (через запятую).
 */
export const HIDDEN_PRODUCTS = new Set((process.env.BILLING_HIDDEN ?? 'pro_month,pro_year,business_month,credits_1500,pack_renovation')
  .split(',').map((x) => x.trim()).filter(Boolean));
export const product = (id) => PRODUCTS.find((p) => p.id === id || p.apple === id || (p.appleOld || []).includes(id))
  ?? RETIRED_PACKS.map((pack) => ({ ...pack, credits: 0 })).find((p) => p.id === id || p.apple === id);

// ---------- storage ----------

const file = () => path.join(config.dataDir, 'billing.json');
const ledgerFile = () => path.join(config.dataDir, 'billing-ledger.log');
let state = null;
function load() {
  if (state) return state;
  const found = readState(file(), { accounts: {}, refs: {}, welcome: {} });
  state = found.state;
  state.accounts ||= {}; state.refs ||= {}; state.welcome ||= {}; state.revenue ||= {}; state.devGift ||= {};
  if ('from' in found) { catchUp(state, found.from ?? 0); flush(); }
  // С какого времени записывается, когда приложение открывали (acc.seenAt): до него молчание установки ничего не значит.
  state.seenFrom ||= Date.now();
  reconcile(state);
  migrateSandbox(state);
  migratePlaces(state);
  for (const [from, to] of aliases.pairs()) follow(state, from, to);
  return state;
}
/**
 * Номер гостя, который вошёл в аккаунт, дальше значит этот аккаунт: `accounts[from]` — та же запись, что `accounts[to]`. В файл и
 * в перебор всех счетов она второй раз не попадает.
 */
function follow(s, from, to) {
  if (s.accounts[from] && Object.prototype.propertyIsEnumerable.call(s.accounts, from)) merge(s, from, to);
  Object.defineProperty(s.accounts, from, { get: () => s.accounts[to], enumerable: false, configurable: true });
}
/**
 * Файл балансов был повреждён, взята копия: что изменилось после неё, досчитываем по журналу операций — в его строках есть
 * остаток. Пакеты и подписки журнал целиком не хранит: чьи менялись — в журнале сервера, для проверки руками.
 */
function catchUp(s, from) {
  const seen = new Set(), check = new Set();
  for (const line of ledgerBackward(['"balance":'], 64 * 1024 * 1024)) {
    let e;
    try { e = JSON.parse(line); } catch { continue; }
    if (!e || Date.parse(e.at) < from - 1_000) break;
    if (e.used || e.product) check.add(e.installId);
    if (e.type === 'grant' && e.ref) s.refs[e.ref] ??= { installId: e.installId, product: e.product, source: e.source, at: e.at, credits: e.credits, net: e.net };
    if (seen.has(e.installId) || !Number.isFinite(e.balance)) continue;
    seen.add(e.installId);
    (s.accounts[e.installId] ??= { code: uniqueCode(e.installId), credits: 0, createdAt: e.at, welcomePending: false, netRub: 0, costRub: 0, freeRub: 0 }).credits = e.balance;
  }
  console.error(`[billing] балансы досчитаны по журналу: аккаунтов ${seen.size}${check.size ? `; проверить пакеты и подписки: ${[...check].slice(0, 50).map((id) => s.accounts[id]?.code ?? id).join(', ')}` : ''}`);
}
/** Часть файла, которой у прежних версий не было. */
const part = (s, name) => (s[name] ||= {});
const MONTH_MS = 30 * 86_400_000;
/** Адреса в счётчиках подарков хранятся отпечатками (раньше — как есть); старше 30 дней не нужны вовсе. */
const placeOf = (ip) => (ip ? fingerprint('ip', ip) : '');
function migratePlaces(s) {
  const rename = (list) => { for (const key of Object.keys(list)) if (/[.:]/.test(key)) { list[placeOf(key)] = list[key]; delete list[key]; } };
  rename(s.welcome);
  for (const round of Object.values(s.devGift)) if (round?.ips) rename(round.ips);
  forgetOldPlaces(s);
}
/** И в журнале операций прежних версий — один раз, после запуска. */
export async function hideOldPlaces() {
  if (load().placesHidden) return;
  await rewriteLog(ledgerFile(), (line) => line.replace(/"ip":"([^"]*[.:][^"]*)"/, (_, ip) => `"ip":"${placeOf(ip)}"`));
  load().placesHidden = true;
  save();
}
function forgetOldPlaces(s, now = Date.now()) {
  for (const [key, times] of Object.entries(s.welcome)) if (!Array.isArray(times) || !times.some((t) => now - t < MONTH_MS)) delete s.welcome[key];
}
/**
 * Тестовые покупки, сделанные до лимитов за сутки (сервер сборки 161): бесплатный расход считается против лимита только
 * с этого запуска (раньше он не считался), счётчик «за 30 дней» — не счётчик суток.
 */
function migrateSandbox(s) {
  for (const acc of Object.values(s.accounts)) {
    const box = acc?.sandbox;
    if (!box || box.freeBase !== undefined) continue;
    box.freeBase = acc.freeCostRub || 0;
    if (box.since !== undefined) { delete box.since; box.rub = 0; }
  }
}
/** Последние записи журнала операций (хвост 8 МБ), в порядке времени. */
function ledgerTail() {
  let text = '';
  try {
    const fd = fs.openSync(ledgerFile(), 'r');
    try {
      const size = fs.fstatSync(fd).size, tail = Math.min(size, 8 * 1024 * 1024);
      const buf = Buffer.alloc(tail);
      fs.readSync(fd, buf, 0, tail, size - tail);
      text = buf.toString('utf8');
    } finally { fs.closeSync(fd); }
  } catch { return []; }
  const entries = [];
  for (const line of text.split('\n')) {
    if (!line.startsWith('{')) continue;
    try { entries.push(JSON.parse(line)); } catch { /* оборванная строка */ }
  }
  return entries;
}
/** Установки, у которых при загрузке остаток взят из журнала, а не из billing.json. */
let fromLedger = new Set();
/**
 * При запуске: баланс из billing.json сверяется с журналом операций. Если записи журнала новее файла (сервер упал
 * до записи файла), баланс берётся из журнала — последняя запись с остатком по каждой установке. Читается хвост журнала.
 */
function reconcile(s) {
  let since = 0;
  try { since = fs.statSync(file()).mtimeMs; } catch { /* файла нет — сверять не с чем, кроме журнала */ }
  const latest = new Map();
  for (const e of ledgerTail()) {
    if (!e.installId || !Number.isFinite(e.balance) || !(Date.parse(e.at) > since)) continue;
    latest.set(e.installId, e.balance);
  }
  fromLedger = new Set(latest.keys());
  let fixed = 0;
  for (const [installId, balance] of latest) {
    const acc = s.accounts[installId];
    if (acc && acc.credits !== balance) { acc.credits = balance; fixed += 1; }
  }
  if (fixed) console.warn(`[billing] при запуске баланс ${fixed} аккаунтов восстановлен по журналу операций`);
}
// Запись баланса: изменения одного такта (и соседних, в пределах SAVE_DELAY_MS) пишутся одной записью, в фоне, атомарно
// (tmp + rename). Раньше весь файл синхронно переписывался 2–3 раза на каждый вызов ИИ и держал все запросы.
// Журнал операций (billing-ledger.log) по‑прежнему дописывается сразу — по нему восстанавливается любая операция.
const SAVE_DELAY_MS = 200;
let saveTimer = null;
let saving = null;
let dirtyAgain = false;
let saveTarget = null;
/** Номер последней срочной записи (flush): фоновая, начатая до неё, — со старым состоянием, и файла уже не трогает. */
let flushed = 0;
function save() {
  saveTarget = file();
  if (saveTimer) return;
  saveTimer = setTimeout(() => { saveTimer = null; writeSoon(); }, SAVE_DELAY_MS);
  saveTimer.unref?.();
}
function writeSoon() {
  writeLog();
  if (!state || !saveTarget) return;
  if (saving) { dirtyAgain = true; return; }
  const target = saveTarget;
  const tmp = `${target}.${process.pid}.tmp`;
  const data = JSON.stringify(state), before = flushed;
  saving = fs.promises.mkdir(path.dirname(target), { recursive: true })
    .then(() => keepCopy(target))
    .then(() => fs.promises.writeFile(tmp, data))
    // Проверка и замена файла — одним шагом: между ними срочной записи не встать.
    .then(() => { if (before === flushed) fs.renameSync(tmp, target); else fs.rmSync(tmp, { force: true }); })
    .catch((error) => console.error('[billing] save', error.message))
    .finally(() => { saving = null; if (dirtyAgain) { dirtyAgain = false; writeSoon(); } });
}
/** Записать баланс немедленно и синхронно (остановка сервера, тесты). */
export function flush() {
  if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
  if (!state) return;
  writeLog();
  fs.mkdirSync(config.dataDir, { recursive: true });
  keepCopy(file());
  const tmp = `${file()}.${process.pid}.sync.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(state));
  fs.renameSync(tmp, file());
  flushed += 1;
}
process.once('exit', () => { try { flush(); } catch { /* диск недоступен — журнал операций цел */ } });
/**
 * Деньги (покупка, возврат денег, компенсация, подарок, ежемесячное начисление) — на диск сразу, а не через 200 мс:
 * сбой между зачислением и записью не должен терять оплаченное. Фоновая запись, начатая раньше со старым состоянием,
 * поверх этой не ложится (writeSoon).
 */
function saveNow() {
  try {
    flush();
  } catch (error) {
    console.error('[billing] save now', error.message);
    save();
  }
}
function log(entry) {
  entry = { ...entry, installId: aliases.resolve(entry.installId) };
  if (isErased(entry.installId)) return; // вызов ещё шёл, когда человек удалил свои данные
  unlogged += `${JSON.stringify({ at: new Date().toISOString(), ...entry })}\n`;
  writeLog();
}
/** Строки журнала, которые ещё не на диске: кончилось место — баланс меняется всё равно, а они допишутся следующей записью. */
let unlogged = '';
function writeLog() {
  if (!unlogged) return;
  let size = null;
  try {
    fs.mkdirSync(config.dataDir, { recursive: true });
    size = fs.statSync(ledgerFile(), { throwIfNoEntry: false })?.size ?? 0;
    fs.appendFileSync(ledgerFile(), unlogged);
    unlogged = '';
  } catch (error) {
    console.error('[billing] журнал', error.message);
    // Записалась часть строк — убрать: в следующий раз они придут снова, целиком.
    try { if (size !== null) fs.truncateSync(ledgerFile(), size); } catch { /* файла ещё нет */ }
  }
}
/** For tests: забыть состояние в памяти — следующий вызов читает billing.json и журнал заново. */
export function reload() { if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; } state = null; codeIndex = null; }
/** For tests. */
export function reset() {
  if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
  saveTarget = null;
  state = { accounts: {}, refs: {}, welcome: {}, revenue: {}, devGift: {} }; codeIndex = null;
}

/** Account number the person types on the payment page: SP‑XXXX‑XXXX (no personal data). */
export function codeFor(installId, extra = 0) {
  const h = crypto.createHash('sha256').update(`smetapro:${installId}`).digest('hex').toUpperCase().replace(/[^0-9A-F]/g, '');
  // Номер уже занят другим аккаунтом (8 знаков — 4 млрд вариантов, совпадения у сотен тысяч аккаунтов неизбежны) —
  // длиннее на 4 знака: SP‑XXXX‑XXXX‑XXXX. Так оплата по номеру никогда не уйдёт другому человеку.
  return extra ? `SP-${h.slice(0, 4)}-${h.slice(4, 8)}-${h.slice(8, 8 + 4 * extra)}` : `SP-${h.slice(0, 4)}-${h.slice(4, 8)}`;
}
/** Номер аккаунта → установка; строится при первом поиске, дальше поддерживается при создании аккаунтов. */
let codeIndex = null;
function codes() {
  if (codeIndex) return codeIndex;
  codeIndex = new Map();
  for (const [id, acc] of Object.entries(load().accounts)) for (const code of [acc?.code, ...(acc?.codes || [])]) if (code && !codeIndex.has(code)) codeIndex.set(code, id);
  return codeIndex;
}
function uniqueCode(installId) {
  const index = codes();
  for (let extra = 0; extra < 6; extra += 1) {
    const code = codeFor(installId, extra);
    const owner = index.get(code);
    if (!owner || owner === installId) return code;
  }
  return `SP-${crypto.randomBytes(8).toString('hex').toUpperCase()}`;
}

/** Счётчики суток на всех: выданные подарки и бесплатные вызовы. */
function today(s) {
  const date = new Date().toISOString().slice(0, 10);
  if (s.day?.date !== date) { s.day = { date, welcome: 0, freeCalls: 0 }; forgetOldPlaces(s); }
  return s.day;
}
/** Покупки за 30 дней, ₽ (от них зависит число подарков в день). */
export function revenue30() {
  const s = load();
  const from = Date.now() - 30 * 86_400_000;
  return round2(Object.entries(s.revenue || {}).reduce((t, [day, rub]) => (Date.parse(day) >= from ? t + rub : t), 0));
}
/** Подарков в день: база и добавка по покупкам за 30 дней. */
export const welcomeCap = () => WELCOME_PER_DAY + Math.floor(revenue30() / 30 / 300);

/**
 * Человек за установкой — по номеру приложения на его Apple ID (appTransactionId, подписан Apple), отпечатком. По нему
 * подарок новичку даётся один раз, сколько бы раз приложение ни ставили заново. У каждого в семье номер свой.
 */
function notePerson(s, acc, id) {
  const who = fingerprint('person', id);
  if (acc.person === who) return false;
  acc.person = who;
  const people = part(s, 'people');
  // Подарок этой установке уже был (у прежних версий — без времени) — запомнить его за человеком.
  if (!acc.welcomePending && !acc.welcomeRefused) people[who] ||= { welcome: String(acc.welcomeAt || acc.createdAt).slice(0, 10) };
  // Не дали только из‑за общего адреса, а человек новый — подарок его.
  if (acc.welcomeRefused && !people[who]) { delete acc.welcomeRefused; acc.welcomePending = true; }
  return true;
}

function giveWelcome(s, acc, installId, ip) {
  const people = part(s, 'people'), place = placeOf(ip);
  if (acc.person && people[acc.person]?.welcome) {
    acc.welcomePending = false;
    log({ installId, type: 'welcome', credits: 0, reason: 'again' });
    return;
  }
  // Предел «с одного адреса» — для тех, про кого Apple ничего не сказала: семья и целый дом за одним адресом его не ждут.
  const recent = (s.welcome[place] || []).filter((t) => t > Date.now() - MONTH_MS);
  if (place && !acc.person && recent.length >= WELCOME_PER_IP) {
    acc.welcomePending = false; acc.welcomeRefused = true;
    log({ installId, type: 'welcome', credits: 0, reason: 'ip', ip: place });
    return;
  }
  const day = today(s);
  if (day.welcome >= welcomeCap()) return; // сегодня подарки кончились — придут в другой день, при следующем запросе
  day.welcome += 1;
  if (acc.person) people[acc.person] = { welcome: day.date }; else if (place) s.welcome[place] = [...recent, Date.now()];
  acc.credits += WELCOME_CREDITS;
  acc.freeRub = round2((acc.freeRub || 0) + WELCOME_CREDITS * CREDIT_FLOOR_RUB);
  acc.welcomePending = false;
  acc.welcomeAt = new Date().toISOString();
  log({ installId, type: 'welcome', credits: WELCOME_CREDITS, ...(place ? { ip: place } : {}) });
}

/**
 * Аккаунт установки. Подарочные кредиты — когда запрос пришёл от подлинного приложения (`attested`: сессия App Attest
 * или проверка выключена), иначе подарок ждёт. `person` — номер приложения на Apple ID человека, если Apple его подписала.
 */
export function account(installId, ip = '', { attested = false, person = null } = {}) {
  const s = load();
  let changed = false;
  if (!Object.hasOwn(s.accounts, installId)) {
    const code = uniqueCode(installId);
    codes().set(code, installId);
    // Данные этой установки удаляли: подарки у неё уже были, бесплатные вопросы за сегодня — тоже.
    const before = s.erased?.[fingerprint('install', installId)];
    s.accounts[installId] = { code, credits: 0, createdAt: new Date().toISOString(), welcomePending: WELCOME_CREDITS > 0 && (!before || Boolean(before.gift)), netRub: 0, costRub: 0, freeRub: 0,
      ...structuredClone(before?.had ?? {}) };
    changed = true;
  }
  const acc = s.accounts[installId];
  if (person && notePerson(s, acc, person)) changed = true;
  if (acc.welcomePending && attested) { giveWelcome(s, acc, installId, ip); changed = true; }
  if (changed) save();
  return acc;
}
/** Приложение на связи: по этому времени видно, застал ли человек продление подписки (на диск — не чаще раза в час). */
export function touch(installId, now = Date.now()) {
  const acc = load().accounts[installId];
  if (!acc) return;
  const stale = now - (acc.seenAt || 0) >= 3_600_000;
  acc.seenAt = now;
  if (stale) save();
}

/**
 * Аккаунт потратил на ИИ больше, чем принёс (оплаты + подарки по худшей цене кредита) — дальше только после проверки
 * поддержкой. Обычно так не бывает (вызовы ограничены бюджетом), это страховка: возврат денег за уже потраченное и т. п.
 * У аккаунта с тестовыми покупками App Store в счёт идёт и бесплатный расход с первой из них (пакет, перерисовки, сбои):
 * денег за них нет, лимит — запас этих покупок.
 */
const used = (acc) => (acc.costRub || 0) + (acc.sandbox ? Math.max(0, (acc.freeCostRub || 0) - (acc.sandbox.freeBase || 0)) : 0);
const allowance = (acc) => (acc.netRub || 0) + (acc.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB) + 100;
const overdrawn = (acc) => used(acc) > allowance(acc);
/** Чем объяснить остановку: у аккаунта только с тестовыми покупками — лимитом тестовых покупок, а не возвратом денег. */
const limitText = (acc) => (acc.sandbox && !(acc.netRub > 0) ? SANDBOX_LIMIT_TEXT
  : 'Функции ИИ для этого аккаунта приостановлены: расходы превысили оплату (например, после возврата денег за покупку). Напишите в поддержку — разберёмся.');
/**
 * Остановлены ли платные функции (перерисовки за счёт сервера тоже не даём): текст причины или null. `rub` — бюджет
 * вызова за наш счёт: у аккаунта с тестовыми покупками он вместе с резервом идущих вызовов не выходит за лимит.
 */
export function overdrawnText(installId, rub = 0) {
  const acc = enabled() ? load().accounts[installId] : null;
  if (!acc) return null;
  const extra = acc.sandbox ? heldRub(installId) + (Number(rub) || 0) : 0;
  return used(acc) + extra > allowance(acc) ? limitText(acc) : null;
}
export const isOverdrawn = (installId, rub = 0) => overdrawnText(installId, rub) !== null;

export function findByCode(code) {
  const wanted = String(code || '').toUpperCase().replace(/\s/g, '').replace(/[‐-―]/g, '-');
  if (!/^SP-[0-9A-F-]{8,40}$/.test(wanted)) return null;
  const s = load();
  const id = codes().get(wanted);
  return id && s.accounts[id] ? { installId: id, account: s.accounts[id] } : null;
}

// ---------- spending ----------

/**
 * Списание до вызова ИИ: бесплатная квота дня, единицы пакета или кредиты; 402 с понятным текстом, если не хватает.
 * Возвращает {credits — списано кредитов, free, pack, budgetUsd — сколько можно потратить на ИИ в этом вызове,
 * extraCredits — сколько кредитов можно дописать после вызова, если ответ вышел дороже цены}.
 * `live` — ответ отдаётся в этом же запросе (не задание со своим файлом): до settle, finish или refund операция
 * «идёт», и после перезапуска сервера её списание возвращается (recoverInterrupted).
 */
/** Виды, у которых бесплатное — только подлинному приложению (ATTEST_STRICT через запятую; tenders проверяет index.js). */
export const attestStrict = () => new Set(String(process.env.ATTEST_STRICT || '').split(',').map((k) => k.trim()).filter(Boolean));

export function chargeCall(installId, kind, units = {}, ip = '', { attested = false, ref, title, feature, live = false, maxCredits } = {}) {
  const base = Math.max(1, price(kind, units));
  // Цена со скидкой до потолка (кадр по рецепту — не дороже цены на кнопке): бюджет расхода на ИИ — по цене без потолка.
  // Только когда потолок задан: иначе бюджет — как раньше (кадр из пакета — по цене пакета, а не по цене в кредитах).
  const spend = units?.v2 && Number.isFinite(units.budgetCredits) ? Math.max(base, Math.round(units.budgetCredits)) : 0;
  // Номер операции (связывает списание с доплатой, возвратом и готовностью) и ссылка на результат (ключ задачи, номер задания).
  const op = newOp();
  ref = cleanRef(ref);
  title = cleanTitle(title);
  if (!enabled()) return { credits: 0, budgetUsd: (2 * Math.max(base, spend) * CREDIT_FLOOR_RUB) / RUB_PER_USD_COST, extraCredits: 0, op, ref };
  feature = FEATURES.has(feature) ? feature : undefined;
  const what = { op, ...(ref ? { ref } : {}), ...(title ? { title } : {}), ...(feature ? { feature } : {}), ...ledgerUnits(units), ...(live ? { live: true } : {}) };
  const running = live ? { live: true, quote: base } : {};
  const s = load();
  const acc = account(installId, ip, { attested });
  if (overdrawn(acc)) throw new ApiError(402, limitText(acc));
  const pool = freeKind(kind);
  // ATTEST_STRICT=tts,helper,…: бесплатная квота этих видов — только подлинному приложению (App Attest); иначе — за кредиты.
  const strict = attestStrict();
  const freeAllowed = attested || !(strict.has(pool) || strict.has(kind) || strict.has('all'));
  if (FREE_PER_DAY[pool] && freeAllowed) {
    // Бесплатная квота на сегодня (помощник, «Улучшить до 4K», примерка) — пока не кончился и общий лимит суток.
    const date = new Date().toISOString().slice(0, 10);
    if (acc.freeDay !== date) { acc.freeDay = date; acc.freeUsed = {}; }
    acc.freeUsed ||= {};
    const day = today(s);
    if ((acc.freeUsed[pool] || 0) < FREE_PER_DAY[pool] && day.freeCalls < FREE_CALLS_PER_DAY) {
      acc.freeUsed[pool] = (acc.freeUsed[pool] || 0) + 1;
      day.freeCalls += 1;
      remember(acc, { kind, used: {}, free: true, op, ref, ...running });
      log({ installId, type: 'free', kind, credits: 0, ...what });
      save();
      return { credits: 0, free: true, budgetUsd: FREE_CALL_RUB / RUB_PER_USD_COST, extraCredits: 0, op, ref };
    }
  }
  const fromPack = usePack(acc, kind, units);
  const amount = fromPack ? fromPack.credits : price(kind, units);
  if (fromPack) {
    // Остаток (например, листы сметы сверх пакета) — кредитами; если их не хватает, единицы пакета не тратятся.
    if (acc.credits < amount) throw noCredits(`Недостаточно кредитов: нужно ${amount} сверх пакета, на балансе ${acc.credits}.`, amount, acc);
    askBefore(kind, amount, maxCredits, acc);
    for (const [k, n] of Object.entries(fromPack.used)) acc.packs[k] -= n;
    remember(acc, { kind, used: fromPack.used, op, ref, charged: amount, ...running });
    acc.credits -= amount;
    log({ installId, type: 'pack', kind, used: fromPack.used, credits: -amount, balance: acc.credits, ...what });
  } else if (amount) {
    if (acc.credits < amount) {
      throw noCredits(`Недостаточно кредитов: нужно ${amount}, на балансе ${acc.credits}. Пополните баланс в Профиле → «Тарифы и баланс».`, amount, acc);
    }
    askBefore(kind, amount, maxCredits, acc);
    acc.credits -= amount;
    remember(acc, { kind, used: {}, op, ref, charged: amount, ...running });
    log({ installId, type: 'charge', kind, credits: -amount, balance: acc.credits, ...what });
  }
  save();
  const extraCredits = Math.min(Math.max(0, acc.credits), Math.ceil(base * (EXTRA_SHARE[kind] ?? 1)));
  const budgetBase = fromPack && units?.v2 && kind !== 'smeta' && kind !== 'priceEstimate'
    ? (PACK_UNIT_CREDITS[kind] ?? PRICES[kind] ?? base) + amount
    : (fromPack && PACK_UNIT_CREDITS[kind] ? PACK_UNIT_CREDITS[kind] : base);
  if (kind === 'smeta') {
    // У сметы свой бюджет ИИ (запас на доплату — только у новых сборок, где итог сверяется по факту). Цена по позициям (units.cap — «не больше M»
    // на экране): доплата по факту — только до потолка.
    const extra = Number.isFinite(units?.cap) ? Math.min(extraCredits, Math.max(0, Math.round(units.cap) - base)) : extraCredits;
    const credits = budgetBase + (units?.v2 ? extra : 0);
    return { credits: amount, pack: Boolean(fromPack), budgetUsd: smetaBudgetUsd(credits), extraCredits: extra, op, ref };
  }
  return { credits: amount, pack: Boolean(fromPack), budgetUsd: ((Math.max(budgetBase, spend) + extraCredits) * CREDIT_FLOOR_RUB) / RUB_PER_USD_COST, extraCredits, op, ref };
}

/** Не хватает кредитов: сколько нужно и сколько есть — приложение пишет «Не хватает 3 кредитов» и предлагает пополнить. */
function noCredits(message, amount, acc) {
  const error = new ApiError(402, message, { code: 'no_credits' });
  return Object.assign(error, { price: amount, balance: acc.credits });
}
/**
 * Без согласия не списываем. `maxCredits` — на сколько кредитов за этот ответ человек согласился (0 — ещё не спрашивали);
 * стоит дороже — вместо списания отказ с ценой (`ask_pay`): приложение спрашивает и повторяет запрос с тем же ключом.
 * Сборки, которые про согласие не знают, поля не присылают — для них всё как раньше.
 */
function askBefore(kind, amount, maxCredits, acc) {
  if (maxCredits === undefined || maxCredits === null || !(amount > Math.max(0, Number(maxCredits) || 0))) return;
  const text = isQuestion(kind) ? `Бесплатные вопросы на сегодня закончились. Дальше ${amount} ${creditsWord(amount)} за ответ.`
    : `Это стоит ${amount} ${creditsWord(amount)}.`;
  const error = new ApiError(402, text, { code: 'ask_pay' });
  throw Object.assign(error, { price: amount, balance: acc.credits });
}
/** «1 кредит», «3 кредита», «5 кредитов». */
export const creditsWord = (n) => {
  const h = Math.abs(n) % 100, t = h % 10;
  if (h >= 11 && h <= 14) return 'кредитов';
  return t === 1 ? 'кредит' : t >= 2 && t <= 4 ? 'кредита' : 'кредитов';
};

/** Бюджет ИИ сметы на `credits` кредитов. */
export const smetaBudgetUsd = (credits) => ((Number(credits) || 0) * CREDIT_FLOOR_RUB) / (1 + pricing.markup('smeta')) / RUB_PER_USD_COST;
/** Сколько $ расхода ИИ покрывают `credits` кредитов (потолок платной части задания). */
export const creditsWorthUsd = (credits) => ((Number(credits) || 0) * CREDIT_FLOOR_RUB) / RUB_PER_USD_COST;

/** Номер операции в журнале: короткий, без личных данных. */
const newOp = () => crypto.randomBytes(6).toString('base64url');
/** Ссылка на результат от приложения (ключ задачи, номер задания): строка до 300 знаков, без переводов строк. */
const cleanRef = (ref) => (typeof ref === 'string' && ref && ref.length <= 300 && !/[\n\r]/.test(ref) ? ref : undefined);
const cleanTitle = (title) => (typeof title === 'string' && title.trim() ? title.trim().replace(/\s+/g, ' ').slice(0, 80) : undefined);
/** Что куплено — размер задачи для истории (листы, позиции, кадры, фото, разрешение), без лишнего. */
function ledgerUnits(units) {
  const picked = {};
  for (const key of ['pages', 'positions', 'textChars', 'items', 'frames', 'images', 'resolution']) {
    const value = units?.[key];
    if ((typeof value === 'number' && Number.isFinite(value) && value > 0) || (typeof value === 'string' && value.length <= 8)) picked[key] = value;
  }
  return Object.keys(picked).length ? { units: picked } : {};
}
/** Журнальные поля операции (номер и ссылка) из того, что вернул chargeCall. */
const opFields = (paid) => ({ ...(paid?.op ? { op: paid.op } : {}), ...(paid?.ref ? { ref: paid.ref } : {}) });

/**
 * Результат появился позже списания (номер сметы, скана): связать операцию с ним — история откроет результат, возврат
 * найдёт именно эту операцию.
 */
export function link(installId, op, ref, { title } = {}) {
  ref = cleanRef(ref);
  if (!enabled() || !op || !ref) return;
  const acc = load().accounts[installId];
  const use = acc?.packUses?.find((u) => u.op === op);
  if (use) { use.ref = ref; save(); }
  title = cleanTitle(title);
  log({ installId, type: 'link', op, ref, ...(title ? { title } : {}) });
}

/** Takes the credits before the AI runs (см. chargeCall); returns the amount of credits. */
export function charge(installId, kind, units = {}, ip = '', options = {}) {
  return chargeCall(installId, kind, units, ip, options).credits;
}

/** Последние списания (для возврата именно того, чем платили: пакет, кредиты или бесплатная квота). */
// Хранятся до 200 последних и не старше 7 дней: долгие задания (смета на 100 листов, скан дома в очереди) и десятки
// вопросов помощнику между списанием и сбоем больше не мешают вернуть именно то, чем платили.
const USES_KEEP = 200;
const USE_MAX_AGE_MS = 7 * 86_400_000;
function remember(acc, use) {
  const now = Date.now();
  acc.packUses = (acc.packUses || []).filter((u) => now - u.at < USE_MAX_AGE_MS);
  acc.packUses.push({ ...use, at: now });
  if (acc.packUses.length > USES_KEEP) acc.packUses.splice(0, acc.packUses.length - USES_KEEP);
}

/**
 * После удачного вызова: ответ вышел дороже цены (большой документ, длинный ответ) — дописать кредиты из запаса,
 * не больше разрешённого до вызова и не больше баланса.
 */
export function settle(installId, kind, units, costUsd, extraCredits = 0, paid = null) {
  if (!enabled()) return 0;
  if (paid?.op) release(installId, { op: paid.op });
  const change = settleCredits(installId, kind, units, costUsd, extraCredits, paid);
  // Сколько в итоге списано за операцию (с доплатой или сверкой) — для «фактически списано» и возврата за брак.
  const use = paid?.op ? load().accounts[installId]?.packUses?.find((u) => u.op === paid.op) : null;
  if (use && change) { use.charged = Math.max(0, (use.charged || 0) + change); save(); }
  finish(installId, kind, paid);
  return change;
}

/** Готово: операция больше не «идёт» — в истории «Готово» (без этой отметки она «идёт», пока не выйдет её время). */
export function finish(installId, kind, paid) {
  if (!enabled() || !paid?.op) return;
  const use = load().accounts[installId]?.packUses?.find((u) => u.op === paid.op);
  if (use?.live) { delete use.live; save(); }
  if (paid.credits > 0 || paid.pack) log({ installId, type: 'done', kind, ...opFields(paid) });
}

function settleCredits(installId, kind, units, costUsd, extraCredits, paid) {
  // Цена по размеру задачи: итог — по факту (вышло дешевле оценки — разница назад).
  // Оплачено пакетом: на экране было «Из пакета» — сверх показанной доплаты ничего не дописываем.
  if (paid?.pack) return 0;
  if (units?.v2 && paid && !paid.free && !paid.pack && paid.credits > 0) return trueUp(installId, kind, costUsd, paid.credits, extraCredits, { refund: !paid.unmetered, ...opFields(paid) });
  if (!(costUsd > 0) || !(extraCredits > 0)) return 0;
  const acc = load().accounts[installId];
  if (!acc) return 0;
  const extra = Math.min(Math.max(0, creditsFor(costUsd) - Math.max(1, price(kind, units))), extraCredits, Math.max(0, acc.credits));
  if (!extra) return 0;
  acc.credits -= extra;
  log({ installId, type: 'extra', kind, credits: -extra, costRub: Math.round(costUsd * RUB_PER_USD_COST), balance: acc.credits, ...opFields(paid) });
  save();
  return extra;
}

/**
 * Сверка по факту для цены по размеру задачи. Оценка оказалась выше — лишние кредиты возвращаются; ниже — недостающие
 * дописываются из запаса (не больше разрешённого до вызова и не больше баланса). Возвращает изменение: + дописано, − возвращено.
 */
function trueUp(installId, kind, costUsd, charged, extraCredits, { refund = true, op, ref } = {}) {
  const tag = opFields({ op, ref });
  const acc = load().accounts[installId];
  if (!acc || !Number.isFinite(Number(costUsd))) return 0;
  // Дробная часть кредита копится между вызовами (acc.carry — уже переплачено, 0…1): кадр за 1,52 кредита стоит то 2,
  // то 1, а 90 граней 360° — ровно по их точной цене, а не каждый кадр с округлением вверх.
  const exact = pricing.exactCreditsForUsd(kind, costUsd);
  const carry = refund ? Math.min(0.999, Math.max(0, Number(acc.carry) || 0)) : 0;
  const target = Math.max(exact > 0 ? 1 : 0, Math.ceil(exact - carry - 1e-6));
  // Переплата этого вызова (итог − точная цена) копится, только если она есть на самом деле (доплату ограничил потолок — нет).
  // Сдвиг дроби запоминается в списании операции: при возврате за брак (rejectRender) он откатывается вместе с кредитами.
  const remember = (final) => {
    if (!refund) return;
    const before = Number(acc.carry) || 0;
    acc.carry = Math.round(Math.min(0.999, Math.max(0, carry + final - exact)) * 10_000) / 10_000;
    const use = op ? acc.packUses?.findLast((u) => u.op === op) : null;
    if (use) use.carryDelta = Math.round(((use.carryDelta || 0) + acc.carry - before) * 10_000) / 10_000;
  };
  const costRub = Math.round((Number(costUsd) || 0) * RUB_PER_USD_COST * 100) / 100;
  // Отвечал провайдер без цены в ответе (Hermes и др.) — счётчик неполный: не возвращаем, остаётся оценка.
  if (target < charged && !refund) return 0;
  if (target < charged) {
    const back = charged - target;
    remember(target);
    acc.credits += back;
    log({ installId, type: 'trueup', kind, credits: back, costRub, balance: acc.credits, ...tag });
    save();
    return -back;
  }
  const extra = Math.min(target - charged, extraCredits, Math.max(0, acc.credits));
  remember(charged + Math.max(0, extra));
  if (!(extra > 0)) { save(); return 0; }
  acc.credits -= extra;
  log({ installId, type: 'extra', kind, credits: -extra, costRub, balance: acc.credits, ...tag });
  save();
  return extra;
}

/** Расход на ИИ по аккаунту, ₽: платные вызовы и бесплатные — отдельно (бесплатные держит общий лимит). */
export function spent(installId, costUsd, { free = false } = {}) {
  const acc = load().accounts[installId];
  if (!acc || !(costUsd > 0)) return;
  const rub = costUsd * RUB_PER_USD_COST;
  if (free) acc.freeCostRub = round2((acc.freeCostRub || 0) + rub);
  else acc.costRub = round2((acc.costRub || 0) + rub);
  save();
}

/** Сколько единиц пакета покроет вызов: {used: {вид: n}, credits: остаток кредитами} или null — пакета нет. */
const packPositions = (name, fallback) => Math.max(1, Math.floor(Number(process.env[name] ?? fallback) || fallback));
function usePack(acc, kind, units = {}) {
  const packs = acc.packs || {};
  if (kind === 'smeta') {
    if (!(packs.smeta > 0)) return null;
    // Цена по позициям (новые сборки, units.sheets): листы пакета — только листы с объёмами (титул, содержание, общие
    // данные не считаются), текст — каждые 6 000 знаков; листы сверх пакета — их долей цены этой сметы.
    // Новые сборки присылают число позиций: пакет покрывает позиции, а не листы — на 10 «плотных» листах бывает
    // тысяча позиций, и цена ИИ растёт с ними. Смета пакета — PACK_SMETA_POSITIONS позиций (100), каждая единица
    // «листов» — ещё PACK_SMETA_PAGE_POSITIONS (40); сверх — их долей цены этой сметы.
    if (units?.v2 && Number.isFinite(units.positions) && units.positions > 0) {
      const positions = Math.round(units.positions);
      const base = packPositions('PACK_SMETA_POSITIONS', 100), per = packPositions('PACK_SMETA_PAGE_POSITIONS', 40);
      const need = Math.ceil(Math.max(0, positions - base) / per);
      const pages = Math.min(need, packs.smetaPage || 0);
      const uncovered = Math.max(0, positions - base - pages * per);
      return { used: pages ? { smeta: 1, smetaPage: pages } : { smeta: 1 }, credits: uncovered ? Math.ceil((price(kind, units) * uncovered) / positions) : 0 };
    }
    const counted = units?.v2 && Number.isFinite(units.sheets);
    const sheets = counted ? Math.max(1, Math.min(Math.round(units.sheets), SMETA_MAX_PAGES))
      : Math.min(units.pages || 0, SMETA_MAX_PAGES) + Math.ceil((units.textChars || 0) / TEXT_PER_PAGE);
    const extra = Math.max(0, sheets - 2);
    const pages = Math.min(extra, packs.smetaPage || 0);
    const used = pages ? { smeta: 1, smetaPage: pages } : { smeta: 1 };
    if (counted) return { used, credits: extra > pages ? Math.ceil((price(kind, units) * (extra - pages)) / sheets) : 0 };
    return { used, credits: (extra - pages) * PRICES.smetaPage };
  }
  if (kind === 'priceEstimate') {
    const items = units.items || 0;
    const covered = Math.min(items, packs.priceEstimateItem || 0);
    if (!covered) return null;
    // По размеру задачи: непокрытая пакетом доля позиций — по цене этой задачи.
    if (units.v2) return { used: { priceEstimateItem: covered }, credits: covered >= items ? 0 : Math.ceil((price(kind, units) * (items - covered)) / items) };
    return { used: { priceEstimateItem: covered }, credits: Math.ceil((items - covered) / 25) * PRICES.priceEstimate25 };
  }
  // Вопрос голосом — из тех же единиц пакета, что и вопрос текстом; картинка по словам — такой же кадр, как правка фото.
  const unit = isQuestion(kind) ? 'helper' : kind === 'image' ? 'imageEdit' : kind;
  if (!(packs[unit] > 0)) return null;
  // Единица пакета — обычная задача (кадр 2K, концепция, разбор фото); задача крупнее (4K, дорогая модель, много фото) —
  // разница кредитами по цене задачи.
  const over = units?.v2 ? Math.max(0, price(kind, units) - (PRICES[kind] || 0)) : 0;
  return { used: { [unit]: 1 }, credits: over };
}

/**
 * Покроет ли пакет задачу — без списания (экран подтверждения сметы показывает «Из пакета»): {credits — доплата
 * кредитами сверх пакета} или null — пакета нет.
 */
export function packQuote(installId, kind, units = {}) {
  if (!enabled()) return null;
  const acc = load().accounts[installId];
  const fromPack = acc ? usePack(acc, kind, units) : null;
  if (!fromPack) return null;
  return { credits: fromPack.credits };
}

/**
 * ИИ не справился: вернуть то, чем платили за последний такой вызов (единицы пакета, кредиты, бесплатную попытку), но
 * за вычетом того, что ИИ уже успел потратить (`costUsd`, по нижней опоре кредита).
 * Возвращает, сколько кредитов вернулось.
 */
export function refund(installId, kind, amount, { costUsd = 0, op, ref } = {}) {
  if (!enabled()) return 0;
  const acc = load().accounts[installId];
  if (!acc) return 0; // данные установки удалены, пока задание шло
  const uses = acc.packUses || [];
  // Именно та операция (по номеру или ссылке на результат); не нашлась — последняя такого вида, как раньше.
  let index = op ? uses.findIndex((u) => u.op === op && u.kind === kind) : -1;
  if (index < 0 && cleanRef(ref)) index = uses.findLastIndex((u) => u.ref === ref && u.kind === kind);
  // Нашли по номеру операции или ссылке — возвращаем, сколько бы ни шло задание (до 7 дней хранения).
  const exact = index >= 0;
  if (index < 0) index = uses.map((u) => u.kind).lastIndexOf(kind);
  const fresh = index >= 0 && (exact ? Date.now() - uses[index].at < USE_MAX_AGE_MS : Date.now() - uses[index].at < 3_600_000);
  const [last] = fresh ? uses.splice(index, 1) : [];
  const tag = opFields({ op: op ?? last?.op, ref: cleanRef(ref) ?? last?.ref });
  // Резерв снимается только по номеру своей операции: ссылку присылает приложение, по ней — не чужие резервы.
  release(installId, { op: op ?? last?.op });
  if (last && Object.keys(last.used || {}).length) {
    for (const [k, n] of Object.entries(last.used)) acc.packs[k] = (acc.packs[k] || 0) + n;
    log({ installId, type: 'pack-refund', kind, used: last.used, balance: acc.credits, ...tag });
  }
  // Бесплатная попытка из дневной квоты не сгорает, если функция не сработала (её расход — наш, он ограничен).
  // Взяли её до полуночи, вернули после — у нового дня свой счёт.
  if (last?.free && acc.freeDay === new Date(last.at).toISOString().slice(0, 10) && acc.freeUsed?.[freeKind(kind)] > 0) acc.freeUsed[freeKind(kind)] -= 1;
  const keep = last?.free ? 0 : creditsFor(costUsd);
  const back = Math.max(0, (amount || 0) - keep);
  // Платили пакетом и ИИ не справился — расход сбоя наш: с баланса за несостоявшуюся работу ничего не берём.
  const more = 0;
  acc.credits += back - more;
  if (back || more || amount || last?.free) log({ installId, type: 'refund', kind, credits: back - more, kept: Math.min(amount || 0, keep) + more, balance: acc.credits, ...tag });
  save();
  return back;
}

/**
 * Неудач ИИ в сутки (EMPTY_REFUNDS_PER_DAY, 5 на установку), за которые возвращаем всё, а расход ИИ берём на себя: ответ пустой,
 * оборван или не по форме. Счёт — свой: нечёткое фото чека не съедает возвраты рендеров. Дальше — за вычетом потраченного ИИ.
 */
export function takeFailure(installId) {
  const acc = enabled() ? load().accounts[installId] : null;
  if (!acc) return false;
  const day = new Date().toISOString().slice(0, 10);
  if (acc.empty?.day !== day) acc.empty = { day, count: 0 };
  if (acc.empty.count >= envLimit('EMPTY_REFUNDS_PER_DAY', 5)) return false;
  acc.empty.count += 1;
  save();
  return true;
}

/** Сколько после списания повтор с тем же ключом — тот же заказ (как у ответов в памяти сервера, index.js). */
export const REPEAT_MS = 30 * 60_000;
/**
 * Один раз при запуске сервера, до приёма запросов: вызовы, прерванные перезапуском, — вернуть то, чем платили
 * (кредиты, единицы пакета, бесплатную попытку). Только операции с отметкой `live` — задания со своим файлом (смета,
 * сканы, видеокарта, CAD) продолжаются сами, списания прежних версий сервера не трогаются.
 * Ровно один раз: возврат пишется в журнал сразу, и операция с такой записью больше не «идёт». Списание могло не попасть
 * в billing.json (он пишется с задержкой) — тогда возвращается только то, что в загруженном балансе действительно списано.
 * Возвращает число возвращённых операций.
 */
export function recoverInterrupted() {
  if (!enabled()) return 0;
  const s = load();
  const paid = new Map(), closed = new Map();
  for (const e of ledgerTail()) {
    if (!e.op) continue;
    if ((e.type === 'charge' || e.type === 'pack') && e.live) paid.set(e.op, { ...e, charged: -(Number(e.credits) || 0) });
    else if (e.type === 'refund' || e.type === 'pack-refund') closed.set(e.op, 'refund');
    else if (e.type === 'done' || e.type === 'trueup' || e.type === 'extra') {
      closed.set(e.op, 'done');
      const entry = paid.get(e.op);
      if (entry && e.type !== 'done') entry.charged -= Number(e.credits) || 0;
    }
  }
  let count = 0, changed = false;
  const giveUnits = (acc, use) => {
    acc.packs ||= {};
    for (const [k, n] of Object.entries(use.used || {})) acc.packs[k] = (acc.packs[k] || 0) + n;
    if (use.free && acc.freeDay === new Date(use.at).toISOString().slice(0, 10) && acc.freeUsed?.[freeKind(use.kind)] > 0) acc.freeUsed[freeKind(use.kind)] -= 1;
  };
  const write = (installId, acc, { kind, used: units, op, ref, free }, credits) => {
    const tag = { ...opFields({ op, ref }), reason: 'restart' };
    if (Object.keys(units || {}).length) log({ installId, type: 'pack-refund', kind, used: units, balance: acc.credits, ...tag });
    if (credits || free) log({ installId, type: 'refund', kind, credits, kept: 0, balance: acc.credits, ...tag });
  };
  for (const [installId, acc] of Object.entries(s.accounts)) {
    if (!acc?.packUses?.some((u) => u.live)) continue;
    acc.packUses = acc.packUses.filter((use) => {
      if (!use.live) return true;
      changed = true;
      const how = closed.get(use.op);
      if (how === 'done') {
        delete use.live;
        if (paid.has(use.op)) use.charged = Math.max(0, paid.get(use.op).charged);
        return true;
      }
      // Возврат уже в журнале, а файл его не застал: остаток взят из журнала, единицы пакета — отсюда.
      if (!how) { acc.credits += use.charged || 0; count += 1; }
      giveUnits(acc, use);
      if (!how) write(installId, acc, use, use.charged || 0);
      closed.set(use.op, 'refund');
      return false;
    });
  }
  // Списание есть только в журнале: в файле его нет, единицы пакета в нём не уменьшены.
  for (const [op, e] of paid) {
    const acc = s.accounts[e.installId];
    if (!acc || acc.packUses?.some((u) => u.op === op) || closed.get(op) === 'refund') continue;
    if (closed.get(op) === 'done') {
      // Готово, но файл этого не застал: повтор с тем же ключом должен узнать оплаченную операцию.
      if (e.ref && Date.now() - Date.parse(e.at) < REPEAT_MS) {
        (acc.packUses ||= []).push({ kind: e.kind, used: {}, op, ref: e.ref, charged: Math.max(0, e.charged), quote: Math.max(1, e.charged, PRICES[e.kind] || 0), at: Date.parse(e.at) });
        changed = true;
      }
      continue;
    }
    if (Date.now() - Date.parse(e.at) > USE_MAX_AGE_MS) continue;
    if (fromLedger.has(e.installId)) acc.credits += e.charged;
    write(e.installId, acc, e, e.charged);
    count += 1; changed = true;
  }
  if (changed) saveNow();
  return count;
}

/**
 * Повтор с тем же ключом после перезапуска сервера: операция оплачена и выполнена до `before` (запуск сервера), а ответ
 * в памяти не пережил перезапуск, — ещё раз выполнить без второго списания. Один раз на операцию, не позже 30 минут.
 * Возвращает {budgetUsd — потолок расхода ИИ, как у оплаченного вызова, undo — вернуть право, если ИИ не справился} или null.
 */
export function claimRepeat(installId, kind, ref, before) {
  ref = cleanRef(ref);
  if (!enabled() || !ref || isOverdrawn(installId)) return null;
  const use = load().accounts[installId]?.packUses?.findLast((u) => u.ref === ref && u.kind === kind);
  if (!use || !use.quote || use.live || use.rejected || use.repeated || !(use.at < before) || Date.now() - use.at > REPEAT_MS) return null;
  use.repeated = true;
  saveNow();
  return { budgetUsd: use.free ? FREE_CALL_RUB / RUB_PER_USD_COST : (2 * use.quote * CREDIT_FLOOR_RUB) / RUB_PER_USD_COST, undo: () => { delete use.repeated; save(); } };
}

/**
 * Второй круг ответа (доклад о сделанном в приложении) — часть того же вопроса: одно списание на вопрос. Право одно, не
 * позже REPEAT_MS и только у вопроса, который уже отвечен. Возвращает {undo — вернуть право, если ИИ не справился} или null.
 */
export function claimFollowUp(installId, parentRef) {
  const ref = cleanRef(parentRef);
  if (!enabled() || !ref || isOverdrawn(installId)) return null;
  const use = load().accounts[installId]?.packUses?.findLast((u) => u.ref === ref && isQuestion(u.kind));
  if (!use || use.live || use.followUp || Date.now() - use.at > REPEAT_MS) return null;
  use.followUp = true;
  save();
  return { undo: () => { delete use.followUp; save(); } };
}

/** Пустых ответов в день переделываем за свой счёт — на установку. Вторых проверок снимка другой моделью — больше: они дешевле. */
const REDOS_PER_DAY = 3, LOOKS_PER_DAY = 20;
/**
 * Оплаченный ответ пустой (в дизайне ни одного предмета, который встал бы в комнату) — второй заход за счёт сервера: человек
 * платит за дизайн один раз. Один на операцию, не позже REPEAT_MS. Возвращает {budgetUsd, undo — ИИ не справился} или null.
 * `look` — вторая проверка прочитанного снимка (счёт, дефекты): своё право и свой счёт за день.
 */
export function claimRedo(installId, kind, parentRef, { look = false } = {}) {
  const ref = cleanRef(parentRef);
  if (!enabled() || !ref || isOverdrawn(installId)) return null;
  const acc = load().accounts[installId];
  const use = acc?.packUses?.findLast((u) => u.ref === ref && u.kind === kind);
  const mark = look ? 'looked' : 'redone', count = look ? 'looks' : 'redo';
  if (!use || use.live || use.rejected || use[mark] || Date.now() - use.at > REPEAT_MS) return null;
  if (acc[count]?.day !== utcDay()) acc[count] = { day: utcDay(), count: 0 };
  const day = acc[count];
  if (day.count >= (look ? LOOKS_PER_DAY : REDOS_PER_DAY)) return null;
  use[mark] = true;
  day.count += 1;
  save();
  return { budgetUsd: (2 * (use.quote || PRICES[kind] || 1) * CREDIT_FLOOR_RUB) / RUB_PER_USD_COST, undo: () => { delete use[mark]; day.count -= 1; save(); } };
}

/**
 * Микрофон звонка слышит и чужие разговоры. За фразу не к Нике не платят никогда — сколько бы их ни было. Столько подряд
 * (или за день) — звонок забыли рядом с телевизором: дальше сервер на такие фразы молчит сам, без ИИ, пока к Нике не
 * обратятся — по имени, текстом или ответом на её вопрос.
 */
const OVERHEARD_IN_A_ROW = 150;
const OVERHEARD_PER_DAY = 1_000;
const utcDay = () => new Date().toISOString().slice(0, 10);
/** Рядом говорят без конца: фразу, про которую неясно, к Нике ли она, не разбираем. */
export function tooNoisy(installId) {
  const heard = enabled() ? load().accounts[installId]?.overheard : null;
  return heard?.day === utcDay() && (heard.row >= OVERHEARD_IN_A_ROW || heard.total >= OVERHEARD_PER_DAY);
}
/** Ника ответила — счёт чужих фраз подряд начинается заново. */
export function addressed(installId) {
  const heard = enabled() ? load().accounts[installId]?.overheard : null;
  if (heard?.row) { heard.row = 0; save(); }
}
/**
 * Фраза оказалась не к Нике (говорят рядом, телевизор) — ответа нет, вопрос не считается: возвращается то, чем за него
 * платили, и дробь кредита, которую он накопил; расход ИИ (`costUsd`) — за счёт сервера. Только своя операция и один раз.
 */
export function unanswered(installId, op, costUsd = 0) {
  if (!enabled() || !op) return false;
  const s = load();
  const acc = s.accounts[installId];
  const use = acc?.packUses?.find((u) => u.op === op && isQuestion(u.kind));
  if (!use) return false;
  if (acc.overheard?.day !== utcDay()) acc.overheard = { day: utcDay(), row: 0, total: 0 };
  acc.overheard.row += 1;
  acc.overheard.total += 1;
  if (use.carryDelta) acc.carry = Math.round(Math.min(0.999, Math.max(0, (Number(acc.carry) || 0) - use.carryDelta)) * 10_000) / 10_000;
  if (use.free) {
    if (new Date(use.at).toISOString().slice(0, 10) === utcDay() && today(s).freeCalls > 0) today(s).freeCalls -= 1;
  } else if (costUsd > 0) {
    const rub = Math.min(acc.costRub || 0, costUsd * RUB_PER_USD_COST);
    acc.costRub = round2((acc.costRub || 0) - rub);
    acc.freeCostRub = round2((acc.freeCostRub || 0) + rub);
  }
  refund(installId, use.kind, use.charged || 0, { op });
  return true;
}

/**
 * Вопросы Нике сегодня: сколько в день бесплатно, сколько ушло и осталось, сколько стоит следующий и что голос ответа
 * внутри. Приходит с балансом и с каждым ответом — приложение показывает остаток и спрашивает до первого списания.
 */
export function question(installId, { attested = true } = {}) {
  const s = load();
  const acc = s.accounts[installId];
  const strict = attestStrict();
  const allowed = attested || !(strict.has('helper') || strict.has('all'));
  const free = allowed ? FREE_PER_DAY.helper : 0;
  const used = Math.min(free, acc?.freeDay === new Date().toISOString().slice(0, 10) ? acc.freeUsed?.helper || 0 : 0);
  const left = today(s).freeCalls < FREE_CALLS_PER_DAY ? free - used : 0;
  return { free, used, left, price: PRICES.helper, voice: true, ...(acc ? { balance: acc.credits } : {}) };
}

/** Сколько кредитов фактически списано за операцию (после сверки по факту); null — операция не найдена. */
export function chargedFor(installId, op) {
  if (!enabled() || !op) return null;
  const use = load().accounts[installId]?.packUses?.find((u) => u.op === op);
  return use ? (use.charged || 0) : null;
}

/** Уже переплаченная дробь кредита установки (0…1), засчитывается в следующую операцию (trueUp). */
export function carryOf(installId) {
  return Math.min(0.999, Math.max(0, Number(load().accounts[installId]?.carry) || 0));
}

/** Остаток кредитов установки (без создания аккаунта); null — оплата выключена или аккаунта нет. */
export function balanceOf(installId) {
  if (!enabled()) return null;
  const acc = load().accounts[installId];
  return acc ? acc.credits : null;
}

const REJECT_MAX_AGE_MS = 30 * 60_000;
const REJECTS_PER_DAY = () => Math.max(0, Number(process.env.RENDER_REJECTS_PER_DAY ?? 3) || 0);
/** Вернуть целиком то, чем оплачена операция: кредиты, единицы пакета и накопленную дробь кредита. */
function undoUse(installId, acc, use) {
  use.rejected = true;
  const tag = opFields(use);
  if (Object.keys(use.used || {}).length) {
    acc.packs ||= {};
    for (const [k, n] of Object.entries(use.used)) acc.packs[k] = (acc.packs[k] || 0) + n;
    log({ installId, type: 'pack-refund', kind: use.kind, used: use.used, balance: acc.credits, reason: 'rejected', ...tag });
  }
  const back = Math.max(0, use.charged || 0);
  acc.credits += back;
  // Дробь, накопленная этой операцией, тоже возвращается в прежнее состояние (иначе следующая операция дешевле/дороже).
  if (use.carryDelta) acc.carry = Math.round(Math.min(0.999, Math.max(0, (Number(acc.carry) || 0) - use.carryDelta)) * 10_000) / 10_000;
  log({ installId, type: 'refund', kind: use.kind, credits: back, kept: 0, balance: acc.credits, reason: 'rejected', ...tag });
  return back;
}
/**
 * Кадр отбракован приложением (ИИ исказил геометрию, все попытки не прошли проверку, человек получил точный 3D‑кадр):
 * кредиты за оплаченную попытку с ключом `ref` возвращаются целиком (пакет — единицами пакета), а с ней — и другие
 * оплаченные попытки того же кадра (`attempts` — их ключи). Только свои операции, не старше 30 минут, один раз, не больше
 * RENDER_REJECTS_PER_DAY (3) кадров в сутки на установку. Рендер ещё идёт — вернуть нечего: его цена не сверена.
 * Ответ: {refunded, balance, reason?} — reason: 'not-found' | 'already' | 'running' | 'expired' | 'limit' | 'free'.
 */
export function rejectRender(installId, ref, { kind = 'imageEdit', now = Date.now(), attempts = [] } = {}) {
  if (!enabled()) return { refunded: 0, balance: null, reason: 'free' };
  const acc = load().accounts[installId];
  const find = (key) => (cleanRef(key) ? acc?.packUses?.findLast((u) => u.ref === key && u.kind === kind) : null);
  const paidBy = (use) => !use.free && (use.charged > 0 || Object.keys(use.used || {}).length > 0);
  const use = find(ref);
  const no = (reason) => ({ refunded: 0, balance: acc?.credits ?? null, reason });
  if (!acc || !use) return no('not-found');
  if (use.rejected) return no('already');
  if (use.live) return no('running');
  if (now - use.at > REJECT_MAX_AGE_MS) return no('expired');
  if (!paidBy(use)) return no('free');
  const day = new Date(now).toISOString().slice(0, 10);
  if (acc.rejectDay !== day) { acc.rejectDay = day; acc.rejectCount = 0; }
  if (acc.rejectCount >= REJECTS_PER_DAY()) return no('limit');
  acc.rejectCount += 1;
  let refunded = undoUse(installId, acc, use);
  for (const other of attempts.map(find)) {
    if (other && other !== use && !other.rejected && !other.live && paidBy(other) && now - other.at <= REJECT_MAX_AGE_MS) refunded += undoUse(installId, acc, other);
  }
  save();
  return { refunded, balance: acc.credits };
}

/**
 * Попытка рендера доделалась уже после того, как за этот кадр вернули кредиты (rejectRender её не тронул — она ещё шла):
 * картинку мы не отдаём, значит, и платы за неё нет. Дневной предел возвратов не тратится. Ответ — сколько вернули.
 */
export function forgiveRender(installId, ref, { kind = 'imageEdit' } = {}) {
  const acc = enabled() ? load().accounts[installId] : null;
  const use = cleanRef(ref) ? acc?.packUses?.findLast((u) => u.ref === ref && u.kind === kind) : null;
  if (!use || use.rejected || use.live || use.free) return 0;
  const refunded = undoUse(installId, acc, use);
  save();
  return refunded;
}

// ---------- buying ----------

/**
 * Сколько чистыми приносит покупка, ₽: App Store — за вычетом комиссии Apple, сайт — эквайринга; налог УСН 6% —
 * со всей суммы покупки (доход — то, что заплатил покупатель), а не с остатка после комиссии.
 */
export function netRub(p, source) {
  if (source === 'appstore') { const gross = (p.usd || 0) * RUB_PER_USD_INCOME; return round2(gross * (1 - APPLE_COMMISSION) - gross * TAX); }
  if (source === 'yookassa') { const gross = p.rub || 0; return round2(gross * (1 - YOOKASSA_FEE) - gross * TAX); }
  return 0;
}

/**
 * Credits and the plan for a paid product. `ref` (payment or transaction id) makes it idempotent: a repeated webhook
 * or a repeated App Store sync never pays twice. `until` — for App Store subscriptions, their own expiry date.
 * `trial` — бесплатный пробный период подписки: подписка активна до конца пробного периода, на пробу — TRIAL_CREDITS
 * (один раз на аккаунт), полный пакет кредитов — с первой оплатой (она придёт отдельной транзакцией).
 * `sandbox` — тестовая покупка App Store (правила — у grantSandbox), `chain` — её цепочка подписки (originalTransactionId),
 * `reason` — PURCHASE или RENEWAL (transactionReason Apple), `appleAccount` — Apple ID покупателя (appTransactionId), если есть.
 * Чья подписка App Store после переустановки и на втором устройстве — решает subscriber, до вызова.
 */
export function grant(installId, productId, source, ref, { until, trial = false, sandbox = false, chain, reason, appleAccount } = {}) {
  const p = product(productId);
  if (!p) throw new ApiError(400, 'Неизвестный тариф.');
  const s = load();
  if (s.refs[ref]) return { duplicate: true, account: s.accounts[installId] };
  const acc = account(installId);
  if (sandbox) return grantSandbox(s, acc, installId, p, source, ref, { until, trial, chain, reason, appleAccount });
  let credits = p.credits;
  if (trial) {
    credits = acc.trialAt ? 0 : Math.min(TRIAL_CREDITS, p.credits);
    acc.trialAt ||= new Date().toISOString();
    acc.freeRub = round2((acc.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB) + credits * CREDIT_FLOOR_RUB);
  }
  const net = trial ? 0 : netRub(p, source);
  acc.credits += credits;
  acc.netRub = round2((acc.netRub || 0) + net);
  if (net) { const day = new Date().toISOString().slice(0, 10); s.revenue[day] = round2((s.revenue[day] || 0) + net); }
  if (p.grants && !trial) {
    acc.packs ||= {};
    for (const [kind, count] of Object.entries(p.grants)) acc.packs[kind] = (acc.packs[kind] || 0) + count;
  }
  if (p.plan) {
    const from = acc.plan && Date.parse(acc.plan.until) > Date.now() && acc.plan.id === p.plan ? Date.parse(acc.plan.until) : Date.now();
    const end = until ? Date.parse(until) : from + p.days * 86_400_000;
    // Годовая подписка: кредиты каждый месяц — первые сразу, ещё 11 раз через 30 дней (12 за год, не больше).
    acc.plan = { id: p.plan, product: p.id, until: new Date(end).toISOString(), source, ref, chain, trial: trial || undefined,
      monthly: p.monthly && !trial ? { credits: p.credits, next: new Date(Date.now() + 30 * 86_400_000).toISOString(), left: 11 } : undefined };
  }
  s.refs[ref] = { installId, product: p.id, source, at: new Date().toISOString(), credits, net, trial: trial || undefined, chain };
  log({ installId, type: trial ? 'trial' : 'grant', product: p.id, source, ref, credits, net, balance: acc.credits });
  saveNow();
  return { duplicate: false, account: acc };
}

// ---------- тестовые покупки App Store (Sandbox) ----------
/**
 * Тестовые покупки App Store (среда Sandbox: проверка Apple, TestFlight) денег не приносят. Проверяющий Apple покупает
 * именно так, против боевого сервера, и должен получить всё, что купил. TestFlight открыт по публичной ссылке, поэтому
 * ограничен настоящий расход на ИИ по таким покупкам, а не число кредитов на экране:
 * - новая покупка (кредиты, пакет, первая оплата подписки и каждого её тарифа, повторная подписка, переход на тариф выше —
 *   по признаку Apple transactionReason PURCHASE) — полностью, не больше SANDBOX_GRANTS_PER_DAY (10) в сутки на установку
 *   и на Apple ID; сверх — и покупки, скрытые на сервере (BILLING_HIDDEN, снятые с продажи), — запись без кредитов;
 * - продление тестовой подписки (каждые несколько минут) — подписка продлевается, без новых кредитов и вне счёта: иначе
 *   у проверяющего «кончается» Pro, а App Store пишет «подписка активна»; пробный период — как у настоящей, один раз;
 * - запас на расход ИИ (freeRub, как у подарков) — сколько дала бы настоящая покупка, но за сутки не больше
 *   SANDBOX_RUB_PER_DAY (1500 ₽) на установку и на Apple ID и SANDBOX_RUB_PER_DAY_TOTAL (5000 ₽) на всех: дальше платные
 *   функции останавливает защита от перерасхода (overdrawn), понятным текстом. У аккаунта с тестовыми покупками она
 *   считает и бесплатный расход (пакет, перерисовки, сбои) и резервирует бюджет идущих вызовов (hold);
 * - покупкой в отчёте не считается (net 0); в журнале — 'sandbox' (покупка, пробный период), 'sandbox-renewal', 'sandbox-limit';
 *   в refs — sandbox: true; настоящие тариф, пробный период и автоплатёж человека не трогает.
 */
const envLimit = (name, fallback) => {
  const raw = process.env[name];
  const n = raw === undefined || String(raw).trim() === '' ? fallback : Number(raw);
  return Number.isFinite(n) ? Math.max(0, Math.floor(n)) : fallback;
};
const SANDBOX_PER_DAY = () => envLimit('SANDBOX_GRANTS_PER_DAY', 10);
const SANDBOX_RUB = () => envLimit('SANDBOX_RUB_PER_DAY', 1500);
const SANDBOX_RUB_TOTAL = () => envLimit('SANDBOX_RUB_PER_DAY_TOTAL', 5000);
export const SANDBOX_LIMIT_TEXT = 'Лимит функций ИИ по тестовым покупкам App Store исчерпан: деньги за них не списываются, поэтому расход ограничен. Новая тестовая покупка добавит лимит (не больше дневного).';

/** Счётчики тестовых покупок за сутки (UTC): у установки, у Apple ID и у всех вместе. */
function sandboxDay(s, acc, appleAccount, day) {
  const box = (acc.sandbox ||= {});
  // Бесплатный расход считается против лимита с первой тестовой покупки (что было до неё — не в счёт).
  box.freeBase ??= acc.freeCostRub || 0;
  if (box.day !== day) { box.day = day; box.grants = 0; box.rub = 0; }
  box.paid ||= {};
  const all = (s.sandbox ||= {});
  if (all.day !== day) { all.day = day; all.rub = 0; all.accounts = {}; }
  all.accounts ||= {};
  const who = appleAccount ? (all.accounts[appleAccount] ||= { grants: 0, rub: 0 }) : null;
  return { box, all, who };
}

function grantSandbox(s, acc, installId, p, source, ref, { until, trial, chain, reason, appleAccount }) {
  const now = Date.now();
  const at = new Date(now).toISOString();
  const day = at.slice(0, 10);
  const { box, all, who } = sandboxDay(s, acc, appleAccount, day);
  // Цепочка подписки (originalTransactionId) и тариф: первая оплата каждого тарифа даёт кредиты, продления — нет.
  // Повторная подписка и переход на тариф выше — новая покупка (Apple: PURCHASE), даже в той же цепочке.
  const link = p.plan && chain ? `${chain}:${p.id}` : null;
  const paidBefore = link && (box.paid[link] || s.chains?.[chain]?.paid?.[p.id]);
  const renewal = Boolean(paidBefore) && reason !== 'PURCHASE';
  // Скрытые на сервере и снятые с продажи приложение не показывает — тестовая покупка их не засчитывается.
  const hidden = HIDDEN_PRODUCTS.has(p.id) || RETIRED_PACKS.some((r) => r.id === p.id);
  const capped = (box.grants || 0) >= SANDBOX_PER_DAY() || (who && who.grants >= SANDBOX_PER_DAY());
  const what = hidden ? 'limit' : trial ? 'trial' : renewal ? 'renewal' : capped ? 'limit' : 'purchase';
  let credits = 0;
  if (what === 'trial') { credits = box.trialAt ? 0 : Math.min(TRIAL_CREDITS, p.credits); box.trialAt ||= at; }
  if (what === 'purchase') {
    credits = p.credits;
    box.grants = (box.grants || 0) + 1;
    if (who) who.grants += 1;
    if (link) { box.paid[link] = at; (part(s, 'chains')[chain] ||= { installId }).paid = { ...s.chains[chain].paid, [p.id]: at }; }
    if (p.grants) {
      acc.packs ||= {};
      for (const [kind, count] of Object.entries(p.grants)) acc.packs[kind] = (acc.packs[kind] || 0) + count;
    }
  }
  // Запас на расход ИИ: как у настоящей покупки (пробный — как у пробного), в пределах лимитов суток.
  const worth = what === 'purchase' ? netRub(p, 'appstore') : credits * CREDIT_FLOOR_RUB;
  const room = Math.min(SANDBOX_RUB() - (box.rub || 0), who ? SANDBOX_RUB() - who.rub : Infinity, SANDBOX_RUB_TOTAL() - (all.rub || 0));
  const free = round2(Math.max(0, Math.min(worth, room)));
  if (free > 0) {
    box.rub = round2((box.rub || 0) + free);
    if (who) who.rub = round2(who.rub + free);
    all.rub = round2((all.rub || 0) + free);
    acc.freeRub = round2((acc.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB) + free);
  }
  acc.credits += credits;
  // Подписка — пока App Store её продлевает (до конца этой транзакции); настоящую действующую подписку не заменяет.
  // Новая тестовая покупка (переход на другой тариф) заменяет тестовую подписку сразу; продление — только более
  // позднее (продления приходят не по порядку).
  if (p.plan && what !== 'limit') {
    const end = until ? Date.parse(until) : now + p.days * 86_400_000;
    const current = acc.plan && Date.parse(acc.plan.until) > now ? acc.plan : null;
    if (!current || (current.sandbox && (what !== 'renewal' || end >= Date.parse(current.until)))) {
      acc.plan = { id: p.plan, product: p.id, until: new Date(end).toISOString(), source, ref, chain, sandbox: true, trial: what === 'trial' || undefined };
    }
  }
  s.refs[ref] = { installId, product: p.id, source, at, credits, net: 0, sandbox: true, ...(free > 0 ? { free, day, ...(appleAccount ? { appleAccount } : {}) } : {}),
    ...(what !== 'purchase' ? { [what]: true } : {}) };
  // В «Историю кредитов» и отчёт — покупка и пробный период; продления и сверх лимита — отдельные типы.
  const type = what === 'purchase' || what === 'trial' ? 'sandbox' : `sandbox-${what}`;
  log({ installId, type, product: p.id, source, ref, credits, net: 0, ...(what === 'trial' ? { trial: true } : {}), ...(what === 'limit' ? { reason: hidden ? 'hidden' : 'cap' } : {}),
    ...(free > 0 ? { free } : {}), balance: acc.credits });
  saveNow();
  return { duplicate: false, ...(what === 'limit' ? { limited: true } : {}), account: acc };
}

/** Тестовую покупку отменили в тот же день (переход на тариф выше, возврат): её запас возвращается в лимиты суток. */
function releaseSandbox(s, acc, entry, rub) {
  if (!(rub > 0) || !entry.day) return;
  const box = acc.sandbox;
  if (box?.day === entry.day) box.rub = round2(Math.max(0, (box.rub || 0) - rub));
  const all = s.sandbox;
  if (all?.day === entry.day) {
    all.rub = round2(Math.max(0, (all.rub || 0) - rub));
    const who = entry.appleAccount ? all.accounts?.[entry.appleAccount] : null;
    if (who) who.rub = round2(Math.max(0, who.rub - rub));
  }
}

// Бюджеты идущих вызовов аккаунтов с тестовыми покупками (в памяти): пока расход вызова не записан, защита от
// перерасхода видит его потолок — параллельные вызовы и долгие сметы не проходят мимо лимита. Снимается, когда вызов
// закончен (settle, refund, release), иначе — по истечении времени операции.
const holds = new Map();
function heldRub(installId, now = Date.now()) {
  installId = aliases.resolve(installId);
  const mine = holds.get(installId);
  if (!mine) return 0;
  let sum = 0;
  for (const [op, h] of mine) { if (h.until <= now) mine.delete(op); else sum += h.rub; }
  if (!mine.size) holds.delete(installId);
  return sum;
}
/** Долгие задания (смета, видеокарта) резервируют бюджет до конца (settle, refund, конец задания); срок — только страховка. */
const LONG_HOLD_MS = 3 * 3_600_000;
const LONG_HOLDS = new Set(['smeta', 'photo3d', 'walk', 'enhance', 'finish']);
/**
 * Платный вызов аккаунта с тестовыми покупками App Store: зарезервировать его бюджет (оплаченный: расширение сметы сверх
 * него — за счёт сервера, его видит used() после конца) или 402, если с ним расход превысит лимит. Настоящих покупателей не
 * касается. Вызывать сразу после chargeCall (при 402 — вернуть списанное).
 */
export function hold(installId, kind, paid) {
  if (!enabled() || !paid?.op || paid.free || !(paid.credits > 0 || paid.pack)) return;
  const acc = load().accounts[installId = aliases.resolve(installId)];
  if (!acc?.sandbox) return;
  const rub = (Number(paid.budgetUsd) || 0) * RUB_PER_USD_COST;
  if (used(acc) + heldRub(installId) + rub > allowance(acc)) throw new ApiError(402, limitText(acc));
  if (!holds.has(installId)) holds.set(installId, new Map());
  holds.get(installId).set(paid.op, { rub, kind, ref: paid.ref, until: Date.now() + (LONG_HOLDS.has(kind) ? LONG_HOLD_MS : runningMs(kind)) });
}
/** Вызов за наш счёт (перерисовка) у аккаунта с тестовыми покупками: его бюджет — в резерве, пока он идёт. Ключ резерва или null. */
export function holdFree(installId, kind, budgetUsd) {
  const acc = enabled() ? load().accounts[installId] : null;
  if (!acc?.sandbox) return null;
  const op = `free-${crypto.randomUUID()}`;
  if (!holds.has(installId)) holds.set(installId, new Map());
  holds.get(installId).set(op, { rub: (Number(budgetUsd) || 0) * RUB_PER_USD_COST, kind, until: Date.now() + runningMs(kind) });
  return op;
}
/**
 * Вызов закончен — снять резерв его бюджета: по номеру операции или (задания видеокарты, у них номер задания) по ссылке
 * вместе с видом. Ссылку присылает приложение — одной ссылки мало: чужой вызов с той же ссылкой резерв не снимает.
 */
export function release(installId, { op, ref, kind } = {}) {
  const mine = holds.get(installId = aliases.resolve(installId));
  if (!mine || (!op && !(ref && kind))) return;
  for (const [key, h] of mine) if ((op && key === op) || (ref && kind && h.ref === ref && h.kind === kind)) mine.delete(key);
  if (!mine.size) holds.delete(installId);
}

/**
 * Деньги вернули (возврат App Store или ЮKassa): забрать всё, что дала эта покупка — кредиты (и ежемесячные годовой
 * подписки), единицы пакетов, подписку, — остаток может стать отрицательным. `fraction` — часть (переход на подписку выше: Apple вернул
 * неиспользованную часть старой).
 */
export function revoke(ref, source, { fraction = 1, refundId } = {}) {
  const s = load();
  const entry = s.refs[ref];
  if (!entry) return backWaiting(s, ref, fraction);
  if (entry.revoked) return { status: 'unknown' };
  // Частичные возвраты одной оплаты (ЮKassa): каждый — по своему номеру один раз, вместе — не больше всей покупки.
  entry.refunds ||= {};
  if (refundId && entry.refunds[refundId] !== undefined) return { status: 'duplicate' };
  const before = Object.values(entry.refunds).reduce((t, x) => t + x, 0);
  const share = Math.min(1 - before, Math.max(0, Number(fraction) || 0));
  if (refundId) entry.refunds[refundId] = share;
  const whole = before + share >= 1 - 1e-9;
  if (whole) entry.revoked = new Date().toISOString();
  const acc = s.accounts[entry.installId];
  const p = product(entry.product);
  let taken = 0;
  // Подписка переходила на другую установку этого Apple ID: ежемесячные кредиты, которые пришли ей, забираем у неё.
  const elsewhere = Object.values(entry.also || {}).reduce((t, n) => t + n, 0);
  for (const [id, n] of Object.entries(entry.also || {})) {
    const other = s.accounts[id], back = Math.round(n * share);
    if (!other || !back) continue;
    other.credits -= back; taken += back;
    log({ installId: id, type: 'revoke', part: true, ref, source, credits: -back, balance: other.credits });
  }
  const holder = entry.chain ? s.accounts[s.chains?.[entry.chain]?.installId] : null;
  if (whole && p?.plan && holder && holder !== acc && holder.plan?.ref === ref) { holder.plan.until = new Date().toISOString(); holder.plan.monthly = undefined; }
  if (acc && p && share > 0) {
    const mine = Math.round(((entry.credits ?? p.credits) - elsewhere) * share);
    taken += mine;
    acc.credits -= mine;
    acc.netRub = round2((acc.netRub || 0) - (entry.net || 0) * share);
    // Тестовая покупка: вместе с кредитами — и запас на расход ИИ, который она дала (в тот же день он возвращается в
    // лимиты суток: переход на тариф выше получит запас заново).
    if (entry.free) {
      const back = round2(entry.free * share);
      acc.freeRub = round2((acc.freeRub || 0) - back);
      releaseSandbox(s, acc, entry, back);
    }
    // Единицы пакета — только у покупки, которая их дала (тестовая сверх потолка, продление и пробный период — без них).
    if (p.grants && acc.packs && !(entry.limit || entry.renewal || entry.trial)) for (const [kind, count] of Object.entries(p.grants)) acc.packs[kind] = Math.max(0, (acc.packs[kind] || 0) - Math.round(count * share));
    // Тестовая покупка заканчивает только тестовую подписку — настоящую человека не трогает.
    if (whole && p.plan && acc.plan?.product === p.id && (!acc.plan.ref || acc.plan.ref === ref) && (!entry.sandbox || acc.plan.sandbox)) { acc.plan.until = new Date().toISOString(); acc.plan.monthly = undefined; }
    // Деньги за тариф вернули (целиком или частично) — автоплатёж выключается: иначе продление спишет снова на следующий день.
    if (p.plan && acc.autopay?.on && !entry.sandbox) { acc.autopay.on = false; acc.autopay.offReason = 'refund'; }
    // Тестовая покупка, которая ничего не давала (продление, сверх лимита): в «Историю кредитов» не пишем «Возврат» с +0.
    const type = entry.sandbox && !mine ? 'sandbox-revoke' : whole && before === 0 ? 'revoke' : 'prorate';
    log({ installId: entry.installId, type, ref, source, credits: -mine, balance: acc.credits, ...(refundId ? { refundId } : {}), ...(entry.sandbox ? { sandbox: true } : {}) });
  }
  saveNow();
  return { status: 'revoked', credits: taken };
}

// ---------- подписка App Store и новая установка ----------
// Подписка принадлежит Apple ID, а номер установки меняется: «Удалить аккаунт», новый iPhone без переноса данных, второе
// устройство. `chains[цепочка]` (originalTransactionId) — какая установка сейчас получает её периоды и ежемесячные кредиты
// годовой. Кредиты каждого периода — один раз, кому бы подписка ни перешла; тариф виден на каждом устройстве Apple ID.

/** Когда установку последний раз видели: открывала приложение, тратила, создана. */
const lastSeen = (s, acc) => Math.max(acc.seenAt || s.seenFrom || Infinity, acc.packUses?.at(-1)?.at || 0, Date.parse(acc.createdAt) || 0);
/** Столько прежнее устройство молчит — подписка переходит туда, где человек сейчас. */
const SILENT_MS = 14 * 86_400_000;

/**
 * Кому идут периоды подписки, которую предъявила установка `installId`. Подписка переходит к ней, если прежняя удалена,
 * если её не открывали с тех пор, как появилась эта (новый iPhone), или уже 14 дней. Оба устройства в деле — остаётся за
 * тем, где была: открыли его снова — вернулась. `here` — человек сам нажал «Восстановить покупки» здесь: дальше только
 * сюда. `owner` — установка, на которой подписку оформили. Возвращает {to, moved}.
 */
export function subscriber(installId, chain, { ref, owner = null, here = false, bought = false } = {}) {
  const s = load();
  const link = (part(s, 'chains')[chain] ||= {});
  const since = ((link.installs ||= {})[installId] ||= Date.now());
  const known = Object.keys(link.installs);
  if (known.length > 10) delete link.installs[known.sort((a, b) => link.installs[a] - link.installs[b])[0]];
  const holder = [link.installId, s.refs[ref]?.installId, owner].find((id) => id && Object.hasOwn(s.accounts, id)) ?? null;
  const returned = !link.pinned && (installId === owner || installId === link.before);
  const quiet = holder && !link.pinned && lastSeen(s, s.accounts[holder]) < Math.max(since, Date.now() - SILENT_MS);
  if (holder && holder !== installId && !here && !bought && !returned && !quiet) return { to: holder, moved: false };
  if (here || bought) link.pinned = here || undefined;
  if (link.installId === installId) return { to: installId, moved: false };
  const from = link.installId ?? s.refs[ref]?.installId ?? owner;
  account(installId);
  if (holder && holder !== installId) moveUnseen(s, holder, installId, { chain, ref });
  link.before = returned || !holder ? undefined : holder;
  link.installId = installId;
  saveNow();
  return { to: installId, moved: Boolean(from) && from !== installId, from };
}
/**
 * Тариф учтённого периода — на экран установки, которая предъявила подписку; получателю (`to`) — ещё и ежемесячные кредиты
 * годовой. Другая действующая подписка (например, оплаченная на сайте) остаётся, если она дольше; тестовая настоящую не
 * заменяет.
 */
export function showPlan(installId, productId, { until, source, ref, chain, sandbox = false, from = null, holds = true }) {
  const s = load(), p = product(productId), entry = s.refs[ref], end = Date.parse(until);
  if (!p?.plan || !entry || entry.revoked || entry.limit || !(end > Date.now())) return;
  const acc = account(installId);
  const now = acc.plan && Date.parse(acc.plan.until) > Date.now() ? acc.plan : null;
  const same = now && (now.ref === ref || now.chain === chain);
  if (now && !same && ((sandbox && !now.sandbox) || Date.parse(now.until) >= end || now.monthly)) return;
  const monthly = now?.ref === ref && now.monthly ? now.monthly : holds ? takeMonthly(s, from, ref, acc) : null;
  const next = { id: p.plan, product: p.id, until: new Date(same ? Math.max(end, Date.parse(now.until)) : end).toISOString(), source, ref, chain,
    ...(sandbox ? { sandbox: true } : {}), ...(entry.trial ? { trial: true } : {}), ...(monthly ? { monthly } : {}) };
  const tidy = (plan) => JSON.stringify(Object.entries(plan || {}).filter(([, v]) => v !== undefined).sort());
  if (tidy(next) === tidy(acc.plan)) return;
  acc.plan = next;
  saveNow();
}
/** Ежемесячные кредиты годовой подписки, которые ещё не пришли, — вместе с ней (и их доля запаса на расход ИИ). */
function takeMonthly(s, from, ref, acc) {
  const entry = s.refs[ref], old = s.accounts[from] ?? s.accounts[entry?.installId];
  let rest = entry?.rest;
  if (!rest && old && old !== acc && old.plan?.ref === ref && old.plan.monthly) {
    rest = { monthly: old.plan.monthly, net: round2((entry?.net || 0) * (old.plan.monthly.left ?? 11) / 12) };
    old.plan.monthly = undefined;
    old.netRub = round2((old.netRub || 0) - rest.net);
  }
  if (!rest) return null;
  if (entry) delete entry.rest;
  acc.netRub = round2((acc.netRub || 0) + rest.net);
  return rest.monthly;
}
/** Периоды, которые пришли прежней установке, а приложение на ней с тех пор не открывали: кредиты — туда, где человек сейчас. */
function moveUnseen(s, from, installId, { chain, ref }) {
  const old = s.accounts[from], acc = s.accounts[installId];
  if (!old) return;
  const seen = lastSeen(s, old);
  for (const [key, e] of Object.entries(s.refs)) {
    if (e.installId !== from || (key !== ref && e.chain !== chain) || e.sandbox || e.revoked || !(Date.parse(e.at) > seen)) continue;
    const n = Math.min(e.credits || 0, Math.max(0, old.credits));
    if (!(n > 0)) continue;
    const net = product(e.product)?.monthly ? round2((e.net || 0) / 12) : e.net || 0;
    old.credits -= n; old.netRub = round2((old.netRub || 0) - net);
    acc.credits += n; acc.netRub = round2((acc.netRub || 0) + net);
    e.installId = installId; e.credits = n;
    log({ installId: from, type: 'moved', product: e.product, ref: key, credits: -n, balance: old.credits });
    log({ installId, type: 'moved', product: e.product, ref: key, credits: n, balance: acc.credits });
  }
}
/** Кому сейчас идут продления подписки; null — установка удалена или о подписке ещё не знаем. */
export function holderOf(chain) {
  const s = load(), id = s.chains?.[chain]?.installId;
  return id && s.accounts[id] ? id : null;
}
/** Эта покупка уже учтена. */
export const isCounted = (ref) => Object.hasOwn(load().refs, ref);
/** Есть ли у сервера такой аккаунт. */
export const isKnown = (installId) => Object.hasOwn(load().accounts, installId);
/** Данные этой установки удалены (erase.js), и заново она не появлялась. */
export const isErased = (installId) => Boolean(installId) && !isKnown(installId) && Boolean(load().erased?.[fingerprint('install', installId)]);

/** Продление пришло, а установка удалена: период ждёт следующую установку этого Apple ID, не больше 24. */
const MAX_WAITING = 24;
export function keepWaiting(chain, item) {
  const s = load();
  if (s.refs[item.ref]) return { duplicate: true };
  const list = (part(s, 'waiting')[chain] ||= []);
  if (list.some((x) => x.ref === item.ref)) return { duplicate: true };
  list.push(item);
  if (list.length > MAX_WAITING) list.shift();
  saveNow();
  return { duplicate: false };
}
/** Деньги за период, который ещё ждёт человека, вернули: запомнить долю — вместе с периодом придёт и возврат. */
function backWaiting(s, ref, fraction) {
  const item = Object.values(s.waiting || {}).flat().find((x) => x.ref === ref);
  if (!item) return { status: 'unknown' };
  item.back = Math.min(1, Math.max(item.back || 0, Number(fraction) || 0));
  saveNow();
  return { status: 'waiting', back: item.back };
}
/** Человек вернулся: кредиты — за каждый период, который его ждал; возвращённые за это время деньги сразу вычитаются. */
export function takeWaiting(installId, chain) {
  const s = load(), list = s.waiting?.[chain] || [];
  if (!list.length) return;
  delete s.waiting[chain];
  for (const item of list) {
    grant(installId, item.product, item.source, item.ref, { until: item.until, trial: item.trial, chain });
    if (item.back) revoke(item.ref, item.source, { fraction: item.back });
  }
}

/** Yearly plans give their credits every month (12 times a year). Called on every request of the person (cheap). */
export function monthlyTopUp(installId) {
  const s = load();
  const acc = s.accounts[installId];
  const m = acc?.plan?.monthly;
  if (!m || Date.parse(acc.plan.until) < Date.now() || Date.parse(m.next) > Date.now()) return;
  if ((m.left ?? 11) <= 0) { acc.plan.monthly = undefined; save(); return; }
  acc.credits += m.credits;
  m.left = (m.left ?? 11) - 1;
  m.next = new Date(Date.parse(m.next) + 30 * 86_400_000).toISOString();
  // Ежемесячные кредиты — часть той же покупки: при возврате денег их тоже заберём.
  const bought = acc.plan.ref ? s.refs[acc.plan.ref] : null;
  if (bought) {
    bought.credits = (bought.credits || 0) + m.credits;
    if (bought.installId !== installId) (bought.also ||= {})[installId] = (bought.also[installId] || 0) + m.credits;
  }
  log({ installId, type: 'monthly', credits: m.credits, balance: acc.credits });
  saveNow();
}

export function setPaymentMethod(installId, method) {
  const acc = account(installId);
  acc.autopay = method ? { ...method, on: true } : undefined;
  save();
}

export function setAutopay(installId, on) {
  const acc = account(installId);
  if (acc.autopay) acc.autopay.on = Boolean(on);
  save();
  return acc;
}

/** Номера, под которыми аккаунт встречается в журнале: нынешний и те, под которыми человек был гостем. */
const numbersOf = (installId) => [installId, ...aliases.of(installId)];

/** Последние операции аккаунта из журнала (для поддержки): списания, возвраты, покупки. Читает только хвост файла. */
export function history(installId, limit = 5) {
  const mine = numbersOf(installId);
  try {
    const fd = fs.openSync(ledgerFile(), 'r');
    const size = fs.fstatSync(fd).size, length = Math.min(size, 2_000_000);
    const buffer = Buffer.alloc(length);
    fs.readSync(fd, buffer, 0, length, size - length);
    fs.closeSync(fd);
    return buffer.toString('utf8').split('\n').reverse().flatMap((line) => {
      if (!mine.some((id) => line.includes(id))) return [];
      try { const e = JSON.parse(line); return mine.includes(e.installId) ? [e] : []; } catch { return []; }
    }).slice(0, limit);
  } catch { return []; }
}

// ---------- история кредитов для приложения ----------

/** Названия функций в истории (приложение показывает свои переводы по `feature` и `kind`, это — запасной вариант). */
export const KIND_TITLES = {
  helper: 'Вопросы Нике', assistant: 'Вопросы Нике', tts: 'Голос Ники', chat: 'Вопрос ИИ', vision: 'Разбор фото', material: 'Свой материал', priceEstimate: 'Цены материалов',
  imageEdit: 'Рендер', image: 'Картинка по описанию', json: 'Дизайн комнаты', smeta: 'Смета по документам',
  houseRoof: 'Крыша по фото', houseScan: 'Дом снаружи', photo3d: 'Предмет в 3D', walk: 'Видеоролик прогулки',
  enhance: 'Улучшение до 4K', finish: 'Примерить отделку',
};
/** Кадр по ключу задачи приложения: «live360:…» — панорама 360°, «walk:…» — кадр прогулки, «house:…» — кадр дома. */
const SUBJECT_TITLES = { live360: 'Фото 360°', walk: 'Видеоролик прогулки', house: 'Дом в 360°' };
const prefixOf = (ref) => (typeof ref === 'string' ? ref.split(':')[0] : '');
export const subjectOf = (ref) => {
  const prefix = prefixOf(ref);
  return SUBJECT_TITLES[prefix] ? prefix : undefined;
};
/**
 * Что это была за работа — тем же словом, что на плитке и кнопке (в приложении — Core/AIWork.swift). Разбор фото и ответы
 * по схеме различаются по инструменту запроса и записываются при списании, кадры — по ключу задачи.
 */
export const TOOL_FEATURES = {
  floor_plan: 'planPhoto', design_proposal: 'roomDesign', count_result: 'photoCount', receipt: 'receipt', quote: 'quoteCheck',
  room_size: 'roomSize', defects: 'defects', land_plot: 'parcel', yard_model: 'yardBuild', remark_fix: 'fixCheck', trouble: 'photoQuestion',
};
const REF_FEATURES = { photodesign: 'photoDesign', facade: 'facade', live360: 'photo360', street360: 'photo360', walk: 'walkVideo', house: 'house360', house360: 'house360', housephotos: 'house360',
  render: 'render', design: 'render',
  // Сохранённые результаты приложения: поиск цен внутри проверки сметы идёт с ключом проверки — в истории это одна работа.
  quote: 'quoteCheck', count: 'photoCount', sizes: 'roomSize', prices: 'materialPrices', parcel: 'parcel', similar: 'similar' };
export const FEATURE_TITLES = {
  planPhoto: 'План по фото', roomDesign: 'Дизайн комнаты', photoCount: 'Посчитать штуки', receipt: 'Снять чек', quoteCheck: 'Проверить смету мастера',
  roomSize: 'Размеры по фото', defects: 'Замечания по фото', photoDesign: 'Дизайн по фото', photo360: 'Фото 360°', walkVideo: 'Видеоролик прогулки',
  house360: 'Дом в 360°', render: 'Рендер', facade: 'Фасад дома', scanDetails: 'Детали комнаты по скану', photoQuestion: 'Вопрос с фото',
  materialPrices: 'Цены материалов', parcel: 'Выписка на участок', yardBuild: 'Постройка по словам', fixCheck: 'Проверка исправления', similar: 'Найти такую же',
};
const FEATURES = new Set(Object.keys(FEATURE_TITLES));
export const featureOf = (entry) => (FEATURES.has(entry?.feature) ? entry.feature : REF_FEATURES[prefixOf(entry?.ref)]);
/** Сколько операция может идти: дольше без отметки «готово» и без возврата — считаем выполненной. */
const RUNNING_MS = { smeta: 40 * 60_000, photo3d: 60 * 60_000, walk: 30 * 60_000, enhance: 15 * 60_000, finish: 15 * 60_000, houseScan: 90 * 60_000,
  // Ответ Ники приходит за секунды: в истории вопрос не висит «в работе» десять минут.
  helper: 60_000, assistant: 60_000 };
export const runningMs = (kind) => RUNNING_MS[kind] ?? 10 * 60_000;
const SPEND_TYPES = new Set(['charge', 'pack', 'free']);
const TOPUP_TYPES = new Set(['welcome', 'grant', 'sandbox', 'trial', 'monthly', 'support', 'dev', 'revoke', 'prorate', 'moved', 'joined']);
const HISTORY_MAX_BYTES = Number(process.env.BILLING_HISTORY_MAX_BYTES || 16 * 1024 * 1024);
const HISTORY_CHUNK = 256 * 1024;

/**
 * Строки журнала с одним из `needles` (номера установки) с конца — новые первыми, не больше `maxBytes`; упёрлись в предел — в конце null.
 * Куски режутся по байтам, поэтому режем на строки в latin1 (байт = знак, '\n' не бывает внутри русской буквы).
 */
function* ledgerBackward(needles, maxBytes = HISTORY_MAX_BYTES) {
  let fd;
  try { fd = fs.openSync(ledgerFile(), 'r'); } catch { return; }
  try {
    const size = fs.fstatSync(fd).size;
    let position = size, read = 0, rest = '';
    while (position > 0 && read < maxBytes) {
      const length = Math.min(HISTORY_CHUNK, position);
      position -= length; read += length;
      const buffer = Buffer.alloc(length);
      fs.readSync(fd, buffer, 0, length, position);
      const lines = (buffer.toString('latin1') + rest).split('\n');
      rest = position > 0 ? lines.shift() : '';
      for (let i = lines.length - 1; i >= 0; i--) if (needles.some((needle) => lines[i].includes(needle))) yield Buffer.from(lines[i], 'latin1').toString('utf8');
    }
    if (position > 0) yield null; // упёрлись в предел — дальше не читали
  } finally { fs.closeSync(fd); }
}

function topupRow(entry) {
  // Тестовая покупка App Store в истории — как обычная покупка (или пробный период): кредиты и пакет те же.
  const e = entry.type === 'sandbox' ? { ...entry, type: entry.trial ? 'trial' : 'grant' } : entry;
  const p = e.product ? product(e.product) : null;
  const titles = { welcome: 'Подарок за установку', joined: 'Кредиты до входа в аккаунт', trial: 'Пробный период', monthly: 'Кредиты подписки за месяц', support: 'Компенсация от поддержки', dev: 'Подарок разработчикам', revoke: 'Возврат покупки', prorate: 'Возврат части подписки',
    moved: Number(e.credits) > 0 ? 'Подписка перенесена сюда' : 'Подписка перенесена на другой iPhone' };
  return {
    id: `${e.type}-${e.ref || e.at}`, at: e.at, type: 'topup', kind: e.type === 'grant' ? 'purchase' : e.type,
    title: e.type === 'grant' ? (p?.title || 'Покупка') : (e.type === 'trial' && p ? `${titles.trial}: ${p.title}` : titles[e.type]),
    ...(p ? { product: p.id, ...(p.titleEn ? { titleEn: p.titleEn } : {}) } : {}),
    ...(e.type === 'dev' ? { titleEn: 'Developer gift' } : {}),
    ...(p?.grants && e.type === 'grant' ? { packGrants: p.grants } : {}),
    credits: Number(e.credits) || 0, refunded: 0, net: Number(e.credits) || 0,
    status: e.type === 'revoke' || e.type === 'prorate' ? 'refunded' : 'done',
  };
}

/** Разбор журнальных записей одной установки (в порядке времени) в операции: списание + доплаты + возвраты + готовность. */
export function groupOperations(entries, { now = Date.now() } = {}) {
  const ops = new Map(), rows = [], legacy = {};
  let seq = 0;
  const target = (e) => {
    if (e.op && ops.has(e.op)) return ops.get(e.op);
    if (e.op) return null; // списание раньше прочитанного куска
    // Старые записи без номера: последняя операция того же вида за последний час.
    const last = legacy[e.kind];
    return last && Date.parse(e.at) - Date.parse(last.at) < 3_600_000 ? last : null;
  };
  for (const e of entries) {
    if (!e || typeof e.at !== 'string') continue;
    if (SPEND_TYPES.has(e.type)) {
      const op = {
        id: e.op || `l${Date.parse(e.at)}-${seq++}`, at: e.at, type: 'spend', kind: e.kind,
        title: e.title || FEATURE_TITLES[featureOf(e)] || SUBJECT_TITLES[subjectOf(e.ref)] || KIND_TITLES[e.kind] || 'Функция ИИ',
        credits: Math.max(0, -(Number(e.credits) || 0)), refunded: 0, ref: e.ref, subject: subjectOf(e.ref), feature: featureOf(e), units: e.units,
        pack: e.type === 'pack' ? e.used : undefined, free: e.type === 'free' || undefined, done: false, failed: false, packBack: false,
      };
      if (e.op) ops.set(e.op, op);
      legacy[e.kind] = e.op ? null : op;
      rows.push(op);
    } else if (TOPUP_TYPES.has(e.type)) {
      if ((e.type === 'welcome' || e.type === 'joined') && !(Number(e.credits) > 0)) continue;
      rows.push(topupRow(e));
    } else if (e.type === 'link') {
      const op = e.op && ops.get(e.op);
      if (op) { op.ref = e.ref; if (e.title) op.title = e.title; }
    } else {
      const op = target(e);
      if (!op) continue;
      const n = Number(e.credits) || 0;
      if (e.type === 'extra') { op.credits += Math.max(0, -n); op.done = true; }
      else if (e.type === 'trueup') { op.refunded += Math.max(0, n); op.done = true; }
      else if (e.type === 'refund') { if (n >= 0) op.refunded += n; else op.credits -= n; op.failed = true; }
      else if (e.type === 'pack-refund') { op.packBack = true; op.failed = true; }
      else if (e.type === 'done') op.done = true;
    }
  }
  for (const op of rows) {
    if (op.type !== 'spend') continue;
    op.refunded = Math.max(0, op.refunded);
    if (op.failed) op.status = op.refunded >= op.credits ? 'failed' : 'partly_refunded';
    else if (op.done) op.status = 'done';
    else op.status = now - Date.parse(op.at) < runningMs(op.kind) ? 'running' : 'done';
    op.net = op.credits - op.refunded;
    delete op.done; delete op.failed; delete op.packBack;
    for (const key of Object.keys(op)) if (op[key] === undefined) delete op[key];
  }
  return rows;
}

/**
 * Вопросы Нике — голосом, текстом и в «Помощи» — одной строкой за день (десятки вопросов не прячут рендеры и сметы);
 * озвучка прежних версий, за которую списывали кредиты или пакет, — своей строкой.
 */
const MERGED_DAILY = { helper: 'nika', assistant: 'nika', tts: 'tts' };
/** Без ответа и без списания (фраза была не к Нике, сбой) — в счёт вопросов дня не идёт. */
const answered = (row) => (row.status === 'failed' ? 0 : 1);
function mergeHelper(rows) {
  const out = [], days = new Map();
  for (const row of rows) {
    if (row.type !== 'spend' || !MERGED_DAILY[row.kind] || row.status === 'running') { out.push(row); continue; }
    if (!answered(row) && !row.credits) continue;
    const day = row.at.slice(0, 10);
    const key = `${MERGED_DAILY[row.kind]}-${day}`;
    const merged = days.get(key);
    if (!merged) {
      const first = { ...row, id: key, count: answered(row), lastAt: row.at };
      for (const own of ['ref', 'feature', 'subject', 'units']) delete first[own]; // строка — о всех вопросах дня, а не о последнем
      days.set(key, first); out.push(first);
      continue;
    }
    // Строки идут от новых к старым: время строки дня — самый ранний вопрос (так страницы не делят день на две строки).
    merged.count += answered(row); merged.at = row.at; merged.credits += row.credits; merged.refunded += row.refunded; merged.net += row.net;
    if (!(merged.free && row.free)) delete merged.free;
    if (row.status === 'done') merged.status = 'done';
  }
  return out.sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));
}

/**
 * История кредитов для приложения: операции новыми первыми, по `limit` за раз; `before` — время (ISO) последней строки
 * прошлой страницы. На первой странице — итоги текущего месяца (UTC): потрачено и возвращено.
 */
export function operations(installId, { limit = 30, before, now = Date.now() } = {}) {
  limit = Math.max(1, Math.min(100, Math.floor(Number(limit) || 30)));
  const cut = typeof before === 'string' && Number.isFinite(Date.parse(before)) ? before : null;
  const monthStart = new Date(Date.UTC(new Date(now).getUTCFullYear(), new Date(now).getUTCMonth(), 1)).toISOString();
  const entries = [];
  let starts = 0, stopDay = null, truncated = false, complete = true;
  const mine = numbersOf(installId);
  for (const line of ledgerBackward(mine)) {
    if (line === null) { truncated = true; break; }
    let e;
    try { e = JSON.parse(line); } catch { continue; }
    if (!mine.includes(e.installId) || typeof e.at !== 'string') continue;
    if (e.kind === 'tts' && e.type === 'free') continue; // голос входит в ответ: бесплатная озвучка прежних версий — не операция
    const older = !cut || e.at < cut;
    if (stopDay && e.at.slice(0, 10) < stopDay && (cut || e.at < monthStart)) { complete = false; break; }
    entries.push(e);
    if (older && (SPEND_TYPES.has(e.type) || TOPUP_TYPES.has(e.type))) {
      starts += 1;
      if (starts > limit && !stopDay) stopDay = e.at.slice(0, 10);
    }
  }
  entries.reverse();
  const all = mergeHelper(groupOperations(entries, { now }).reverse());
  const rows = all.filter((r) => !cut || r.at < cut);
  const page = rows.slice(0, limit);
  const more = rows.length > limit || !complete || truncated;
  const result = { operations: page, next: more && page.length ? page[page.length - 1].at : null };
  if (!cut) {
    const month = all.filter((r) => r.at >= monthStart);
    result.month = {
      from: monthStart,
      spent: month.reduce((t, r) => t + (r.type === 'spend' ? r.net : 0), 0),
      returned: month.reduce((t, r) => t + (r.type === 'spend' ? r.refunded : 0), 0),
      added: month.reduce((t, r) => t + (r.type === 'topup' && r.credits > 0 ? r.credits : 0), 0),
    };
    const acc = load().accounts[installId];
    if (acc) result.balance = acc.credits;
  }
  return result;
}

/** Компенсация от поддержки: кредиты на баланс (работает и при выключенной оплате). */
export function compensate(installId, credits, ref) {
  const n = Math.max(0, Math.min(5000, Math.floor(Number(credits) || 0)));
  if (!n) return 0;
  const acc = account(installId);
  acc.credits += n;
  acc.freeRub = round2((acc.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB) + n * CREDIT_FLOOR_RUB);
  log({ installId, type: 'support', credits: n, ref, balance: acc.credits });
  saveNow();
  return n;
}

// ---------- подарок разработчикам ----------
/**
 * Разовый подарок разработчикам и тестировщикам: DEV_GIFT_CREDITS кредитов (1000) один раз на установку за каждую раздачу
 * DEV_GIFT_REF («testers-1000-2026-12»; новая метка — новая раздача: прежние получатели получают снова). Учёт как у компенсации поддержки (баланс + freeRub),
 * в журнале — тип 'dev'. Проверка и запись — синхронно, в одном такте: два одновременных запроса не дадут дважды.
 * Кому:
 * - номер установки или номер аккаунта (SP‑XXXX‑XXXX, виден в приложении) из DEV_INSTALL_IDS — всегда, без лимитов;
 * - при DEV_GIFT=on ещё и сборке TestFlight с доказательством (`proof`), которое проверил сервер: подписанная Apple
 *   AppTransaction среды Sandbox нашего приложения (payments.testflightProof) у запроса с сессией App Attest.
 *   Одна AppTransaction (proof.id — Apple ID
 *   тестировщика) — один подарок за раздачу, сколько бы установок её ни прислали; не больше DEV_GIFT_PER_IP (5)
 *   с одного адреса и DEV_GIFT_MAX (200) на раздачу.
 * DEV_GIFT: off — выключено; list (по умолчанию) — только по списку; on — список и TestFlight.
 */
export const devGiftMode = () => {
  const mode = String(process.env.DEV_GIFT || '').trim().toLowerCase();
  // По умолчанию — только список (DEV_INSTALL_IDS). on — ещё и любая сборка TestFlight, но ей не больше
  // DEV_GIFT_TESTFLIGHT_CREDITS (100).
  return mode === 'off' || mode === 'on' ? mode : 'list';
};
const devList = () => new Set(String(process.env.DEV_INSTALL_IDS || '').split(',').map((id) => id.trim().toUpperCase()).filter(Boolean));
const envInt = (name, fallback, max) => Math.max(0, Math.min(max, Math.floor(Number(process.env[name] ?? fallback) || 0)));
export function devGift(installId, { proof = null, ip = '' } = {}) {
  const mode = devGiftMode();
  if (mode === 'off' || !installId) return 0;
  let n = envInt('DEV_GIFT_CREDITS', 1000, 5000);
  const ref = String(process.env.DEV_GIFT_REF || 'testers-1000-2026-12').trim() || 'testers-1000-2026-12';
  if (!n) return 0;
  const s = load();
  const acc = account(installId);
  if ((acc.devGifts || []).includes(ref)) return 0;
  const list = devList();
  ip = placeOf(ip);
  const listed = list.has(String(installId).toUpperCase()) || list.has(acc.code);
  const tester = !listed && mode === 'on' && proof?.channel === 'testflight' && proof.id ? proof : null;
  if (!listed && !tester) return 0;
  s.devGift ||= {};
  const round = (s.devGift[ref] ||= { count: 0, ips: {}, ids: {} });
  // Тестировщик — отпечатком; у прежних версий сервера — как есть.
  const who = tester ? fingerprint('person', tester.id) : null;
  if (tester) {
    if (round.ids[who] || round.ids[tester.id]) return 0; // эта AppTransaction уже получила подарок — другой установкой
    if (round.count >= envInt('DEV_GIFT_MAX', 200, 100_000)) return 0;
    if (ip && (round.ips[ip] || 0) >= envInt('DEV_GIFT_PER_IP', 5, 1000)) return 0;
    round.ids[who] = installId;
    round.count += 1;
    if (ip) round.ips[ip] = (round.ips[ip] || 0) + 1;
  }
  if (tester) n = Math.min(n, envInt('DEV_GIFT_TESTFLIGHT_CREDITS', 100, 5000));
  if (!n) return 0;
  (acc.devGifts ||= []).push(ref);
  acc.credits += n;
  acc.freeRub = round2((acc.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB) + n * CREDIT_FLOOR_RUB);
  log({ installId, type: 'dev', credits: n, ref, channel: listed ? 'list' : 'testflight', ...(tester ? { proof: who, ip } : {}), balance: acc.credits });
  saveNow();
  return n;
}

// ---------- «Удалить данные» (erase.js) ----------

/** Аккаунт установки, если он есть (в отличие от `account`, не создаёт). */
export const peek = (installId) => (isKnown(installId) ? load().accounts[installId] : null);

/** Что человек потеряет вместе с аккаунтом. Подписку App Store отменяет только он сам: она названа отдельно. */
export function holdings(installId) {
  const acc = peek(installId), plan = acc?.plan && Date.parse(acc.plan.until) > Date.now() ? acc.plan : null;
  return {
    credits: acc?.credits || 0, packs: Object.fromEntries(Object.entries(acc?.packs || {}).filter(([, n]) => n > 0)),
    plan: plan ? { id: plan.id, product: plan.product, until: plan.until } : null,
    subscription: plan?.source === 'appstore' ? { source: 'appstore', until: plan.until } : null,
  };
}

/** Что от удалённой установки помнит её отпечаток: разовые подарки были, бесплатное за сегодня потрачено. */
const HAD = ['freeDay', 'freeUsed', 'empty', 'devGifts', 'trialAt', 'welcomeRefused'];
/**
 * Аккаунта больше нет. Покупки нужны учёту и возвратам денег — они остаются под случайным именем. Подписка App Store не
 * пропадает: её периоды и оставшиеся месяцы годовой дождутся следующей установки этого Apple ID. От самой установки
 * остаётся отпечаток с одним фактом: подарки уже были. Возвращает новое имя — для журналов (затем — erasureDone); null —
 * об установке ничего не известно.
 */
export function forgetInstall(installId, also = []) {
  const s = load(), acc = peek(installId), name = s.erasing?.[installId] ?? `erased-${crypto.randomBytes(9).toString('hex')}`;
  if (!acc && !s.erasing?.[installId] && !Object.values(s.refs).some((entry) => entry.installId === installId)) return null;
  part(s, 'erasing')[installId] = name;
  // Прежние номера гостя: в журнале они ещё есть, а подарок по ним второй раз не положен.
  for (const id of also) {
    delete s.accounts[id];
    s.erasing[id] = name;
    part(s, 'erased')[fingerprint('install', id)] ??= { at: new Date().toISOString().slice(0, 10) };
  }
  if (acc) {
    const { plan } = acc, bought = plan?.source === 'appstore' && plan.monthly && Date.parse(plan.until) > Date.now() ? s.refs[plan.ref] : null;
    if (bought) bought.rest = { monthly: plan.monthly, net: round2((bought.net || 0) * (plan.monthly.left ?? 11) / 12) };
    // `gift` — подарок новичку ещё не приходил: он останется за ней.
    part(s, 'erased')[fingerprint('install', installId)] = { at: new Date().toISOString().slice(0, 10), ...(acc.welcomePending ? { gift: true } : {}),
      had: Object.fromEntries(HAD.filter((key) => acc[key] !== undefined).map((key) => [key, acc[key]])) };
    for (const code of [acc.code, ...(acc.codes || [])]) if (codes().get(code) === installId) codes().delete(code);
    delete s.accounts[installId];
  }
  for (const entry of Object.values(s.refs)) {
    if (entry.installId === installId) { entry.installId = name; delete entry.appleAccount; }
    if (entry.also && Object.hasOwn(entry.also, installId)) { entry.also[name] = entry.also[installId]; delete entry.also[installId]; }
  }
  for (const link of Object.values(s.chains || {})) {
    if (link.installId === installId) { link.installId = null; delete link.pinned; }
    if (link.before === installId) delete link.before;
    if (link.installs) delete link.installs[installId];
  }
  for (const { ids = {} } of Object.values(s.devGift)) {
    for (const [who, id] of Object.entries(ids)) if (id === installId) { delete ids[who]; ids[who.startsWith('at:') ? fingerprint('person', who) : who] = name; }
  }
  holds.delete(installId);
  saveNow();
  return name;
}
/** Удаления, у которых журналы ещё не переписаны: [номер установки, новое имя]. */
export const unfinishedErasures = () => Object.entries(load().erasing || {});
/** Журналы переписаны: в файле балансов этой установки больше нет — и в его копиях тоже. */
export function erasureDone(installId) { delete load().erasing?.[installId]; saveNow(); renewCopies(file()); }

/** Телефон вышел из аккаунта: дальше он — гость с пустым счётом. Подарок новичку у этого человека уже был. */
export function guest(installId) {
  account(installId).welcomePending = false;
  save();
}

const SAME_DAY = ['empty', 'redo', 'overheard'];
/** Счёт гостя `from` — в счёт аккаунта `to`: остаток, пакеты, тариф, покупки и то, что ещё идёт. */
function merge(s, from, to) {
  const old = s.accounts[from], acc = account(to), now = Date.now();
  // Подарок новичку — один на человека: у аккаунта он уже был — подарок гостя, который ничего не покупал, не складывается.
  const gifted = !old.welcomePending && !old.welcomeRefused && !acc.welcomePending && !(old.netRub > 0);
  const moved = old.credits > 0 && gifted ? Math.max(0, old.credits - WELCOME_CREDITS) : old.credits || 0;
  if (!old.welcomePending) acc.welcomePending = false;
  const free = (a) => a.freeRub ?? WELCOME_CREDITS * CREDIT_FLOOR_RUB;
  if (old.sandbox) acc.sandbox = acc.sandbox ? { ...old.sandbox, ...acc.sandbox } : { ...old.sandbox, freeBase: round2((old.sandbox.freeBase || 0) + (acc.freeCostRub || 0)) };
  acc.freeRub = round2(free(acc) + free(old) - ((old.credits || 0) - moved) * CREDIT_FLOOR_RUB);
  for (const key of ['netRub', 'costRub', 'freeCostRub']) if (old[key]) acc[key] = round2((acc[key] || 0) + old[key]);
  acc.credits += moved;
  if (old.carry) acc.carry = Math.min(0.999, (Number(acc.carry) || 0) + Number(old.carry));
  for (const [unit, n] of Object.entries(old.packs || {})) (acc.packs ||= {})[unit] = (acc.packs[unit] || 0) + n;
  if (old.packUses?.length) acc.packUses = [...(acc.packUses || []), ...old.packUses].sort((a, b) => a.at - b.at).slice(-USES_KEEP);
  // Бесплатные вопросы и дневные пределы — одни на человека.
  if (old.freeDay && old.freeDay === utcDay()) {
    if (acc.freeDay !== old.freeDay) Object.assign(acc, { freeDay: old.freeDay, freeUsed: {} });
    for (const [kind, n] of Object.entries(old.freeUsed || {})) (acc.freeUsed ||= {})[kind] = (acc.freeUsed[kind] || 0) + n;
  }
  for (const key of SAME_DAY) if (old[key]?.day === utcDay() && acc[key]?.day !== utcDay()) acc[key] = old[key];
  for (const key of ['trialAt', 'person', 'autopay']) if (old[key] && !acc[key]) acc[key] = old[key];
  if (old.devGifts) acc.devGifts = [...new Set([...(acc.devGifts || []), ...old.devGifts])];
  const until = (plan) => Date.parse(plan?.until) || 0;
  if (until(old.plan) > now && (until(acc.plan) <= now || (until(old.plan) > until(acc.plan) && !acc.plan.monthly))) acc.plan = old.plan;
  // Старый номер аккаунта могли записать для оплаты на сайте: платёж по нему придёт сюда же.
  acc.codes = [...new Set([...(acc.codes || []), old.code, ...(old.codes || [])].filter(Boolean))];
  delete s.accounts[from];
  for (const code of acc.codes) codes().set(code, to);
  for (const entry of Object.values(s.refs)) {
    if (entry.installId === from) entry.installId = to;
    if (entry.also && Object.hasOwn(entry.also, from)) { entry.also[to] = (entry.also[to] || 0) + entry.also[from]; delete entry.also[from]; }
  }
  for (const link of Object.values(s.chains || {})) {
    if (link.installId === from) link.installId = to;
    if (link.before === from || link.before === link.installId) delete link.before;
    if (link.installs?.[from]) { link.installs[to] = Math.min(link.installs[to] ?? Infinity, link.installs[from]); delete link.installs[from]; }
  }
  for (const { ids = {} } of Object.values(s.devGift)) for (const [who, id] of Object.entries(ids)) if (id === from) ids[who] = to;
  if (holds.has(from)) { holds.set(to, new Map([...(holds.get(to) || []), ...holds.get(from)])); holds.delete(from); }
  log({ installId: to, type: 'joined', credits: moved, balance: acc.credits });
  return { credits: moved };
}
/** Гость вошёл в аккаунт, который уже был (join.js). Возвращает { credits } — сколько его кредитов пришло. */
export function join(from, to) {
  const s = load();
  let result = { credits: 0 };
  if (from === to) return result;
  if (Object.prototype.propertyIsEnumerable.call(s.accounts, from)) result = merge(s, from, to);
  follow(s, from, to);
  saveNow();
  return result;
}

export function allAccounts() { return Object.entries(load().accounts); }
/**
 * Аккаунты, где ничего не было: приложение открыли один раз (или номер выдумали) и месяц не возвращались. Вернутся — аккаунт
 * заведётся снова с тем же номером, подарок по-прежнему будет ждать. Всё, где были кредиты, покупки или подарок, остаётся.
 */
export function dropEmpty(now = Date.now()) {
  const plain = new Set(['code', 'credits', 'createdAt', 'seenAt', 'welcomePending', 'netRub', 'costRub', 'freeRub', 'freeCostRub', 'packs', 'freeUsed', 'freeDay', 'uses', 'carry']);
  const nothing = (value) => !value || (typeof value === 'object' && !Object.values(value).some(Boolean));
  const empty = (acc) => !acc.credits && !acc.netRub && !acc.costRub && !acc.freeCostRub && !acc.carry && nothing(acc.packs) && nothing(acc.uses)
    && (acc.welcomePending || !(WELCOME_CREDITS > 0)) && Object.entries(acc).every(([key, value]) => plain.has(key) || nothing(value));
  let dropped = 0;
  for (const [installId, acc] of allAccounts()) {
    if (now - Math.max(Date.parse(acc.createdAt) || 0, acc.seenAt || 0) < MONTH_MS || !empty(acc) || heldRub(installId)) continue;
    delete load().accounts[installId];
    codes().delete(acc.code);
    dropped += 1;
  }
  if (dropped) save();
  return dropped;
}
export function persist() { save(); }

/**
 * What the app shows: balance, plan, prices of functions and products. Приложение спрашивает это первым при запуске —
 * здесь же разовый подарок разработчикам (`devProof` — проверенное сервером доказательство сборки TestFlight).
 */
export function me(installId, { ip = '', attested = false, devProof = null, person = null } = {}) {
  monthlyTopUp(installId);
  const acc = account(installId, ip, { attested, person });
  touch(installId);
  const gift = devGift(installId, { proof: devProof, ip });
  const active = acc.plan && Date.parse(acc.plan.until) > Date.now() ? acc.plan : null;
  return {
    enabled: enabled(), code: acc.code, credits: acc.credits, plan: active,
    autopay: acc.autopay ? { on: acc.autopay.on, title: acc.autopay.title } : null,
    packs: Object.fromEntries(Object.entries(acc.packs || {}).filter(([, n]) => n > 0)),
    // `tts` — для сборок до новой расстановки экранов: они подписывают под голосом его цену, а без неё пишут «1 кредит». Голос входит в ответ.
    prices: { ...PRICES, tts: 0 }, helperFreePerDay: HELPER_FREE_PER_DAY, freePerDay: FREE_PER_DAY, smetaMaxPages: SMETA_MAX_PAGES, textPerPage: TEXT_PER_PAGE,
    // Подарок новичку: сколько кредитов и ждёт ли он ещё («Подарок — 10 кредитов — придёт в ближайшие дни»).
    welcomePending: Boolean(acc.welcomePending), welcomeCredits: WELCOME_CREDITS,
    // Кредиты уже тратили или покупали: остаток, равный подарку, — уже не подарок.
    welcomeUsed: Boolean(acc.costRub > 0 || acc.netRub > 0),
    question: question(installId, { attested }),
    // Сколько бесплатных уже ушло сегодня (лист Ники: «Бесплатно сегодня: 14 из 20»).
    freeUsed: acc.freeDay === new Date().toISOString().slice(0, 10) ? { ...(acc.freeUsed || {}) } : {},
    trial: TRIAL_CREDITS > 0 ? { days: TRIAL_DAYS, credits: TRIAL_CREDITS } : null,
    products: PRODUCTS.filter((p) => !HIDDEN_PRODUCTS.has(p.id)).map(({ id, title, titleEn, plan, credits, rub, usd, apple, days, grants, includes }) => ({ id, title, titleEn, plan: plan || null, credits, rub, usd, apple, days: days || null, grants: grants || null, includes: includes || null })),
    payUrl: process.env.PAY_PAGE_URL || null,
    ...(gift ? { devGift: gift } : {}),
  };
}
