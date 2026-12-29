import crypto from 'node:crypto';
// АртСтрой AI server: the app talks only to this server; all AI keys stay here.
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import zlib from 'node:zlib';
import { pipeline } from 'node:stream';
import { config } from './config.js';
import { ApiError, appLanguage, languageNote, publicMessage, errorBody, sleep } from './util.js';
import { sectionNames } from './section-names.js';
import { esc, languageOf, pageLanguage, shell } from './page-kit.js';
import { consume as limitConsume, consumePaid as limitConsumePaid, refund as limitRefund, consumeUncounted, refundUncounted, consumeAnswerVoice, refundAnswerVoice, remaining, perMinuteLimits } from './limits.js';
import * as billing from './billing.js';
import * as payments from './payments.js';
import { payPage, donePage } from './paypage.js';
import * as ai from './ai.js';
import { engineCost, frameEngines, imageEngines, legacyEditEngines, precisePrompt, renderChoices, renderWithFallback } from './providers/images.js';
import { alignRoles, composeRecipePrompt, normalizeRecipe, MAX_FACTS, MAX_ROLES } from './render-rules.js';
import { designChoices, modelOrder, modelPrice, offers } from './providers/openrouter.js';
import * as pricing from './pricing.js';
import * as hh from './hh.js';
import * as avito from './avito.js';
import * as market from './market.js';
import * as house from './house.js';
import * as metal from './metal.js';
import * as reports from './reports.js';
import * as support from './support.js';
import * as consent from './consent.js';
import * as shares from './shares.js';
import * as crew from './crew.js';
import * as objectSync from './object-sync.js';
import * as solar from './solar.js';
import * as tenders from './tenders.js';
import * as photo3d from './photo3d.js';
import * as media from './media.js';
import * as attest from './attest.js';
import * as people from './people.js';
import * as login from './login.js';
import * as dexatel from './dexatel.js';
import * as pages from './pages.js';
import * as modelShares from './model-shares.js';
import * as walkShares from './walk-shares.js';
import * as voteShares from './vote-shares.js';
import * as together from './together.js';
import * as proposals from './proposals.js';
import * as links from './links.js';
import * as passport from './passport.js';
import { closedPage } from './link-kit.js';
import * as estimate from './estimate.js';
import * as smeta from './smeta.js';
import { xlsxToText } from './xlsx.js';
import * as materials from './materials.js';
import * as photoTools from './photo-tools.js';
import * as roof from './roof.js';
import * as houseScans from './house-scans.js';
import * as houseWorker from './house-worker.js';
import * as cad from './cad.js';
import { metered, record as recordCost, owner as costOwner } from './costs.js';
import * as assistant from './assistant.js';
import * as tts from './tts.js';
import * as freePhrases from './free-phrases.js';
import * as answerVoice from './answer-voice.js';
import * as voiceAhead from './voice-ahead.js';
import * as scanDetails from './scanDetails.js';
import * as aiSwitch from './ai-switch.js';
import * as guard from './guard.js';
import * as erase from './erase.js';
import * as news from './news.js';
import { namesIn } from './files.js';
import { requireContent } from './empty-answers.js';
import { toTheEnd } from './long-wait.js';

/** Номер установки; имена, которые есть у каждого объекта JavaScript, номерами не бывают. */
const INSTALL_ID = { test: (id) => /^[A-Za-z0-9-]{16,64}$/.test(id) && !(id in Object.prototype) };
const UUID_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/**
 * Номер установки из заголовка. Приложение всегда шлёт UUID заглавными (UUID().uuidString): тот же номер строчными или
 * вперемешку — та же установка, а не новый аккаунт.
 */
const phoneIdOf = (req) => {
  const raw = String(req.headers['x-install-id'] || '');
  return UUID_ID.test(raw) ? raw.toUpperCase() : raw;
};
/** Чей это запрос: человек вошёл — номер его аккаунта, один на всех его телефонах (people.js); гость — номер установки. */
const installIdOf = (req) => {
  const phone = phoneIdOf(req);
  return INSTALL_ID.test(phone) ? people.idFor(phone) : phone;
};

/** Сравнение токена приложения за постоянное время. */
function sameToken(given, expected) {
  const a = Buffer.from(String(given || ''));
  const b = Buffer.from(String(expected));
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/**
 * Токен приложения: текущий (APP_TOKEN) и, на время ротации, предыдущий (APP_TOKEN_PREVIOUS) — сборки со старым
 * токеном работают, пока новая не разошлась. Ротация — docs/ARCHITECTURE.md.
 */
function validToken(given) {
  return [config.appToken, process.env.APP_TOKEN_PREVIOUS || ''].filter(Boolean).some((token) => sameToken(given, token));
}

function send(res, status, body) {
  const data = guard.jsonText(body);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(data), 'Cache-Control': 'no-store' });
  res.end(data);
}

/** Сырое тело: кадр JPEG и т. п. */
const readRaw = (req, limit) => guard.readAll(req, limit, 'Слишком большой кадр.');
async function readBody(req, limit = config.maxBodyBytes) {
  const data = await guard.readAll(req, limit);
  let body = null;
  try { body = JSON.parse(data.toString('utf8') || '{}'); } catch { /* не JSON */ }
  if (body === null || typeof body !== 'object') throw new ApiError(400, 'Неверный формат запроса.');
  return body;
}
/** Тело формы из браузера (x-www-form-urlencoded) — для страниц запроса цен и поддержки. */
const readForm = async (req, limit = 64 * 1024) => new URLSearchParams((await guard.readAll(req, limit, 'Слишком большая форма.')).toString('utf8'));

/**
 * Validates the app's messages: [{role, text, image?(base64 jpeg)}]. Длинная переписка — последние сообщения в пределах
 * maxChars знаков (последнее — всегда, при необходимости обрезанное), фото — только у последних maxImages сообщений.
 */
function cleanMessages(list, { maxChars = 120_000, maxImages = 4 } = {}) {
  if (!Array.isArray(list) || list.length === 0 || list.length > 40) throw new ApiError(400, 'Нет сообщений.');
  const all = list.map((m) => ({
    role: m?.role === 'assistant' ? 'assistant' : 'user',
    text: String(m?.text ?? '').slice(0, 60_000),
    image: typeof m?.image === 'string' && m.image.length > 100 && m.image.length < 8_000_000 ? m.image : undefined,
  }));
  const kept = [];
  let chars = 0, images = 0;
  for (let i = all.length - 1; i >= 0; i -= 1) {
    const m = all[i];
    if (kept.length && chars + m.text.length > maxChars) break;
    if (!kept.length && m.text.length > maxChars) m.text = m.text.slice(-maxChars);
    if (m.image) { if (images >= maxImages) m.image = undefined; else images += 1; }
    chars += m.text.length;
    kept.unshift(m);
  }
  while (kept.length > 1 && kept[0].role === 'assistant') kept.shift(); // переписка начинается с человека
  return kept;
}
/** Пожелания к рендеру — по‑английски (модели картинок понимают его лучше). Подсказка своя: этим путём чат не заменить. */
const TRANSLATE_WISHES = "Translate the user's text into a concise English prompt for a photorealistic image model. Output only the prompt, no quotes.";
const WISHES_MS = 5_000;
/** Дизайн‑концепция и план по картинке стоят как дизайн, даже с приложенной картинкой; остальное с фото — разбор фото. */
const DESIGN_TOOLS = new Set(['design_proposal', 'floor_plan']);
/** Инструменты без снимка со своей моделью: выбранная для дизайна их не касается. `out` — обычный ответ в токенах, для цены. */
const TOOL_MODELS = {
  yard_model: { model: 'anthropic/claude-sonnet-5.6', effort: 'medium', out: 6_900, timeoutMs: 100_000, spare: { model: 'anthropic/claude-opus-5.5', effort: 'medium', timeoutMs: 95_000 } },
};
const ownModel = (name) => (Object.hasOwn(TOOL_MODELS, name) && ai.activeProviders()[0] === 'openrouter' && offers(TOOL_MODELS[name].model) ? TOOL_MODELS[name] : null);

// ---------- цена по размеру задачи ----------
/** Номер сборки приложения из User-Agent («Markaryan/133 CFNetwork/… Darwin/…»); 0 — неизвестно. */
export function appBuild(req) {
  const match = /^[^\s/]+\/(\d+)\s+CFNetwork\//.exec(String(req?.headers?.['user-agent'] || ''));
  return match ? Number(match[1]) : 0;
}
/**
 * Цена по размеру задачи — с этой сборки приложения: она показывает такую цену заранее. Старые сборки платят прежнюю
 * (ту, что показывают), пока не обновятся. PRICING_V2=all — для всех, off — ни для кого.
 */
export const PRICING_V2_BUILD = () => Number(process.env.PRICING_V2_BUILD || 132);
/** С какой сборки работают платные функции ИИ (0 — со всех). Вместе с PRICING_V2=all закрывает старые цены. */
const MIN_PAID_BUILD = () => Math.max(0, Number(process.env.MIN_PAID_BUILD || 0) || 0);
export function pricingV2(req) {
  const mode = String(process.env.PRICING_V2 || '').toLowerCase();
  if (mode === 'all') return true;
  if (mode === 'off') return false;
  // Приложение само говорит, что показывает цену по размеру задачи (любая сборка из Xcode или TestFlight);
  // без заголовка — по номеру сборки (TestFlight 132 вышел до заголовка).
  if (String(req?.headers?.['x-app-pricing'] || '') === '2') return true;
  return appBuild(req) >= PRICING_V2_BUILD();
}
/** Оценка задачи → {v2, credits, estUsd, …}: billing.price берёт кредиты отсюда, settle сверяет по факту. */
function sized(req, kind, task, base = {}, { always = false } = {}) {
  if (!always && !pricingV2(req)) return Object.keys(base).length ? base : undefined;
  const usd = pricing.estimateUsd(kind, task);
  const { price, ...about } = task;
  return { ...base, ...about, v2: true, credits: pricing.creditsForUsd(kind, usd), estUsd: Number(usd.toFixed(5)) };
}
/** «Разбор фото» приложение показывает одной ценой (`pricing.vision`), сколько бы снимков ни ушло: дороже не списываем. */
const visionShown = () => pricing.creditsForUsd('vision', pricing.textUsd(modelPrice(config.openrouter.models[0]), { chars: 4_000, images: 1, out: pricing.EXPECTED_OUT.vision }));
function asShown(units) {
  if (!units?.v2 || units.credits <= visionShown()) return units;
  return { ...units, budgetCredits: units.credits, credits: visionShown() };
}
/**
 * Размер кадра, по которому цена показывается заранее: обычная инструкция по рецепту (правила + ≈ 4 000 знаков фактов
 * сцены ≈ 6 000 знаков) и 3 образца (линии, якорь, вид за окном). Это и потолок списания (см. /v1/ai/image-edit): кадр с
 * самой длинной инструкцией и 8 образцами дороже на ≈ $0,02 — разницу берёт на себя сервер; обычный кадр сверяется
 * по факту, лишнее возвращается. До 09.12 цена считалась по самой длинной инструкции и 8 образцам: кадр Nano Banana
 * Pro 2K выходил 5 кредитов вместо 4.
 */
export const FRAME_TASK = { promptChars: 6_000, references: 3 };
/**
 * Перерисовки кадра или фото после проверки геометрии на iPhone («…:a2», «…:a3» после оплаченного «…:a1» того же кадра) — за счёт
 * сервера: ИИ ошибся не по вине человека. Цена на экране — только кадры, без запаса на перерисовки (раньше одиночный
 * кадр показывался вдвое дороже). FREE_REDRAWS=off — перерисовки снова платные (приложение тогда показывает запас).
 */
export const freeRedraws = () => String(process.env.FREE_REDRAWS || 'on').toLowerCase() !== 'off';
/** Не больше перерисовок за счёт сервера на одну установку в сутки. */
const FREE_REDRAWS_PER_DAY = () => Math.max(0, Number(process.env.FREE_REDRAWS_PER_DAY ?? 20) || 0);
/** Из них — не больше перерисовок по просьбе человека («Перерисовать бесплатно» у готового рендера) в сутки. */
const FREE_USER_REDRAWS_PER_DAY = () => Math.max(0, Number(process.env.FREE_USER_REDRAWS_PER_DAY ?? 20) || 0);
const redrawDays = new Map();
const userRedrawDays = new Map();
/**
 * Перерисовка по просьбе человека: «<кадр>:r1» — новая версия готового рендера «<кадр>» (новое зерно), её попытки —
 * «<кадр>:r1:a1», «…:a2», «…:a3». Ключ кадра — тот, что приложение посылало при оплате; перерисовку перерисовки не даём.
 * Возвращает «<кадр>» для первой попытки перерисовки, иначе null.
 */
export function userRedrawBase(key) {
  if (typeof key !== 'string') return null;
  const match = /^(.+):r1:a1$/.exec(key);
  if (!match || /:r\d+(?::|$)/.test(match[1])) return null;
  return match[1];
}
/** Любая попытка перерисовки по просьбе человека («…:rN:aM»). */
export const isUserRedraw = (key) => typeof key === 'string' && /:r\d+:a\d+$/.test(key);
/** Счёт перерисовок установки за сегодня в `days`: можно ли ещё одну (и записать её). */
function takeDaily(days, installId, limit) {
  const day = new Date().toISOString().slice(0, 10);
  const used = days.get(installId);
  const count = used?.day === day ? used.count : 0;
  if (count >= limit) return false;
  if (days.size > 50_000) days.clear();
  days.set(installId, { day, count: count + 1 });
  return true;
}
function dailyLeft(days, installId, limit) {
  const used = days.get(installId);
  return limit - (used?.day === new Date().toISOString().slice(0, 10) ? used.count : 0);
}
/**
 * Перерисовка — того же кадра, а не новый дорогой кадр бесплатно: не дороже оплаченной первой попытки
 * (движок и разрешение — те же или дешевле).
 */
function dearerThanPaid(first, units) {
  const paidCredits = Number(first?.paidCredits);
  // Бесплатная попытка без цены оплаченной — не основание для ещё одной бесплатной.
  if (!Number.isFinite(paidCredits)) return true;
  return Number(units?.credits) > paidCredits;
}
/** Перерисовка — того же кадра: исходная картинка совпадает с оплаченной попыткой (у старых записей кэша отметки нет). */
const sameFrame = (first, frameHash) => !first?.frame || first.frame === frameHash;
/** Перерисовка по просьбе человека несёт цену и кадр оплаченного рендера: её попытки не дороже и того же кадра. */
function carriedPaid(installId, key) {
  const base = userRedrawBase(key) || /^(.+):a[23]$/.exec(key)?.[1];
  const paid = base ? cachedRender(installId, `${base}:a1`) : null;
  return paid && Number.isFinite(Number(paid.paidCredits)) ? { paidCredits: Number(paid.paidCredits), ...(paid.frame ? { frame: paid.frame } : {}) } : {};
}
/** Отпечаток исходного кадра — по нему перерисовка сверяется с оплаченной попыткой. */
const frameHashOf = (image) => crypto.createHash('sha256').update(String(image || '')).digest('hex').slice(0, 32);
/**
 * Перерисовка за счёт сервера, лимит суток:
 * — после проверки геометрии: ключ «…:a2»/«…:a3», первая попытка этого кадра готова (в кэше 3 часа);
 * — по просьбе человека: «<кадр>:r1:a1», оплаченный кадр «<кадр>:a1» готов не больше 3 часов назад (он в кэше).
 *   Одна на кадр: повтор того же ключа отдаёт готовую перерисовку из кэша, а «:r2» сервер не принимает.
 */
function freeRedraw(installId, key, units, { frame, attested = true } = {}) {
  if (!freeRedraws() || !billing.enabled() || typeof key !== 'string') return false;
  // Платные функции аккаунта остановлены (расход больше оплаты, лимит тестовых покупок) — и перерисовок за наш счёт нет.
  if (billing.isOverdrawn(installId, redrawRub(units))) return false;
  // ATTEST_STRICT=…,redraw — перерисовки за счёт сервера только подлинному приложению.
  if (!attested && billing.attestStrict().has('redraw')) return false;
  const base = userRedrawBase(key);
  if (base) {
    const paid = cachedRender(installId, `${base}:a1`);
    if (!paid || dearerThanPaid(paid, units) || !sameFrame(paid, frame)) return false;
    if (dailyLeft(redrawDays, installId, FREE_REDRAWS_PER_DAY()) <= 0) return false;
    if (!takeDaily(userRedrawDays, installId, FREE_USER_REDRAWS_PER_DAY())) return false;
    return takeDaily(redrawDays, installId, FREE_REDRAWS_PER_DAY());
  }
  const match = /^(.+):a([23])$/.exec(key);
  if (!match) return false;
  // «…:r1:a2/a3» сверяются с «…:r1:a1», а у неё — цена и кадр оплаченного рендера (перенесены при перерисовке).
  const first = cachedRender(installId, `${match[1]}:a1`);
  if (!first || dearerThanPaid(first, units) || !sameFrame(first, frame)) return false;
  return takeDaily(redrawDays, installId, FREE_REDRAWS_PER_DAY());
}
/** Чем оплачен вызов — для журнала расходов. */
const paidByOf = (paid) => (paid?.pack ? 'pack' : paid?.credits > 0 ? 'credits' : 'free');
/** Ответ на перерисовку по просьбе человека, на которую права уже нет: ничего не списываем (приложение обещало бесплатно). */
export const USER_REDRAW_REFUSED = 'Бесплатная перерисовка этого рендера уже использована или прошло больше 3 часов. Новый рендер — по цене на кнопке.';
/** Бюджет перерисовки за счёт сервера, ₽ — как у кадра. */
const redrawRub = (units) => Math.max(1, Number(units?.budgetCredits ?? units?.credits) || 1) * billing.CREDIT_FLOOR_RUB;
/** Перерисовка за счёт сервера: без списания, расход ИИ — в бесплатные расходы установки, бюджет — как у кадра. */
async function redrawCall(installId, units, fn) {
  const budgetUsd = redrawRub(units) / billing.RUB_PER_USD_COST;
  // Тестовые покупки: бюджет идущей перерисовки — в резерве, параллельные перерисовки не проходят мимо лимита.
  const held = billing.holdFree(installId, 'imageEdit', budgetUsd);
  try {
    return await metered('imageEdit', 0, fn, { budgetUsd, installId, free: true, units, paidBy: 'redraw' });
  } finally {
    if (held) billing.release(installId, { op: held });
  }
}
/** Кредиты за кадр движком `id` (как в списке движков, «провайдер:модель» или модель) в этом разрешении. */
export function frameCredits(id, resolution) {
  const text = String(id);
  const model = text.includes(':') ? text.slice(text.indexOf(':') + 1) : text;
  return pricing.creditsForUsd('imageEdit', pricing.frameUsd(model, resolution, FRAME_TASK));
}
/**
 * Что новая сборка показывает заранее (цена по размеру задачи): кредиты за кадр по движку и разрешению, дизайн‑концепция
 * по модели, разбор фото, вопрос, цены рынка на 25 позиций без цены, видеокарта (фото‑3D, кино‑прогулка) по формуле.
 * Итог всё равно сверяется по факту (billing.settle), поэтому это — честная оценка, а не обещание.
 */
export function pricingTable(installId, { attested = true } = {}) {
  const frames = {}, framesExact = {};
  for (const id of new Set([...imageEngines().map((e) => e.id), ...renderChoices().map((c) => c.id)])) {
    frames[id] = Object.fromEntries(pricing.RESOLUTIONS.map((r) => [r, frameCredits(id, r)]));
    // Точная цена кадра (дробная): приложение считает многокадровую задачу целиком — 6 граней точки 360° и т. п.
    const model = String(id).includes(':') ? String(id).slice(String(id).indexOf(':') + 1) : String(id);
    framesExact[id] = Object.fromEntries(pricing.RESOLUTIONS.map((r) => [r, Math.round(pricing.exactCreditsForUsd('imageEdit', pricing.frameUsd(model, r, FRAME_TASK)) * 100) / 100]));
  }
  const typical = (kind, model, size) => pricing.creditsForUsd(kind, pricing.textUsd(modelPrice(model), { ...size, out: pricing.EXPECTED_OUT[kind] }));
  const primary = config.openrouter.models[0];
  const design = {};
  for (const model of new Set([...config.openrouter.models, ...config.openrouter.designChoices])) design[model] = typical('json', model, { chars: 15_000, images: 1 });
  // Перерисовки за счёт сервера на сегодня кончились — приложение показывает цену с запасом на них и не обещает «бесплатно».
  const redraws = freeRedraws() && (attested || !billing.attestStrict().has('redraw')) && dailyLeft(redrawDays, installId, FREE_REDRAWS_PER_DAY()) > 0;
  // version 3 — сервер даёт бесплатную перерисовку готового рендера по просьбе человека («…:r1», `userRedraw`):
  // приложение показывает «Перерисовать бесплатно», только если версия не ниже 3.
  return {
    version: 3, fromBuild: PRICING_V2_BUILD(),
    defaultEngine: imageEngines()[0]?.id || null, frames, framesExact, redrawsFree: redraws, userRedraw: redraws && dailyLeft(userRedrawDays, installId, FREE_USER_REDRAWS_PER_DAY()) > 0,
    userRedrawHours: RENDER_CACHE_MS / 3_600_000,
    defaultModel: primary, json: design,
    vision: visionShown(),
    // Чтение снимка — по инструменту и числу фото (место в списке — от одного до четырёх); `vision` — сборкам, которые списка не знают.
    photoTools: Object.fromEntries(photoTools.names().map((name) => {
      const { model, out } = photoTools.readerOf(name);
      const kind = DESIGN_TOOLS.has(name) ? 'json' : 'vision';
      return [name, [1, 2, 3, 4].map((images) => pricing.creditsForUsd(kind, pricing.textUsd(modelPrice(model), { chars: 2_500, images, out })))];
    })),
    // Инструменты без снимка со своей моделью; остальные — `json`.
    tools: Object.fromEntries(Object.keys(TOOL_MODELS).filter(ownModel).map((name) => {
      const { model, out } = ownModel(name);
      return [name, pricing.creditsForUsd('json', pricing.textUsd(modelPrice(model), { chars: 6_000, images: 0, out }))];
    })),
    chat: typical('chat', primary, { chars: 6_000, images: 0 }),
    priceEstimate25: pricing.creditsForUsd('priceEstimate', pricing.priceSearchUsd(25)),
    // «До N» по числу позиций: место в списке — сколько позиций (0…40, больше за запрос не ищем).
    priceEstimateBy: Array.from({ length: 41 }, (_, n) => (n ? pricing.creditsForUsd('priceEstimate', pricing.priceSearchUsd(n)) : 0)),
    // Смета по документам — по числу позиций, а не по листам: «от» (короткий перечень на 10 позиций) и оценка перед
    // запуском (POST /v1/ai/smeta {quote: true}) — приложение показывает позиции и цену до списания.
    smetaFrom: pricing.creditsForUsd('smeta', pricing.smetaUsd({ textChunks: 1, textPositions: 10 })), smetaQuote: true, smetaWish: true,
    gpu: { rubPerMin: pricing.GPU_RUB_PER_MIN, photo3dBaseMin: 3, photo3dMinPerImage: 0.17, walkRubPerFrame: 0.5, walkRubPerTask: 1.5 },
  };
}
// ---------- готовый кадр по ключу задачи ----------
/**
 * Кадр прогулки, ракурс 360°, кадр дома: приложение шлёт ключ задачи (requestKey). Готовый кадр хранится 3 часа —
 * если ответ потерялся (приложение свернули, оборвалась связь), повтор отдаётся сразу и бесплатно; повтор, пока
 * кадр ещё рисуется, ждёт тот же рендер (второй раз не рисуем и не списываем).
 */
const RENDER_CACHE_MS = 3 * 3_600_000;
const RENDER_CACHE_MAX_BYTES = 1.5 * 1024 ** 3;
const renderInflight = new Map();
const renderCacheDir = () => path.join(config.dataDir, 'render-cache');
/** Чей кадр — отпечатком в начале имени: по нему кадры установки находятся, когда она удаляет свои данные. */
const renderOwner = (installId) => guard.fingerprint('render', installId).slice(0, 16);
const renderKeyHash = (installId, key) => crypto.createHash('sha256').update(`${installId}\n${key}`).digest('hex');
function renderCacheFile(installId, key) {
  const old = path.join(renderCacheDir(), `${renderKeyHash(installId, key)}.json`); // кадры прежней версии сервера (3 часа)
  return fs.existsSync(old) ? old : path.join(renderCacheDir(), `${renderOwner(installId)}-${renderKeyHash(installId, key)}.json`);
}
function cachedRender(installId, key) {
  try {
    const file = renderCacheFile(installId, key);
    if (Date.now() - fs.statSync(file).mtimeMs > RENDER_CACHE_MS) return null;
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch { return null; }
}
function rememberRender(installId, key, answer) {
  try {
    fs.mkdirSync(renderCacheDir(), { recursive: true });
    fs.writeFileSync(renderCacheFile(installId, key), JSON.stringify(answer));
    // Старше 3 часов — удалить; всё вместе больше 1,5 ГБ — сначала самые старые.
    const files = fs.readdirSync(renderCacheDir()).map((name) => {
      const file = path.join(renderCacheDir(), name);
      try { const st = fs.statSync(file); return { file, at: st.mtimeMs, size: st.size }; } catch { return null; }
    }).filter(Boolean).sort((a, b) => a.at - b.at);
    let total = files.reduce((t, f) => t + f.size, 0);
    for (const f of files) {
      if (Date.now() - f.at <= RENDER_CACHE_MS && total <= RENDER_CACHE_MAX_BYTES) break;
      try { fs.rmSync(f.file); total -= f.size; } catch { /* уже нет */ }
    }
  } catch { /* кэш не должен ломать ответ */ }
}
/** Рендер с ключом задачи: готовый — из кэша, рисуется — ждём его, иначе рисуем и запоминаем. */
async function keyedRender(installId, key, draw) {
  if (typeof key !== 'string' || !key || key.length > 300) return draw();
  const hit = cachedRender(installId, key);
  if (hit) return { ...hit, cached: true };
  const id = `${installId}\n${key}`;
  if (renderInflight.has(id)) return { ...(await renderInflight.get(id)), cached: true };
  const started = Date.now();
  const job = (async () => {
    const answer = await draw();
    // Пока рисовалась попытка, за этот рендер вернули кредиты: она уже ни к чему не относится — и её плата тоже возвращается.
    if (forgottenRenders.get(id) >= started) {
      billing.forgiveRender(installId, key);
      throw new ApiError(409, 'Кредиты за этот рендер уже вернулись. Сделайте новый рендер.');
    }
    rememberRender(installId, key, answer);
    return answer;
  })();
  renderInflight.set(id, job);
  try { return await job; } finally { renderInflight.delete(id); }
}
/** Все попытки одного рендера по ключу любой из них: «…:a1»–«…:a3» и перерисовка по просьбе «…:r1:a1»–«…:a3». */
function attemptKeys(key) {
  const base = /^(.+?)(?::r1)?:a[123]$/.exec(key)?.[1];
  return base ? ['', ':r1'].flatMap((redraw) => ['a1', 'a2', 'a3'].map((n) => `${base}${redraw}:${n}`)) : [key];
}
/** Когда за рендер вернули кредиты (по ключам его попыток). */
const forgottenRenders = new Map();
/** Кредиты за рендер вернулись — готовых картинок по его ключам больше нет: повтор рисуется и оплачивается заново. */
function forgetRender(installId, key) {
  for (const one of new Set([key, ...attemptKeys(key)])) {
    try { fs.rmSync(renderCacheFile(installId, one), { force: true }); } catch { /* уже нет */ }
    paidAnswers.delete(`${installId}\nimageEdit\n${one}`);
    if (renderInflight.has(`${installId}\n${one}`)) forgottenRenders.set(`${installId}\n${one}`, Date.now());
  }
  if (forgottenRenders.size > 10_000) forgottenRenders.clear();
}
/** «Удалить данные» (erase.js): готовые кадры и ответы этой установки, которые ждут повтора. */
function forgetAnswers(installId) {
  const mine = `${installId}\n`, owner = `${renderOwner(installId)}-`;
  for (const name of namesIn(renderCacheDir())) if (name.startsWith(owner)) fs.rmSync(path.join(renderCacheDir(), name), { force: true });
  for (const id of renderInflight.keys()) if (id.startsWith(mine)) forgottenRenders.set(id, Date.now());
  for (const answers of [paidAnswers, assistantFollowUps]) for (const key of answers.keys()) if (key.startsWith(mine)) answers.delete(key);
  for (const days of [redrawDays, userRedrawDays]) days.delete(installId);
}

/** Ответ рендера с чеком: из кэша — 0 списано; остаток кредитов после запроса (если оплата включена). */
function renderReceipt(installId, answer) {
  const out = { ...answer };
  if (out.cached) out.chargedCredits = 0;
  const balance = billing.balanceOf(installId);
  if (balance !== null) out.balance = balance;
  return out;
}

/** Знаков в переписке и фото — для оценки токенов запроса. */
function textSize(system, messages, extraChars = 0) {
  let chars = String(system || '').length + extraChars, images = 0;
  for (const m of messages || []) { chars += String(m.text || '').length; if (m.image) images += 1; }
  return { chars, images };
}
/** Какая модель ответит (выбранная в приложении, если её можно, иначе первая из настроенных) и её цена за токен. */
function answering(model, { helper = false } = {}) {
  const id = helper ? config.openrouter.helperModels[0] : modelOrder(model)[0];
  return { model: id, price: modelPrice(id) };
}

// Daily limits + credits (when billing is on): credits are taken before the AI runs; when it fails they come back
// minus what the AI already spent. Returns billing.chargeCall: {credits, free, budgetUsd, extraCredits}.
// `ref` — ссылка на результат для «Истории кредитов» (ключ задачи приложения, номер задания).
// `live` — ответ отдаётся в этом же запросе: прерванное перезапуском сервера списание вернётся при запуске.
function consume(kind, installId, ip, units, billingKind, attested = false, ref = undefined, { live = false, feature, maxCredits } = {}) {
  const bk = billingKind ?? kind;
  const paid = billing.chargeCall(installId, bk, units, ip, { attested, ref, live, feature, maxCredits });
  // Оплачено кредитами или пакетом — без дневных лимитов (сколько хочет, столько и делает; каждый вызов не дороже
  // своей цены). Дневные лимиты — только на бесплатное: квота дня, бесплатные функции, оплата выключена.
  const free = !(paid.credits > 0 || paid.pack);
  try {
    if (free) limitConsume(kind, installId, ip); else limitConsumePaid(installId);
    // Тестовые покупки App Store: бюджет вызова — в резерв до его конца (402, если лимит не позволяет).
    billing.hold(installId, bk, paid);
  } catch (error) {
    billing.refund(installId, bk, paid.credits, { costUsd: 0, op: paid.op });
    throw error;
  }
  return paid;
}
// `which` — {op, ref} операции из consume: возвращается именно она.
function refund(kind, installId, ip, amount, costUsd = 0, billingKind, which = {}) {
  // Дневной лимит считается только у бесплатных вызовов — и возвращается только им.
  if (!(amount > 0)) limitRefund(kind, installId, ip);
  return billing.refund(installId, billingKind ?? kind, amount, { costUsd, op: which.op, ref: which.ref });
}
/**
 * Платный вызов ИИ: списание до вызова; расход ограничен бюджетом вызова; ответ вышел дороже цены — доплата из запаса на балансе (не больше разрешённого); сбой — возврат за вычетом
 * уже потраченного.
 */
// Повтор платного запроса с тем же ключом (приложение переспросило после обрыва связи или таймаута): тот же ответ
// без второго списания; идёт — ждём его. Хранится 30 минут, не больше 1000 ответов и ANSWERS_MAX_MB памяти (картинка — это
// мегабайты; готовые рендеры по рецепту ещё три часа лежат на диске, см. rememberRender).
const PAID_KEEP_MS = billing.REPEAT_MS;
const PAID_KEEP_BYTES = () => Number(process.env.ANSWERS_MAX_MB || 192) * 1024 * 1024;
/** Запуск сервера: ответы, отданные раньше, в памяти не сохранились (billing.claimRepeat). */
const STARTED_AT = Date.now();
/** Вторые круги помощника без оплаты (она выключена), уже выданные (ключ первого круга) — по одному на фразу. */
const assistantFollowUps = new Set();
const paidAnswers = new Map();
/** Сколько памяти держит ответ: заметна только картинка. */
const weight = (answer) => 2_000 + (typeof answer?.image === 'string' ? answer.image.length : 0);
const HEAVY = 100_000;
/**
 * Лишнее — прочь: сначала давнее. Идущие не трогаем. Не хватает места — уходят картинки, они его и занимают: дизайн, план или
 * разбор фото весит немного, а без него повтор после обрыва связи списал бы кредиты второй раз.
 */
function trimPaid(now = Date.now()) {
  let bytes = 0;
  for (const { bytes: own = 0 } of paidAnswers.values()) bytes += own;
  for (const [key, entry] of paidAnswers) {
    if (entry.pending) continue;
    const old = now - entry.at >= PAID_KEEP_MS || paidAnswers.size > 1000;
    if (!old && bytes <= PAID_KEEP_BYTES()) break;
    if (!old && !(entry.bytes > HEAVY)) continue;
    paidAnswers.delete(key);
    bytes -= entry.bytes || 0;
  }
}
setInterval(trimPaid, 5 * 60_000).unref();
/** Ответ этого ключа ещё в памяти (или готовится): повтор отдаёт его же и второй раз ничего не списывает. */
const keptAnswer = (id) => {
  const kept = paidAnswers.get(id);
  return kept && (kept.pending || Date.now() - kept.at < PAID_KEEP_MS) ? kept.promise : null;
};
async function paidCall(call, fn) {
  const { installId, ref } = call;
  if (typeof ref !== 'string' || !ref || ref.length > 300) return paidCallOnce(call, fn);
  const id = `${installId}\n${call.billingKind ?? call.kind}\n${ref}`;
  const kept = keptAnswer(id);
  if (kept) return kept;
  return keepAnswer(id, paidCallOnce(call, fn));
}
/** Запомнить ответ по ключу на PAID_KEEP_MS; не получилось — забыть: повтор с тем же ключом снова пробует. */
async function keepAnswer(id, promise) {
  const entry = { promise, pending: true, at: Date.now() };
  paidAnswers.set(id, entry);
  try {
    const result = await promise;
    Object.assign(entry, { pending: false, at: Date.now(), bytes: weight(result) });
    trimPaid();
    return result;
  } catch (error) {
    paidAnswers.delete(id); // не получилось — повтор с тем же ключом снова пробует (и снова платит только при успехе)
    throw error;
  }
}
async function paidCallOnce({ kind, billingKind, installId, ip, units, attested, ref, receipt, feature, maxCredits, voice }, fn) {
  const bk = billingKind ?? kind;
  const again = billing.claimRepeat(installId, bk, ref, STARTED_AT);
  if (again) return repeatCall({ bk, installId, units, ref, receipt, voice }, again, fn);
  const paid = consume(kind, installId, ip, units, bk, attested, ref, { live: true, feature, maxCredits });
  const track = {};
  // Человек никогда не платит больше показанной цены: доплата по факту — только до потолка, показанного на экране
  // («не больше M», units.cap); без потолка — ничего сверх списанного. Перерасход ИИ — за счёт сервера, он пишется
  // в журнал расходов (overspend). Согласие человека (maxCredits) держит и доплату.
  const agreed = maxCredits === undefined || maxCredits === null ? Infinity : Math.max(0, Number(maxCredits) || 0);
  const extraCredits = Number.isFinite(units?.cap) ? Math.min(paid.extraCredits, Math.max(0, Math.min(units.cap, agreed) - paid.credits)) : 0;
  // «Не получится — кредиты вернутся»: ответ пустой, оборванный или не по форме — возвращается всё, расход ИИ за счёт сервера.
  // Сбой, оплаченный пакетом (или бесплатный), — так же.
  let whole = false;
  const onServer = (ok) => {
    if (!ok && paid.credits > 0 && track.usd > 0) whole = billing.takeFailure(installId);
    return paid.free || (!ok && (whole || !(paid.credits > 0)));
  };
  try {
    const result = await metered(bk, paid.credits, fn, { budgetUsd: paid.budgetUsd, installId, free: onServer, track, units, op: paid.op, ref, paidBy: paidByOf(paid) });
    // Дробь кредита, уже переплаченная раньше (acc.carry), засчитывается в эту операцию — её тоже учитываем.
    const carryBefore = billing.carryOf(installId);
    billing.settle(installId, bk, units, track.usd, extraCredits, { ...paid, unmetered: track.unmetered });
    const charged = billing.chargedFor(installId, paid.op) ?? paid.credits;
    const fair = billing.enabled() && !paid.free && !paid.pack && track.usd > 0 ? pricing.exactCreditsForUsd(bk, track.usd) : 0;
    const uncovered = Math.round((fair - carryBefore - charged) * 100) / 100;
    // Строка учёта, не расход: сам расход уже в строке вызова (поле usd здесь — справочно, отчёт её не суммирует).
    if (uncovered > 0.01) recordCost({ kind: 'overspend', billingKind: bk, op: paid.op, who: costOwner(installId), callUsd: Number(track.usd.toFixed(5)), charged, fair: Math.round(fair * 100) / 100, uncovered });
    // Чек вызова: сколько фактически списано (после сверки по факту), пакетом ли, номер операции.
    if (receipt) Object.assign(receipt, { op: paid.op, usd: track.usd, pack: Boolean(paid.pack), charged: billing.chargedFor(installId, paid.op) ?? paid.credits });
    // Голос ответа входит в вопрос: его фразы ни в вопросы дня, ни в кредиты не идут. `voice` — есть ли что озвучивать.
    if (voice?.(result) && billing.enabled()) answerVoice.open(installId, { paid: Boolean(paid.credits > 0 || paid.pack) });
    return result;
  } catch (error) {
    if (whole) error.costUsd = 0;
    const back = refund(kind, installId, ip, paid.credits, error?.costUsd || 0, bk, paid);
    markRefunded(error, paid);
    if (paid.credits > 0) Object.assign(error, { refundedCredits: back, paidCredits: paid.credits });
    throw error;
  }
}
/** Оплаченный ответ не пережил перезапуск сервера: выполнить ещё раз без списания, расход — за счёт сервера. */
async function repeatCall({ bk, installId, units, ref, receipt, voice }, { budgetUsd, undo }, fn) {
  const held = billing.holdFree(installId, bk, budgetUsd);
  try {
    const result = await metered(bk, 0, fn, { budgetUsd, installId, free: true, units, ref, paidBy: 'repeat' });
    if (receipt) Object.assign(receipt, { charged: 0 });
    if (voice?.(result) && billing.enabled()) answerVoice.open(installId);
    return result;
  } catch (error) {
    undo();
    throw error;
  } finally {
    if (held) billing.release(installId, { op: held });
  }
}
/**
 * Второй круг помощника за счёт первого: null — права нет (первый круг не отвечен, прошло 30 минут, уже был), тогда это
 * обычный вопрос. С оплатой право помнит billing (переживает перезапуск), без неё — память сервера.
 */
async function followUp(installId, parentKey, key, fn) {
  if (typeof parentKey !== 'string' || !parentKey || parentKey.length > 300) return null;
  const id = key ? `${installId}\nassistant\n${key}` : null;
  const kept = id ? keptAnswer(id) : null;
  if (kept) return kept;
  let undo = () => {};
  if (billing.enabled()) {
    const claim = billing.claimFollowUp(installId, parentKey);
    if (!claim) return null;
    undo = claim.undo;
  } else {
    const parent = `${installId}\nassistant\n${parentKey}`;
    if (!paidAnswers.has(parent) || paidAnswers.get(parent).pending || assistantFollowUps.has(parent)) return null;
    assistantFollowUps.add(parent);
    if (assistantFollowUps.size > 2000) assistantFollowUps.delete(assistantFollowUps.values().next().value);
    undo = () => assistantFollowUps.delete(parent);
  }
  const answer = metered('assistant', 0, fn, { installId, free: true, op: 'follow-up', ref: parentKey, paidBy: 'free' })
    .catch((error) => { undo(); throw error; });
  return id ? keepAnswer(id, answer) : answer;
}
/**
 * Второй заход за пустым дизайном (`parentKey` — ключ оплаченного первого, billing.claimRedo): без списания, повтор тем же
 * ключом — тот же ответ. null — права нет: дальше это обычный платный запрос, и без согласия на цену он не спишет.
 * `look` — вторая проверка снимка.
 */
async function redo(installId, kind, parentKey, key, units, fn, { look = false } = {}) {
  if (typeof parentKey !== 'string' || !parentKey || parentKey.length > 300) return null;
  const id = typeof key === 'string' && key && key.length <= 300 ? `${installId}\n${kind}\n${key}` : null;
  const kept = id ? keptAnswer(id) : null;
  if (kept) return kept;
  const claim = billing.claimRedo(installId, kind, parentKey, { look });
  if (!claim) return null;
  const held = billing.holdFree(installId, kind, claim.budgetUsd);
  const answer = metered(kind, 0, fn, { budgetUsd: claim.budgetUsd, installId, free: true, units, ref: parentKey, paidBy: 'redraw' })
    .catch((error) => { claim.undo(); throw error; })
    .finally(() => { if (held) billing.release(installId, { op: held }); });
  return id ? keepAnswer(id, answer) : answer;
}
/** Сколько вопросов осталось и сколько стоит следующий — вместе с ответом (с оплатой): приложению не нужен второй запрос. */
const questionsLeft = (installId, attested) => (billing.enabled() ? { question: billing.question(installId, { attested }) } : {});
/** Человеку ушёл общий текст — подробность (провайдер, код) остаётся в журнале сервера. */
function logHidden(error) {
  if (error instanceof ApiError && publicMessage(error) !== error.message) console.warn('[error]', error.status, error.message);
}
/** ИИ ничего не успел потратить — кредиты (или единица пакета) вернулись целиком: человеку так и пишем. */
function markRefunded(error, paid) {
  if (error && typeof error === 'object' && !(error.costUsd > 0) && (paid?.credits > 0 || paid?.pack)) error.refunded = true;
}
/** Цена сметы по оценке позиций: кредиты «около N», потолок «не больше M», листы с объёмами — для пакета и истории. */
function smetaUnits(q) {
  return { v2: true, credits: q.credits, cap: q.max, pages: q.usefulPages, sheets: q.sheets, positions: q.positions, ...(Number.isFinite(q.usd) ? { estUsd: q.usd } : {}) };
}
/** Оценка сметы для экрана подтверждения: покроет ли её пакет (и сколько кредитов сверх него). */
function smetaView(view, installId) {
  if (view?.status !== 'quoted' || !view.quote) return view;
  const pack = billing.packQuote(installId, 'smeta', smetaUnits(view.quote));
  return pack ? { ...view, quote: { ...view.quote, pack } } : view;
}
/**
 * Отдать файл потоком. Ошибка чтения (файл удалила уборка между проверкой и открытием, диск) больше не роняет весь
 * сервер: ответ обрывается, в журнале — причина. Раньше необработанное 'error' у потока завершало процесс
 * со всеми идущими сметами.
 */
function streamFile(res, filePath, options = {}, transform = null) {
  const steps = [fs.createReadStream(filePath, options), ...(transform ? [transform] : []), res];
  pipeline(...steps, (error) => {
    if (!error || error.code === 'ERR_STREAM_PREMATURE_CLOSE') return;
    console.warn('[file]', path.basename(filePath), error.code || error.message);
    if (!res.headersSent) { try { res.writeHead(404, { 'Content-Type': 'application/json; charset=utf-8' }); res.end('{"error":"Файл больше недоступен."}'); } catch { /* уже закрыт */ } }
    else res.destroy();
  });
}
/** Готовый файл; для видео — с поддержкой Range (плееры запрашивают по частям). */
function sendFile(req, res, file, more = {}) {
  const range = /^bytes=(\d*)-(\d*)$/.exec(String(req.headers.range || ''));
  const headers = { 'Content-Type': file.type, 'Accept-Ranges': 'bytes', 'Cache-Control': 'no-store', ...more };
  if (range && (range[1] || range[2])) {
    let start = range[1] ? Number(range[1]) : Math.max(0, file.size - Number(range[2]));
    let end = range[1] && range[2] ? Math.min(Number(range[2]), file.size - 1) : file.size - 1;
    if (start >= file.size || start > end) { res.writeHead(416, { 'Content-Range': `bytes */${file.size}` }); res.end(); return; }
    res.writeHead(206, { ...headers, 'Content-Range': `bytes ${start}-${end}/${file.size}`, 'Content-Length': end - start + 1 });
    streamFile(res, file.path, { start, end });
    return;
  }
  res.writeHead(200, { ...headers, 'Content-Length': file.size });
  streamFile(res, file.path);
}
/**
 * Заголовки озвучки: кто озвучил, чей голос (метка — по ней приложение держит свой кэш) и откуда звук (X-TTS-Cache):
 * hit — готовый, miss — новый, live — новый по мере готовности, once — не ровный или не целый: не хранить. X-TTS-End — чем
 * кончается целая фраза mp3 (tts.js, END): в потоке без этой метки в конце звук оборван, хранить его нельзя.
 */
function speechHeaders(speech, cache) {
  // X-TTS-Fallback — для старых сборок: запасного голоса больше нет, всегда 0.
  return { 'Content-Type': speech.type, 'Cache-Control': 'no-store', 'X-TTS-Provider': speech.provider, 'X-TTS-Cache': speech.exact === false ? 'once' : cache, 'X-TTS-Voice': tts.voiceTag(speech.voice), 'X-TTS-Fallback': '0',
    ...(speech.type === 'audio/mpeg' ? { 'X-TTS-End': 'TAG' } : {}) };
}
/** Готовый звук озвучки целиком. */
function sendAudio(res, speech) {
  res.writeHead(200, { ...speechHeaders(speech, !tts.complete(speech) ? 'once' : speech.cached ? 'hit' : 'miss'), 'Content-Length': speech.audio.length });
  res.end(speech.audio);
}
/** Телефон забрал отправленное — или связь пропала: не читает 20 с — рвём, а не держим запрос, пока это заметит сеть. */
function readyForMore(res) {
  return new Promise((resolve) => {
    const stalled = setTimeout(() => res.destroy(), 20_000);
    const go = () => { clearTimeout(stalled); res.off('drain', go); res.off('close', go); resolve(); };
    res.on('drain', go);
    res.on('close', go);
  });
}
/**
 * Звук по мере готовности (первый уже есть). Человек перебил Нику или закрыл приложение — фраза доделывается и ложится в
 * кэш. Источник оборвался — рвём и свой ответ: оборванный звук приложение не примет за целый (`res.end()` выглядел бы так).
 */
async function streamAudio(res, speech) {
  res.writeHead(200, { ...speechHeaders(speech, 'live'), 'X-Accel-Buffering': 'no' });
  try {
    for await (const chunk of speech.live) {
      if (res.destroyed) break;
      if (!res.write(chunk)) await readyForMore(res);
    }
    await speech.whole;
    res.end();
  } catch (error) { res.destroy(); throw error; }
}
function html(res, page, status = 200, headers = {}) {
  res.writeHead(status, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', ...PAGE_HEADERS, ...headers });
  res.end(page);
}
/** Страницы открываются только сами по себе: не в чужой рамке, тип не угадывается, адрес с ключом другим сайтам не уходит. */
const PAGE_HEADERS = { 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'same-origin', 'Content-Security-Policy': "frame-ancestors 'none'; base-uri 'none'; object-src 'none'" };

/** Страница «Не получилось» с понятным текстом; подробности неожиданной ошибки — только в журнал. */
function failedPage(req, res, error, lang) {
  const known = error instanceof ApiError;
  if (!known) console.error(error);
  return html(res, tenders.errorPage(lang, error, { form: req.method === 'POST' }), known ? error.status : 500);
}

/** Значение cookie из запроса. */
function cookieOf(req, name) {
  for (const part of String(req.headers.cookie || '').split(';')) {
    const at = part.indexOf('=');
    if (at > 0 && part.slice(0, at).trim() === name) return part.slice(at + 1).trim();
  }
  return null;
}

/**
 * Запрос цен в браузере мастера: форма, отправка, правка своего предложения (ключ — в cookie этой страницы и в личной
 * ссылке ?k=…), код на номер (`code`). Отправка не прошла — та же форма с введённым и подсказкой, что поправить.
 */
async function tenderPage(req, res, url, id, code) {
  const cookie = cookieOf(req, 'bid');
  const remember = (key) => `bid=${key}; Path=/t/${id}; Max-Age=31536000; HttpOnly; SameSite=Lax${/^https:/i.test(process.env.PUBLIC_URL || '') ? '; Secure' : ''}`;
  const { lang, headers } = pageLanguage(req, url, tenders.languageOf(id));
  let form = null;
  try {
    if (req.method === 'GET') {
      if (!url.searchParams.has('k')) return html(res, tenders.page(id, { lang, key: url.searchParams.has('new') ? null : cookie }), 200, headers);
      // Ключ — в браузер, из адреса — прочь: адрес страницы копируют и пересылают.
      const key = tenders.knownKey(id, url.searchParams.get('k'));
      res.writeHead(303, { Location: `/t/${id}`, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', ...(key ? { 'Set-Cookie': remember(key) } : {}) });
      return res.end();
    }
    const fields = await readForm(req);
    if (code) return html(res, tenders.codePage(id, await tenders.requestConfirm(id, fields, clientIP(req), { cookie }), lang));
    if (fields.get('remove') === '1') return html(res, tenders.withdraw(id, fields, { cookie, lang }));
    form = fields;
    const result = await tenders.bid(id, form, clientIP(req), { cookie });
    if (result.verify?.asked) support.notice('📋 Заявка в каталог мастеров. Позвонить и подтвердить: /support/admin/catalog');
    return html(res, tenders.thanks(id, result, lang), 200, { 'Set-Cookie': remember(result.key) });
  } catch (error) {
    if (error?.code === 'closed') return html(res, tenders.closedPage(lang), error.status, headers);
    if (!(error instanceof ApiError) || !form || error.status === 404) return failedPage(req, res, error, lang);
    return html(res, tenders.page(id, { lang, key: form.get('key') || cookie, form, error }), error.status);
  }
}

/** Ссылка не открывается: закрыл хозяин или вышел срок — понятная страница вместо «Не найдено». */
function closedLink(req, res, letter, id) {
  const closed = links.isClosed(letter, id);
  return html(res, closedPage(req, closed), closed ? 410 : 404);
}

function clientIP(req) {
  return guard.clientIP(req);
}

/** Ответ запросу без подтверждённой подлинности там, где она обязательна: приложение проверяет её заново и повторяет. */
const NOT_GENUINE = { error: 'Не удалось проверить подлинность приложения. Перезапустите его, а если не поможет — обновите из App Store.', attest: true };
const accountLooks = guard.limiter({ max: 20, ms: 60_000 });
const erasures = guard.limiter({ max: 20, ms: 3_600_000 }), accountLooksFrom = guard.limiter({ max: 120, ms: 3_600_000 });

// ---------- общие предохранители: до разбора маршрута ----------

const DAY_MS = 86_400_000;
/** Запросы, от которых на сервере остаётся новое: с одного адреса — столько в сутки на все установки вместе. */
const CREATES = new Set(['POST /v1/support/tickets', 'POST /v1/share', 'PUT /v1/share/model', 'POST /v1/share/walk', 'POST /v1/share/vote', 'POST /v1/share/together', 'POST /v1/share/passport', 'POST /v1/share/proposal', 'POST /v1/objects', 'POST /v1/tenders', 'POST /v1/photo3d', 'POST /v1/media']);
const NEW_PER_ADDRESS = () => Number(process.env.NEW_PER_ADDRESS_PER_DAY || 300);
/** У мобильного оператора за одним адресом — сотни людей: подтверждённым приложениям предел впятеро больше. */
const perAddress = (times) => Object.fromEntries([...CREATES].map((route) => [route, guard.limiter({ max: () => NEW_PER_ADDRESS() * times, ms: DAY_MS })]));
const created = perAddress(1), createdGenuine = perAddress(5);
/** Загрузка без длины в заголовке: больше самой большой не примем ни на одном маршруте. */
const MAX_UPLOAD = 80 * 1024 * 1024;
/** Сюда приходят файлы, которые остаются на диске. */
const STORES = /^\/v1\/(?:share|objects|tenders|photo3d|media|ai\/(?:smeta|house\/scans))(?:\/|$)/;
/** Адреса с ключом владельца сервера: неверных попыток в час — столько. */
const OWNER_KEY = /^\/v1\/(?:auth\/(?:hh|avito)\/start|(?:hh|avito)\/(?:status|vacancies)|market\/(?:resumes|owner)|admin\/)/;
const wrongKeys = guard.limiter({ max: 10, ms: 3_600_000 });
/** То же для кодов общих объектов; один и тот же код (объект закрыли, а приложение ещё спрашивает) считается один раз. */
const wrongCodes = guard.limiter({ max: 30, ms: 3_600_000 }), sameCode = guard.limiter({ max: 1, ms: 3_600_000 });
/** Расчёты без установки и ключа (смета дома, навес, солнце): в минуту с одного адреса. */
const openCalls = guard.limiter({ max: 240, ms: 60_000 });
const tooOften = (when) => new ApiError(429, `Слишком много запросов подряд. Попробуйте ${when}.`, { code: 'busy', retryable: true });

function precautions(req, res, url, ip) {
  // Память под тело запроса — до конца ответа.
  req.memory = guard.bodyMemory(ip);
  res.once('close', () => req.memory.release());
  const bytes = Number(req.headers['content-length']) || 0;
  if ((bytes > 64 * 1024 || req.headers['transfer-encoding']) && STORES.test(url.pathname)) guard.needRoom(bytes || MAX_UPLOAD);
  const route = `${req.method} ${url.pathname}`;
  if (CREATES.has(route)) {
    const limit = (attest.validSession(phoneIdOf(req), req.headers['x-app-session']) ? createdGenuine : created)[route];
    if (limit.full(ip)) throw new ApiError(429, 'Из этой сети сегодня пришло слишком много новых записей. Попробуйте завтра.');
    // Считается только то, что и правда появилось: сотня пустых запросов не закроет «Поделиться» всем за тем же адресом.
    res.once('finish', () => { if (res.statusCode < 400) limit.add(ip); });
  }
  /** Неудачи этого ответа — в счёт адреса. */
  const count = (limit, statuses, once) => {
    if (limit.full(ip)) throw tooOften('через час');
    res.once('finish', () => { if (statuses.includes(res.statusCode) && (!once || sameCode.take(`${ip}|${url.pathname}`))) limit.add(ip); });
  };
  if (OWNER_KEY.test(url.pathname)) count(wrongKeys, [401, 403]);
  if (url.pathname.startsWith('/v1/objects/')) count(wrongCodes, [404], true);
}

async function handle(req, res) {
  let url;
  try { url = new URL(req.url, 'http://local'); } catch { throw new ApiError(400, 'Неверный адрес.'); }
  if (req.method === 'GET' && url.pathname === '/health') return send(res, 200, { ok: true });
  precautions(req, res, url, clientIP(req));

  if (req.method === 'GET' && url.pathname === '/v1/market/price-book') return send(res, 200, market.priceBook(url, clientIP(req)));
  // «Где купить»: шаблоны ссылок поиска по магазинам (правятся без обновления приложения).
  if (req.method === 'GET' && url.pathname === '/v1/market/stores') return send(res, 200, storeLinks(url));
  // «Смета дома»: geometry + the city's weekly price book, no AI per request — free and instant. The city counts as demand.
  if (req.method === 'POST' && url.pathname === '/v1/house/estimate') {
    if (!openCalls.take(clientIP(req))) throw tooOften('через минуту');
    const body = await readBody(req, 256 * 1024);
    const lat = Number.parseFloat(body?.lat), lon = Number.parseFloat(body?.lon);
    house.noteDemand(body?.city, lat, lon, clientIP(req));
    return send(res, 200, house.estimate(body, { lat, lon }));
  }
  // Какие цены возьмёт смета дома или навеса для этого города — строка до расчёта: «цены Сочи, декабрь», «ближайшего города».
  if (req.method === 'GET' && url.pathname === '/v1/house/prices') {
    const q = (name) => url.searchParams.get(name);
    return send(res, 200, house.priceSource({ city: q('city'), region: q('region'), lat: Number.parseFloat(q('lat')), lon: Number.parseFloat(q('lon')) }));
  }
  // «Смета сама следит за ценами»: нынешние цены города на материалы из сметы. Собраны раз в неделю, бесплатно.
  if (req.method === 'GET' && url.pathname === '/v1/house/prices/materials') {
    if (!openCalls.take(clientIP(req))) throw tooOften('через минуту');
    const q = (name) => url.searchParams.get(name);
    return send(res, 200, house.materialPrices({ city: q('city'), region: q('region'), lat: Number.parseFloat(q('lat')), lon: Number.parseFloat(q('lon')), codes: String(q('codes') || '').split(',') }));
  }
  // Солнечные панели по скатам дома из 3D‑обмера: PVGIS, бесплатно.
  if (req.method === 'POST' && url.pathname === '/v1/house/solar') return send(res, 200, await solar.solar(await readBody(req, 64 * 1024), clientIP(req)));
  if (req.method === 'POST' && url.pathname === '/v1/metal/estimate') {
    if (!openCalls.take(clientIP(req))) throw tooOften('через минуту');
    const body = await readBody(req, 256 * 1024);
    const lat = Number.parseFloat(body?.lat), lon = Number.parseFloat(body?.lon);
    house.noteDemand(body?.city, lat, lon, clientIP(req));
    return send(res, 200, metal.estimate(body, { lat, lon }));
  }
  if (url.pathname.startsWith('/v1/partners') || url.pathname.startsWith('/v1/admin/partners')) return handlePartners(req, res, url);
  if (req.method === 'POST' && url.pathname === '/v1/report') return send(res, 200, await reports.report(await readBody(req, 64 * 1024), clientIP(req)));
  if (url.pathname.startsWith('/v1/auth/hh/') || url.pathname.startsWith('/v1/hh/')) return handleHH(req, res, url);
  if (req.method === 'GET' && url.pathname === '/v1/market/vacancies') return handleMarketSearch(req, res, url);
  if (req.method === 'GET' && (url.pathname === '/v1/market/resumes' || url.pathname === '/v1/market/owner')) return handleResumeSearch(req, res, url);
  if (url.pathname.startsWith('/v1/auth/avito/') || url.pathname.startsWith('/v1/avito/')) return handleMarket(req, res, url, avito, 'avito', 'Avito');
  // Страницу ссылки открыл человек (шлёт сама страница): хозяин видит «открывали вчера».
  const openedPath = /^\/([swmtvpn])\/([A-Za-z0-9_-]{12})\/open$/.exec(url.pathname);
  if (req.method === 'POST' && openedPath) {
    links.opened(openedPath[1], openedPath[2], req.headers['user-agent']);
    if (openedPath[1] === 'p') proposals.noted(openedPath[2]);
    res.writeHead(204);
    return res.end();
  }
  // Payments: the page (Russia), ЮKassa and App Store notifications — no app token, every payment is checked with its provider.
  // Ссылка на 3D‑модель: страница с просмотром в браузере, файлы модели (GLB и USDZ), снимок и просмотрщик — без приложения.
  if (req.method === 'GET' && modelShares.script(url.pathname)) {
    res.writeHead(200, { 'Content-Type': 'text/javascript; charset=utf-8', 'Cache-Control': 'public, max-age=31536000, immutable', 'X-Content-Type-Options': 'nosniff' });
    return res.end(modelShares.script(url.pathname));
  }
  const modelPath = /^\/m\/([A-Za-z0-9_-]{12})(?:\.(usdz|glb|jpg))?$/.exec(url.pathname);
  if (req.method === 'GET' && modelPath) {
    if (modelPath[2]) {
      const found = modelShares.file(modelPath[1], modelPath[2]);
      if (!found) return send(res, 404, { error: 'Ссылка устарела или не найдена.' });
      const answer = modelShares.answer(found, req.headers);
      if (answer.plain) return sendFile(req, res, found, answer.headers);
      res.writeHead(answer.status, answer.headers);
      return answer.path ? streamFile(res, answer.path) : res.end();
    }
    const page = modelShares.open(modelPath[1]);
    if (!page) return closedLink(req, res, 'm', modelPath[1]);
    res.writeHead(200, page.headers);
    return res.end(page.body);
  }
  // Прогулка по рендеру для клиента: плеер в браузере без приложения и его кадры.
  const walkPath = /^\/w\/([A-Za-z0-9_-]{12})(?:\/(\d{1,2}|cover)\.jpg)?$/.exec(url.pathname);
  if (req.method === 'GET' && walkPath) {
    if (walkPath[2] !== undefined) {
      const picture = walkShares.image(walkPath[1], walkPath[2]);
      if (!picture) return send(res, 404, { error: 'Не найдено' });
      res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': picture.length, 'Cache-Control': 'private, max-age=3600' });
      return res.end(picture);
    }
    const page = walkShares.open(walkPath[1]);
    if (!page) return closedLink(req, res, 'w', walkPath[1]);
    res.writeHead(200, page.headers);
    return res.end(page.body);
  }
  // «Пусть выберет семья»: варианты лентой и сердечки, без приложения.
  const votePath = /^\/v\/([A-Za-z0-9_-]{12})(?:\/(\d)\.jpg)?$/.exec(url.pathname);
  if (req.method === 'GET' && votePath) {
    if (votePath[2] !== undefined) {
      const picture = voteShares.image(votePath[1], votePath[2]);
      if (!picture) return send(res, 404, { error: 'Не найдено' });
      res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': picture.length, 'Cache-Control': 'private, max-age=3600' });
      return res.end(picture);
    }
    const page = voteShares.open(votePath[1]);
    if (!page) return closedLink(req, res, 'v', votePath[1]);
    res.writeHead(200, page.headers);
    return res.end(page.body);
  }
  const likePath = /^\/v\/([A-Za-z0-9_-]{12})\/like$/.exec(url.pathname);
  if (req.method === 'POST' && likePath) {
    if (!openCalls.take(clientIP(req))) throw tooOften('через минуту');
    return send(res, 200, voteShares.vote(likePath[1], await readBody(req, 4096)));
  }
  // «Гуляем вместе»: приглашение открывает приложение.
  const togetherPath = /^\/g\/([A-Za-z0-9_-]{12})$/.exec(url.pathname);
  if (req.method === 'GET' && togetherPath) {
    const page = together.open(togetherPath[1]);
    if (!page) return html(res, closedPage(req, false), 404);
    res.writeHead(200, page.headers);
    return res.end(page.body);
  }
  // Предложение заказчику: комната в 3D, цена, сроки и подпись пальцем — в браузере, без приложения.
  const proposalPath = /^\/p\/([A-Za-z0-9_-]{12})(?:\/(room\.jpg|sign\.png|copy\.pdf|look|sign))?$/.exec(url.pathname);
  if (proposalPath) {
    const [, id, name] = proposalPath;
    if (req.method === 'POST' && name === 'look') {
      proposals.look(id, await readBody(req, 2048), clientIP(req));
      res.writeHead(204);
      return res.end();
    }
    if (req.method === 'POST' && name === 'sign') return send(res, 200, proposals.sign(id, await readBody(req, 260_000), clientIP(req)));
    if (req.method === 'GET' && name) {
      const found = proposals.file(id, name);
      if (!found) return send(res, 404, { error: 'Не найдено' });
      res.writeHead(200, { 'Content-Type': found.type, 'Content-Length': found.body.length, 'Cache-Control': 'private, no-cache', 'X-Content-Type-Options': 'nosniff' });
      return res.end(found.body);
    }
    if (req.method === 'GET') {
      const { lang, headers } = pageLanguage(req, url, proposals.language(id));
      const page = proposals.open(id, lang);
      if (!page) return closedLink(req, res, 'p', id);
      res.writeHead(200, { ...page.headers, ...headers });
      return res.end(page.body);
    }
  }
  // Сводка объекта для подрядчика: открывается в браузере без приложения.
  const sharePath = /^\/s\/([A-Za-z0-9_-]{12})(?:\/([0-3])\.jpg)?$/.exec(url.pathname);
  if (req.method === 'GET' && sharePath) {
    if (sharePath[2] !== undefined) {
      const picture = shares.image(sharePath[1], sharePath[2]);
      if (!picture) return send(res, 404, { error: 'Не найдено' });
      res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': picture.length, 'Cache-Control': 'private, max-age=3600' });
      return res.end(picture);
    }
    const { lang, headers } = pageLanguage(req, url, shares.languageOf(sharePath[1]));
    const page = shares.page(sharePath[1], lang);
    return page ? html(res, page, 200, headers) : closedLink(req, res, 's', sharePath[1]);
  }
  // «Наклейка на щиток»: что внутри стен и чем отделано — мастер наводит телефон на код.
  const passportPath = /^\/n\/([A-Za-z0-9_-]{12})(?:\/([0-9a-f-]{8,40})\.jpg)?$/.exec(url.pathname);
  if (req.method === 'GET' && passportPath) {
    if (passportPath[2]) {
      const picture = passport.image(passportPath[1], passportPath[2]);
      if (!picture) return send(res, 404, { error: 'Не найдено' });
      res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': picture.length, 'Cache-Control': 'private, max-age=3600' });
      return res.end(picture);
    }
    const { lang, headers } = pageLanguage(req, url, passport.languageOf(passportPath[1]));
    const page = passport.page(passportPath[1], lang);
    return page ? html(res, page, 200, headers) : closedLink(req, res, 'n', passportPath[1]);
  }
  // «Ссылка мастеру»: его работы и замечания, фото, «Готово» — в браузере телефона, без приложения.
  if (await crew.route(req, res, url, { ip: clientIP(req), readBody, readRaw })) return;
  // Тендер по точной смете: страница для подрядчика и его предложение (браузер, без приложения), рейтинг по замерам.
  const tenderImage = /^\/t\/([A-Za-z0-9_-]{12})\/p\/(\d)$/.exec(url.pathname);
  if (tenderImage && req.method === 'GET') {
    let picture;
    try { picture = tenders.picture(tenderImage[1], Number(tenderImage[2])); } catch (error) { return failedPage(req, res, error, pageLanguage(req, url, tenders.languageOf(tenderImage[1])).lang); }
    // `no-cache`: запрос закрыли — картинка не остаётся жить в чужом кэше.
    res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': picture.length, 'Cache-Control': 'private, no-cache', 'X-Robots-Tag': 'noindex, nofollow, noarchive', ...PAGE_HEADERS });
    return res.end(picture);
  }
  const tenderPath = /^\/t\/([A-Za-z0-9_-]{12})(\/code)?$/.exec(url.pathname);
  if (tenderPath && (req.method === 'POST' || (req.method === 'GET' && !tenderPath[2]))) return tenderPage(req, res, url, tenderPath[1], Boolean(tenderPath[2]));
  // Код из SMS для каталога «Проверено замерами» (запись или удаление) и запрос кода на удаление со страницы рейтинга.
  if (req.method === 'POST' && url.pathname === '/verify') {
    const { lang } = pageLanguage(req, url);
    try { return html(res, tenders.confirmedPage(tenders.confirmListing(await readForm(req)), lang)); } catch (error) { return failedPage(req, res, error, lang); }
  }
  const unlistPath = /^\/c\/([A-Za-z0-9_-]{12})\/unlist$/.exec(url.pathname);
  if (req.method === 'POST' && unlistPath) {
    const { lang } = pageLanguage(req, url);
    try {
      const verify = await tenders.requestUnlist(unlistPath[1], await readForm(req), clientIP(req));
      if (verify.asked) support.notice('📋 Мастер просит убрать его из каталога: /support/admin/catalog');
      return html(res, tenders.unlistPage(unlistPath[1], verify, lang));
    } catch (error) { return failedPage(req, res, error, lang); }
  }
  const jobPhoto = /^\/c\/([A-Za-z0-9_-]{12})\/w\/([A-Za-z0-9_-]{12}-(?:before|after)\.jpg)$/.exec(url.pathname);
  if (jobPhoto && (req.method === 'GET' || req.method === 'HEAD')) {
    const data = tenders.workPhoto(jobPhoto[1], jobPhoto[2]);
    if (!data) return send(res, 404, { error: 'Не найдено' });
    res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': data.length, 'Cache-Control': 'public, max-age=3600', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex, noarchive' });
    return res.end(data);
  }
  const contractorPath = /^\/c\/([A-Za-z0-9_-]{12})$/.exec(url.pathname);
  if (req.method === 'GET' && contractorPath) {
    const { lang, headers } = pageLanguage(req, url);
    try { return html(res, tenders.contractorPage(contractorPath[1], lang), 200, headers); } catch (error) { return failedPage(req, res, error, lang); }
  }
  // Публичные страницы для App Store: политика конфиденциальности и поддержка (форма → менеджеру в Telegram).
  if (req.method === 'GET' && (url.pathname === '/privacy' || url.pathname === '/privacy/')) return html(res, pages.privacy(pages.language(req, url)));
  if (url.pathname === '/support/admin' || url.pathname.startsWith('/support/admin/')) {
    const form = req.method === 'POST' ? await readForm(req, 16 * 1024) : null;
    const answer = await support.admin(req, url.pathname, clientIP(req), form);
    res.writeHead(answer.status, answer.headers);
    return res.end(answer.body);
  }
  if (url.pathname === '/support' || url.pathname === '/support/') {
    const lang = pages.language(req, url);
    if (req.method === 'GET') return html(res, pages.support(lang));
    if (req.method === 'POST') {
      const values = Object.fromEntries(await readForm(req, 16 * 1024));
      if (values.website) return html(res, pages.supportThanks(lang));
      try {
        return html(res, pages.supportThanks(lang, await support.fromSite({ ...values, language: lang }, clientIP(req))));
      } catch (error) {
        if (!(error instanceof ApiError)) console.error(error);
        return html(res, pages.support(lang, { error: error.code || 'failed', wrong: error.field, values }), error.status || 500);
      }
    }
  }
  if (req.method === 'GET' && url.pathname === '/pay') return html(res, payPage(url.searchParams.get('product')));
  // Вернулись из банка: чем кончился этот платёж (метка — в адресе возврата).
  if (req.method === 'GET' && url.pathname === '/pay/done') return html(res, donePage(await payments.stateOf(url.searchParams.get('p'))));
  if (req.method === 'GET' && url.pathname === '/v1/pay/state') return send(res, 200, { state: (await payments.stateOf(url.searchParams.get('p'))).state });
  if (req.method === 'POST' && url.pathname === '/v1/pay/yookassa/create') return send(res, 200, await payments.createYookassa(await readBody(req, 64 * 1024), clientIP(req)));
  if (req.method === 'POST' && url.pathname === '/v1/pay/yookassa/webhook') return send(res, 200, await payments.yookassaWebhook(await readBody(req, 256 * 1024), clientIP(req)));
  if (req.method === 'POST' && url.pathname === '/v1/pay/apple/notify') return send(res, 200, payments.appleNotification(await readBody(req, 512 * 1024)));
  if (!url.pathname.startsWith('/v1/ai/') && !url.pathname.startsWith('/v1/billing/') && url.pathname !== '/v1/login' && !url.pathname.startsWith('/v1/login/') && !url.pathname.startsWith('/v1/support/') && url.pathname !== '/v1/share' && !url.pathname.startsWith('/v1/share/') && url.pathname !== '/v1/crew' && !url.pathname.startsWith('/v1/crew/') && !url.pathname.startsWith('/v1/objects') && !url.pathname.startsWith('/v1/tenders') && !url.pathname.startsWith('/v1/contractors') && !url.pathname.startsWith('/v1/photo3d') && !url.pathname.startsWith('/v1/media') && url.pathname !== '/v1/consent' && !url.pathname.startsWith('/v1/account/') && url.pathname !== '/v1/news') return send(res, 404, { error: 'Не найдено' });
  if (config.appToken && !validToken(req.headers['x-app-token'])) return send(res, 401, { error: 'Нет доступа.' });
  const installId = installIdOf(req);
  if (!INSTALL_ID.test(installId)) return send(res, 400, { error: 'Обновите приложение.' });
  const ip = clientIP(req);
  // Согласие в приложении: пока только счётчик (consent.js).
  if (req.method === 'POST' && url.pathname === '/v1/consent') return send(res, 200, consent.record(installId, await readBody(req, 4 * 1024)));
  if (url.pathname === '/v1/consent') return send(res, 404, { error: 'Не найдено' });
  // Запрос подлинного приложения (сессия App Attest) — только таким установкам подарочные кредиты.
  // Подлинность — у телефона, а не у аккаунта: ключ приложения на каждом свой.
  const phone = phoneIdOf(req);
  const verified = attest.validSession(phone, req.headers['x-app-session']);
  const attested = attest.mode() === 'off' || verified;
  // Подарок разработчикам сборке TestFlight (DEV_GIFT=on): подписанная Apple AppTransaction среды Sandbox и настоящая
  // сессия App Attest, даже при ATTEST_MODE=off.
  const devGiftOptions = () => ({
    devProof: verified && billing.devGiftMode() === 'on' ? payments.testflightProof(req.headers['x-app-transaction']) : null,
  });

  // Подлинность приложения (App Attest): вызов, аттестация ключа, подтверждение подписью → сессия на 7 дней.
  if (req.method === 'POST' && url.pathname === '/v1/ai/attest/challenge') return send(res, 200, attest.challenge(phone));
  if (req.method === 'POST' && url.pathname === '/v1/ai/attest') return send(res, 200, attest.attest(phone, await readBody(req, 64 * 1024)));
  if (req.method === 'POST' && url.pathname === '/v1/ai/attest/assert') return send(res, 200, attest.assert(phone, await readBody(req, 16 * 1024)));
  // ИИ и видеокарта — только подлинному приложению (в мягком режиме пока пропускаем всех и считаем).
  // Выключенная функция отвечает сразу, до чтения тела и списаний.
  aiSwitch.guard(req.method, url.pathname);
  // Сборки старше MIN_PAID_BUILD (по умолчанию — без ограничения) платные функции ИИ не запускают: у них прежние цены
  // без учёта размера задачи. Им — «обновите приложение»; бесплатное и готовые результаты работают.
  if (aiSwitch.featureOf(req.method, url.pathname) && appBuild(req) < MIN_PAID_BUILD()) {
    throw new ApiError(426, 'Обновите приложение в App Store — эта функция работает в новой версии.', { code: 'update_required' });
  }
  if (((url.pathname.startsWith('/v1/ai/') && url.pathname !== '/v1/ai/capabilities') || url.pathname.startsWith('/v1/media') || url.pathname.startsWith('/v1/photo3d'))
    && !attest.allow(phone, req.headers['x-app-session'], { build: appBuild(req) })) {
    return send(res, 401, NOT_GENUINE);
  }
  // Вход по номеру и почте: способы, код, имя, выход (login.js).
  if (url.pathname === '/v1/login' || url.pathname.startsWith('/v1/login/')) {
    return login.route(req, res, url, { phone, installId, ip, genuine: verified, lang: languageOf(req.headers['x-app-language']) || 'ru', send, readBody });
  }
  // «Что нового» после метки прошлого ответа — для фонового обновления и уведомлений приложения.
  if (req.method === 'GET' && url.pathname === '/v1/news') return send(res, 200, news.since(installId, url.searchParams.get('since')));
  if (url.pathname === '/v1/news') return send(res, 404, { error: 'Не найдено' });
  // «Удалить данные»: что сервер хранит об этой установке и удаление всего одним запросом (erase.js).
  if (req.method === 'GET' && url.pathname === '/v1/account/data') {
    if (!accountLooks.take(installId) || !accountLooksFrom.take(ip)) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy', retryable: true });
    return send(res, 200, await erase.preview(installId));
  }
  if (req.method === 'POST' && url.pathname === '/v1/account/delete') {
    // Номер установки у приложения — всегда UUID. Другим «номером» могло бы оказаться имя поля в чужих данных.
    if (!UUID_ID.test(installId)) throw new ApiError(400, 'Обновите приложение.');
    if ((await readBody(req, 4096)).confirm !== true) throw new ApiError(400, 'Подтвердите удаление данных.');
    // Удаление не отменить: если подлинность приложения на этом iPhone уже подтверждали, запрос — только от него самого.
    if (!attested && (attest.mode() === 'strict' || attest.knows(phone))) return send(res, 401, NOT_GENUINE);
    if (!erasures.take(ip)) throw new ApiError(429, 'Слишком много запросов подряд. Попробуйте через час.', { retryable: true });
    return send(res, 200, await erase.run(installId, { memory: forgetAnswers, phone }));
  }
  if (url.pathname.startsWith('/v1/account/')) return send(res, 404, { error: 'Не найдено' });
  // Выгрузка в CAD (IFC/STEP, расчёт навеса): цена, задание, ход, файлы — server/src/cad.js. Без этого приложение
  // на «Оплатить и собрать» получало 404 «Не найдено».
  if (await cad.route(req, res, url, { installId, ip, attested, consume, refund, markRefunded, send, readBody })) return;

  // Balance, plan and purchases of this installation.
  // Подписанная Apple AppTransaction говорит, что человек — тот же (payments.appPerson): подарок новичку — один раз, подписка
  // находится на новой установке. Приложение ещё ждёт её от App Store («pending») — подарок придёт со следующим запросом.
  const buyer = () => {
    const signed = req.headers['x-app-transaction'];
    return { attested: attested && signed !== 'pending', person: attested ? payments.appPerson(signed) : null };
  };
  if (req.method === 'GET' && url.pathname === '/v1/billing/me') {
    const me = billing.me(installId, { ip, ...buyer(), ...devGiftOptions() });
    return send(res, 200, pricingV2(req) ? { ...me, pricing: pricingTable(installId, { attested }) } : me);
  }
  if (req.method === 'POST' && url.pathname === '/v1/billing/apple') {
    const { person } = buyer();
    const body = await readBody(req, 1024 * 1024);
    const synced = payments.appleSync(installId, body, { attested, person, here: body.here === true });
    // Тот же баланс, что и /v1/billing/me (с таблицей цен): приложение заменяет им свой — цены не откатываются к старым.
    const me = billing.me(installId, { ip, ...buyer(), ...devGiftOptions() });
    return send(res, 200, { ...synced, me: pricingV2(req) ? { ...me, pricing: pricingTable(installId, { attested }) } : me });
  }
  // Из приложения автосписание можно только выключить (App Store 3.1.1): включают его при оплате на сайте.
  if (req.method === 'POST' && url.pathname === '/v1/billing/autopay') {
    const body = await readBody(req, 4096);
    if (body.on !== false) throw new ApiError(403, 'Автопродление включается при оплате на сайте.');
    billing.setAutopay(installId, false);
    // Тот же ответ, что и /v1/billing/me: приложение заменяет им свой — ни цены, ни бесплатные вопросы не откатываются.
    const me = billing.me(installId, { ip, attested, ...devGiftOptions() });
    return send(res, 200, pricingV2(req) ? { ...me, pricing: pricingTable(installId, { attested }) } : me);
  }
  // «История кредитов»: на что ушли кредиты, что получено, что ещё идёт и где был возврат.
  if (req.method === 'GET' && url.pathname === '/v1/billing/history') {
    return send(res, 200, billing.operations(installId, { limit: url.searchParams.get('limit'), before: url.searchParams.get('before') || undefined }));
  }
  if (url.pathname.startsWith('/v1/billing/')) return send(res, 404, { error: 'Не найдено' });

  // Поддержка: обращения к менеджеру (ответы приходят из Telegram).
  if (req.method === 'GET' && url.pathname === '/v1/support/tickets') return send(res, 200, support.list(installId));
  if (req.method === 'POST' && url.pathname === '/v1/support/tickets') return send(res, 200, await support.create(installId, await readBody(req, 2_200_000)));
  const ticketPath = /^\/v1\/support\/tickets\/([0-9a-f-]{36})\/messages$/.exec(url.pathname);
  if (req.method === 'POST' && ticketPath) return send(res, 200, await support.reply(installId, ticketPath[1], await readBody(req, 2_200_000)));
  if (url.pathname.startsWith('/v1/support/')) return send(res, 404, { error: 'Не найдено' });
  // Ссылки помнят, о каком они объекте (X-Object-ID) — по нему они видны в «Кто видит объект» и закрываются раньше срока, — и
  // язык приложения: на нём откроется страница.
  const about = { object: req.headers['x-object-id'], lang: languageOf(req.headers['x-app-language']) };
  if (req.method === 'GET' && url.pathname === '/v1/share/links') return send(res, 200, links.list(installId, { object: url.searchParams.get('object'), code: url.searchParams.get('code') }));
  if (req.method === 'POST' && url.pathname === '/v1/share/links/close') return send(res, 200, links.close(installId, await readBody(req, 4096)));
  if (req.method === 'POST' && url.pathname === '/v1/share/links/until') return send(res, 200, links.limit(installId, await readBody(req, 4096)));
  if (req.method === 'POST' && url.pathname === '/v1/share/passport') return send(res, 200, passport.publish(installId, await readBody(req, 40_000_000), about));
  if (req.method === 'POST' && url.pathname === '/v1/share') return send(res, 200, shares.create(installId, await readBody(req, 8_000_000), about));
  // Ссылка на 3D‑модель: тело — сам USDZ (до 80 МБ), потом GLB (им модель вертится в любом браузере) и снимок JPEG.
  if (req.method === 'PUT' && url.pathname === '/v1/share/model') {
    const query = Object.fromEntries(['kind', 'size', 'draft'].map((name) => [name, url.searchParams.get(name)]));
    const made = await modelShares.create(installId, req, url.searchParams.get('title'), { ...about, ...query, lang: req.headers['x-app-language'] });
    return send(res, 200, { ...made, key: links.keyOf('model', made.id) });
  }
  const glbPath = /^\/v1\/share\/model\/([A-Za-z0-9_-]{12})\/glb$/.exec(url.pathname);
  if (req.method === 'PUT' && glbPath) return send(res, 200, await modelShares.glb(glbPath[1], req, installId));
  const posterPath = /^\/v1\/share\/model\/([A-Za-z0-9_-]{12})\/poster$/.exec(url.pathname);
  if (req.method === 'PUT' && posterPath) return send(res, 200, modelShares.poster(posterPath[1], await readRaw(req, 2 * 1024 * 1024), installId));
  if (req.method === 'POST' && url.pathname === '/v1/share/walk') return send(res, 200, walkShares.create(installId, await readBody(req, 24_000_000), about));
  if (req.method === 'POST' && url.pathname === '/v1/share/vote') return send(res, 200, voteShares.create(installId, await readBody(req, 11_000_000), about));
  const voteResult = /^\/v1\/share\/vote\/([A-Za-z0-9_-]{12})$/.exec(url.pathname);
  if (req.method === 'GET' && voteResult) return send(res, 200, voteShares.result(installId, voteResult[1]));
  if (req.method === 'POST' && url.pathname === '/v1/share/together') return send(res, 200, together.create(installId, await readBody(req, 6_000_000), ip));
  const togetherPlans = /^\/v1\/share\/together\/([A-Za-z0-9_-]{12})$/.exec(url.pathname);
  if (req.method === 'GET' && togetherPlans) {
    const found = together.plans(togetherPlans[1]);
    return found ? send(res, 200, found) : send(res, 410, { error: 'Эта прогулка уже закончилась. Попросите новую ссылку.' });
  }
  // Предложение заказчику ссылкой: отправить, узнать, что с ним, положить копию PDF с двумя подписями.
  if (req.method === 'POST' && url.pathname === '/v1/share/proposal') {
    const made = proposals.create(installId, await readBody(req, 2_600_000), about);
    return send(res, 200, { ...made, key: links.keyOf('proposal', made.id) });
  }
  if (req.method === 'GET' && url.pathname === '/v1/share/proposals') return send(res, 200, proposals.all(installId));
  const offerPath = /^\/v1\/share\/proposal\/([A-Za-z0-9_-]{12})(\/copy)?$/.exec(url.pathname);
  if (req.method === 'GET' && offerPath && !offerPath[2]) return send(res, 200, proposals.status(installId, offerPath[1]));
  if (req.method === 'PUT' && offerPath?.[2]) return send(res, 200, proposals.copy(installId, offerPath[1], await readRaw(req, 8 * 1024 * 1024)));
  if (url.pathname.startsWith('/v1/share/')) return send(res, 404, { error: 'Не найдено' });
  // Ссылка мастеру: создать, обновить, забрать ответы и фото, закрыть.
  if (url.pathname === '/v1/crew' || url.pathname.startsWith('/v1/crew/')) return crew.api(req, res, url, { installId, ip, send, readBody, readRaw });
  // Совместный доступ к объекту по коду.
  if (req.method === 'POST' && url.pathname === '/v1/objects') return send(res, 200, objectSync.share(installId, await readBody(req, 6_000_000), people.isWallet(installId) ? { max: 100 } : {}));
  const objectPath = /^\/v1\/objects\/([A-Z0-9]{8})$/.exec(url.pathname);
  if (objectPath && req.method === 'GET') return send(res, 200, objectSync.get(installId, objectPath[1], url.searchParams.get('since')));
  if (objectPath && req.method === 'PUT') return send(res, 200, objectSync.put(installId, objectPath[1], await readBody(req, 6_000_000)));
  // Кто видит объект: список людей, своё имя; хозяин — закрыть доступ одному, сменить код, закрыть всем.
  const accessPath = /^\/v1\/objects\/([A-Z0-9]{8})\/(people|name|remove|until|code|leave)$/.exec(url.pathname);
  if (accessPath && req.method === 'GET' && accessPath[2] === 'people') return send(res, 200, objectSync.people(installId, accessPath[1]));
  if (accessPath && req.method === 'POST' && accessPath[2] !== 'people') {
    const [, code, action] = accessPath;
    if (action === 'name') return send(res, 200, objectSync.rename(installId, code, await readBody(req, 4096)));
    if (action === 'remove') return send(res, 200, objectSync.remove(installId, code, await readBody(req, 4096)));
    if (action === 'until') return send(res, 200, objectSync.limit(installId, code, await readBody(req, 4096)));
    if (action === 'code') return send(res, 200, objectSync.renew(installId, code));
    return send(res, 200, objectSync.leave(installId, code));
  }
  // Аккаунт удалён в приложении: закрыть свои объекты и ссылки, выйти из чужих.
  if (req.method === 'POST' && url.pathname === '/v1/objects/leave-all') {
    const body = await readBody(req, 16_384);
    return send(res, 200, { ...objectSync.leaveAll(installId, body?.codes), links: links.closeAll(installId) });
  }
  if (url.pathname.startsWith('/v1/objects')) return send(res, 404, { error: 'Не найдено' });
  // Тендеры заказчика.
  // Создать тендер и отправить приёмку в рейтинг — только подлинному приложению (App Attest).
  if (req.method === 'POST' && /^\/v1\/tenders(?:\/[A-Za-z0-9_-]{12}\/review)?$/.test(url.pathname) && !verified && attest.mode() !== 'off') {
    return send(res, 401, NOT_GENUINE);
  }
  if (req.method === 'POST' && url.pathname === '/v1/tenders') return send(res, 200, tenders.create(installId, await readBody(req, 256 * 1024), about));
  if (req.method === 'GET' && url.pathname === '/v1/tenders') return send(res, 200, tenders.list(installId, appLanguage(req)));
  // План и фото к запросу: по одной картинке, повтор заменяет.
  const tenderPicture = /^\/v1\/tenders\/([A-Za-z0-9_-]{12})\/pictures\/(\d)$/.exec(url.pathname);
  if (tenderPicture && req.method === 'PUT') return send(res, 200, tenders.addPicture(installId, tenderPicture[1], Number(tenderPicture[2]), await readRaw(req, tenders.MAX_PICTURE_BYTES)));
  const tenderApi = /^\/v1\/tenders\/([A-Za-z0-9_-]{12})(?:\/(choose|review|close))?$/.exec(url.pathname);
  if (tenderApi && req.method === 'GET' && !tenderApi[2]) return send(res, 200, tenders.get(installId, tenderApi[1], appLanguage(req)));
  if (tenderApi && req.method === 'DELETE' && !tenderApi[2]) return send(res, 200, tenders.remove(installId, tenderApi[1]));
  if (tenderApi && req.method === 'POST' && tenderApi[2] === 'close') return send(res, 200, tenders.close(installId, tenderApi[1], appLanguage(req)));
  if (tenderApi && req.method === 'POST' && tenderApi[2] === 'choose') {
    const { bidId } = await readBody(req, 4096);
    if (bidId === undefined) throw new ApiError(400, 'Нет такого предложения.');
    return send(res, 200, tenders.choose(installId, tenderApi[1], String(bidId ?? ''), appLanguage(req)));
  }
  if (tenderApi && req.method === 'POST' && tenderApi[2] === 'review') return send(res, 200, tenders.review(installId, tenderApi[1], await readBody(req, 16 * 1024)));
  const workPhoto = /^\/v1\/tenders\/([A-Za-z0-9_-]{12})\/work\/(before|after)$/.exec(url.pathname);
  if (workPhoto && req.method === 'PUT') return send(res, 200, tenders.addWorkPhoto(installId, workPhoto[1], workPhoto[2], await readRaw(req, 1_500_000)));
  if (url.pathname.startsWith('/v1/tenders')) return send(res, 404, { error: 'Не найдено' });
  // Каталог «Проверено замерами»: подрядчики города, которые сами согласились, с рейтингом по замерам приёмки.
  if (req.method === 'GET' && url.pathname === '/v1/contractors') {
    return send(res, 200, tenders.directory({ city: url.searchParams.get('city'), trade: url.searchParams.get('trade'), installId }));
  }
  if (url.pathname.startsWith('/v1/contractors')) return send(res, 404, { error: 'Не найдено' });
  // Фото‑3D скан в полном качестве: кадры → видеокарта → модель USDZ. Кредиты — при запуске, при сбое возвращаются.
  if (req.method === 'POST' && url.pathname === '/v1/photo3d') return send(res, 200, photo3d.create(installId));
  const p3 = /^\/v1\/photo3d\/([0-9a-f-]{36})(?:\/(?:images\/(\d{1,3})|(start|model)))?$/.exec(url.pathname);
  if (p3 && req.method === 'PUT' && p3[2] !== undefined) return send(res, 200, photo3d.addImage(installId, p3[1], Number(p3[2]), await readRaw(req, photo3d.MAX_IMAGE_BYTES)));
  if (p3 && req.method === 'POST' && p3[3] === 'start') {
    const body = await readBody(req, 4096);
    if (!photo3d.readyToStart(installId, p3[1])) return send(res, 200, photo3d.start(installId, p3[1], body.scaleTo));
    // Фото‑3D — по числу фото у всех сборок: время видеокарты растёт с числом фото.
    const charged = consume('photo3d', installId, ip, sized(req, 'photo3d', { images: photo3d.imagesOf(installId, p3[1]) }, {}, { always: true }), undefined, attested, p3[1]);
    const paid = charged.credits;
    try { return send(res, 200, photo3d.start(installId, p3[1], body.scaleTo, { paid, ip })); } catch (error) { refund('photo3d', installId, ip, paid, 0, undefined, charged); markRefunded(error, { credits: paid }); throw error; }
  }
  if (p3 && req.method === 'GET' && !p3[3]) return send(res, 200, photo3d.status(installId, p3[1]));
  if (p3 && req.method === 'GET' && p3[3] === 'model') {
    const file = photo3d.modelFile(installId, p3[1]);
    res.writeHead(200, { 'Content-Type': 'model/vnd.usdz+zip', 'Content-Length': fs.statSync(file).size, 'Cache-Control': 'no-store' });
    streamFile(res, file);
    return;
  }
  if (url.pathname.startsWith('/v1/photo3d')) return send(res, 404, { error: 'Не найдено' });
  // Видеокарта для фото и видео: «Кино‑прогулка» и «Улучшить до 4K». Кредиты — при запуске, при сбое возвращаются.
  if (req.method === 'POST' && url.pathname === '/v1/media') {
    const body = await readBody(req, 128 * 1024);
    return send(res, 200, media.create(installId, String(body.kind || ''), body.plan));
  }
  const md = /^\/v1\/media\/([0-9a-f-]{36})(?:\/(?:frames\/(\d{1,2})|(start)|files\/([a-z0-9-]{1,24}\.(?:mp4|json|jpg))))?$/.exec(url.pathname);
  if (md && req.method === 'PUT' && md[2] !== undefined) return send(res, 200, media.addFrame(installId, md[1], Number(md[2]), await readRaw(req, media.MAX_FRAME_BYTES)));
  if (md && req.method === 'POST' && md[3] === 'start') {
    if (!media.readyToStart(installId, md[1])) return send(res, 200, media.start(installId, md[1]));
    const kind = media.kindOf(installId, md[1]);
    const frames = kind === 'walk' ? media.framesOf(installId, md[1]) : 0;
    const charged = consume(kind, installId, ip, kind === 'walk' ? sized(req, 'walk', { frames }, { frames }) : undefined, undefined, attested, md[1]);
    const paid = charged.credits;
    try { return send(res, 200, media.start(installId, md[1], { paid, ip })); } catch (error) { refund(kind, installId, ip, paid, 0, undefined, charged); markRefunded(error, { credits: paid }); throw error; }
  }
  if (md && req.method === 'GET' && md[4]) return sendFile(req, res, media.file(installId, md[1], md[4]));
  if (md && req.method === 'GET' && md[2] === undefined && !md[3]) return send(res, 200, media.status(installId, md[1]));
  if (url.pathname.startsWith('/v1/media')) return send(res, 404, { error: 'Не найдено' });

  if (req.method === 'GET' && url.pathname === '/v1/ai/capabilities') {
    // Приложение открыли или включают микрофон — напомнить модели подсказку Ники заранее (assistant.js, «прогрев»). Ответ этого не ждёт.
    const cold = aiSwitch.off('assistant') ? null : assistant.coldHead(installId, appLanguage(req) || 'ru');
    if (cold) metered('assistantWarm', 0, () => ai.warm(cold), { free: true, paidBy: 'free' }).catch((error) => console.warn('[assistant] прогрев:', error.message));
    const providers = ai.activeProviders();
    const engines = imageEngines().map(({ id, title }) => ({ id, title }));
    return send(res, 200, {
      chat: providers.length > 0, vision: providers.length > 0, imageGenerate: engines.length > 0 || ai.canGenerateImages(),
      imageEdit: legacyEditEngines(), imageEngines: engines, providers, remaining: remaining(installId),
      // What the app offers to choose on the «Дизайн» step.
      designModels: providers.includes('openrouter') ? designChoices() : [], renderModels: renderChoices(),
      // Пределы «запросов в минуту с установки»: приложение держит темп параллельных кадров рендера ниже них.
      rate: perMinuteLimits(),
      photo3d: photo3d.available() && !aiSwitch.off('photo3d'),
      // Аварийный выключатель: false — функция выключена, приложение прячет кнопку (сервер всё равно ответит 503).
      // Без обработчика сканов дома (HOUSE_WORKER off или нет Python) 3D‑обмер дома не продаётся.
      features: { ...aiSwitch.features(), ...(houseWorker.accepting() ? {} : { houseScan: false }), ...cad.featureFlags() },
      media: media.available() && !aiSwitch.off('media'),
      // Рендер по рецепту (правила собирает сервер, до 8 образцов с ролями, seed).
      recipe: 1,
      // Голосовой помощник с действиями, живая озвучка его ответов, детали отделки по кадрам скана.
      assistant: providers.length > 0, tts: tts.available(), scanDetails: providers.length > 0,
      // Вторая проверка счёта и дефектов другой моделью (/v1/ai/json, `second` и `parentKey`) — без списания.
      secondLook: photoTools.names().length > 0,
      // Метки голоса помощника (женский, мужской) для языка приложения: сменился — телефон не играет прежние готовые фразы.
      voice: tts.labels(appLanguage(req)),
    });
  }
  // «Смета по документам»: create a job (drawings as page pictures — a bigger body), follow it, long-poll for the end.
  // New apps: POST {…, quote: true} — positions are counted for free (status quote → quoted), POST /{id}/start — the
  // estimate is charged by that quote and runs with the documents already on the server.
  const smetaPath = url.pathname.match(/^\/v1\/ai\/smeta(?:\/([0-9a-f-]{36}))?(\/wait|\/start)?$/);
  if (smetaPath) {
    if (req.method === 'POST' && !smetaPath[1]) {
      const input = await readBody(req, 60 * 1024 * 1024);
      const docs = Array.isArray(input?.docs) ? input.docs : [];
      const pages = docs.reduce((t, d) => t + (Array.isArray(d?.pages) ? d.pages.length : 0), 0);
      if (pages > billing.SMETA_MAX_PAGES) throw new ApiError(400, `Не больше ${billing.SMETA_MAX_PAGES} листов в одной смете — разделите проект на части.`);
      if (input?.quote === true) {
        // Оценка бесплатна: сортировка листов — за счёт сервера, её держит дневной лимит.
        if (typeof input.from === 'string') guard.needRoom(60 * 1024 * 1024); // документы прежней оценки лягут под новым номером
        limitConsume('smetaQuote', installId, ip);
        try { return send(res, 200, smetaView(smeta.quote(input, installId, { lang: appLanguage(req) }), installId)); } catch (error) { limitRefund('smetaQuote', installId, ip); throw error; }
      }
      // Text and Excel are paid by size too: every 6 000 characters count as a sheet.
      const textChars = String(input?.text || '').length + docs.reduce((t, d) => t + String(d?.text || '').length + (typeof d?.xlsx === 'string' ? (() => { try { return xlsxToText(d.xlsx).length; } catch { return 0; } })() : 0), 0);
      // Старые сборки (без оценки позиций): цена — по листам, как они её показывают; считает тот же новый, более дешёвый
      // конвейер. По размеру задачи — итог по факту (billing.settle в smeta.js), лишнее возвращается.
      const units = pricingV2(req) ? { pages, textChars, v2: true, credits: billing.price('smeta', { pages, textChars }) } : { pages, textChars };
      const paid = consume('smeta', installId, ip, units, undefined, attested);
      let job;
      try {
        job = smeta.create(input, installId, { credits: paid.credits, budgetUsd: paid.budgetUsd, extraCredits: paid.extraCredits, units, pack: paid.pack, op: paid.op });
      } catch (error) { refund('smeta', installId, ip, paid.credits, 0, undefined, paid); markRefunded(error, paid); throw error; }
      // История кредитов: операция ведёт на эту смету (номер задания = номер сохранённой сметы в приложении).
      billing.link(installId, paid.op, job.id, { title: typeof input?.title === 'string' ? input.title : undefined });
      return send(res, 200, job);
    }
    if (req.method === 'POST' && smetaPath[1] && smetaPath[2] === '/start') {
      // «Запустить»: списание — по оценке (кредиты «около N», доплата по факту — не выше «не больше M»), смета идёт с уже
      // отсортированными листами. Уже запущенная (повтор запроса) — просто её состояние, второй раз не списываем.
      // Согласие с ценой (новые сборки): пока человек смотрел на «Из пакета» или «около N», пакет могли потратить другой сметой —
      // дороже показанного не списываем молча, а спрашиваем (ask_pay). Тело читаем первым: между оценкой и списанием ждать нельзя,
      // иначе два запуска подряд списались бы оба.
      const { maxCredits } = await readBody(req, 64 * 1024);
      const { quote: q, title } = smeta.quoted(smetaPath[1], installId);
      if (!q) return send(res, 200, smeta.status(smetaPath[1], installId));
      const units = smetaUnits(q);
      const paid = consume('smeta', installId, ip, units, undefined, attested, smetaPath[1], { maxCredits });
      let job;
      try {
        job = smeta.start(smetaPath[1], installId, { credits: paid.credits, budgetUsd: paid.budgetUsd, extraCredits: paid.extraCredits, units, pack: paid.pack, op: paid.op });
      } catch (error) { refund('smeta', installId, ip, paid.credits, 0, undefined, paid); markRefunded(error, paid); throw error; }
      billing.link(installId, paid.op, job.id, { title });
      return send(res, 200, job);
    }
    if (req.method === 'GET' && smetaPath[1] && !smetaPath[2]) return send(res, 200, smetaView(smeta.status(smetaPath[1], installId), installId));
    if (smetaPath[1] && smetaPath[2] === '/wait') {
      const wait = async (ms, signal) => smetaView(await smeta.wait(smetaPath[1], installId, ms, signal), installId);
      // {"until": "end"} — одним запросом до конца; прежние сборки — до 4 минут и спрашивают снова.
      if (req.method === 'POST' && (await readBody(req, 4096)).until === 'end') return toTheEnd(res, installId, wait);
      return send(res, 200, await wait());
    }
    return send(res, 404, { error: 'Не найдено' });
  }
  // «Дом снаружи»: пакет скана частями (PUT …/parts/N — сырые байты), затем …/complete; GET — статус обработки.
  const scanPath = url.pathname.match(/^\/v1\/ai\/house\/scans(?:\/([0-9a-f-]{36}))?(?:\/(parts\/(\d+)|complete|wait|model\.obj))?$/);
  if (scanPath) {
    const [, id, action, part] = scanPath;
    if (req.method === 'POST' && !id) {
      // 3D‑обмер платный (когда оплата включена): кредиты списываются при создании, при неудачной обработке — возврат.
      const input = await readBody(req, 256 * 1024);
      // Повтор после обрыва связи (тот же ключ приложения) — тот же скан, без второй оплаты.
      const again = houseScans.findByKey(installId, input?.clientKey);
      if (again) return send(res, 200, again);
      // Без LiDAR обработчик макет не соберёт: отказ до оплаты и до загрузки сотен МБ.
      if (input?.manifest && input.manifest.lidar === false) throw new ApiError(422, 'Для макета дома снаружи нужен iPhone с LiDAR (модели Pro). На этом iPhone размеры дома можно ввести вручную в «Смете дома».', { code: 'no-lidar' });
      if (!houseWorker.accepting()) throw aiSwitch.unavailable('houseScan', 'Макет дома снаружи сейчас недоступен — размеры можно ввести вручную в «Смете дома».');
      const charged = consume('json', installId, ip, undefined, 'houseScan', attested, undefined, { maxCredits: input?.maxCredits });
      const credits = charged.credits;
      let scan;
      try { scan = houseScans.create(input, installId, { credits, paid: credits > 0 || Boolean(charged.pack), op: charged.op }); } catch (error) { refund('json', installId, ip, credits, 0, 'houseScan', charged); markRefunded(error, { credits }); throw error; }
      billing.link(installId, charged.op, scan.id);
      return send(res, 200, scan);
    }
    if (req.method === 'PUT' && id && part !== undefined) return send(res, 200, await houseScans.putPart(req, id, Number(part), installId));
    if (req.method === 'POST' && id && action === 'complete') return send(res, 200, await houseScans.complete(id, installId));
    if (req.method === 'POST' && id && action === 'wait') {
      const wait = (ms, signal) => houseScans.wait(id, installId, ms, signal);
      if ((await readBody(req, 4096)).until === 'end') return toTheEnd(res, installId, wait);
      return send(res, 200, await wait());
    }
    if (req.method === 'GET' && id && !action) return send(res, 200, houseScans.status(id, installId));
    if (req.method === 'DELETE' && id && !action) return send(res, 200, houseScans.remove(id, installId));
    if (req.method === 'GET' && !id) return send(res, 200, houseScans.list(installId));
    if (req.method === 'GET' && id && action === 'model.obj') {
      // 3D-модель (OBJ, 5–10 МБ текста) — сжатой: приложение разжимает само.
      const file = houseScans.modelPath(id, installId);
      res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8', 'Content-Encoding': 'gzip', 'Cache-Control': 'private, max-age=86400' });
      streamFile(res, file, {}, zlib.createGzip({ level: 6 }));
      return;
    }
    return send(res, 404, { error: 'Не найдено' });
  }
  if (req.method !== 'POST') return send(res, 405, { error: 'Метод не поддерживается.' });
  // Рендер по рецепту везёт до 8 образцов рядом с кадром — ему тело побольше; помощнику и озвучке хватает малого.
  const BODY_LIMITS = { '/v1/ai/image-edit': Math.max(config.maxBodyBytes, 32 * 1024 * 1024), '/v1/ai/assistant': 1536 * 1024, '/v1/ai/tts': 64 * 1024 };
  const body = await readBody(req, BODY_LIMITS[url.pathname] ?? config.maxBodyBytes);
  // Язык ответа ИИ — как у приложения (X-App-Language); по умолчанию — русский.
  const lang = appLanguage(req);
  if (lang) {
    body.language = lang;
    if (typeof body.system === 'string') body.system += languageNote(lang);
  }

  if (url.pathname === '/v1/ai/chat') {
    const helper = body.tier === 'helper';
    // Перевод пожеланий к картинке — часть рендера, а не вопрос Нике: ни вопросов дня, ни кредитов, свой дневной лимит.
    if (helper && body.purpose === 'prompt' && billing.enabled() && !billing.isOverdrawn(installId)
      && (attested || !['helper', 'all'].some((k) => billing.attestStrict().has(k)))) {
      const wishes = cleanMessages(body.messages, { maxChars: 2_000, maxImages: 0 }).slice(-1);
      limitConsume('prompt', installId, ip);
      try {
        const translated = metered('helper', 0, () => ai.chat({ system: TRANSLATE_WISHES, messages: wishes, maxTokens: 400, tier: 'helper' }), { installId, free: true, paidBy: 'free' });
        translated.catch(() => {});
        // Рендер ждёт перевод: переводчик занят — уходят исходные слова, движок понимает и их.
        const text = await Promise.race([translated, sleep(WISHES_MS).then(() => wishes[0]?.text ?? '')]);
        return send(res, 200, { text });
      } catch (error) { limitRefund('prompt', installId, ip); throw error; }
    }
    const messages = cleanMessages(body.messages, helper ? { maxChars: 16_000, maxImages: 1 } : { maxChars: 32_000, maxImages: 3 });
    // Помощник: приложение сказало, на сколько кредитов за ответ человек согласился (billing.askBefore), голос — внутри.
    const consent = { maxCredits: body.maxCredits, ...(helper ? { voice: Boolean } : {}) };
    const kind = messages.some((m) => m.image) ? 'vision' : 'chat';
    const billingKind = kind === 'vision' ? 'vision' : helper ? 'helper' : 'chat';
    const params = {
      system: String(body.system || '').slice(0, helper ? 12_000 : 40_000), messages,
      maxTokens: Math.min(helper ? 1_500 : 4_000, Number(body.maxTokens) || 2000), tier: helper ? 'helper' : undefined,
    };
    // Цена по размеру: модель, длина переписки, фото, длина ответа.
    const units = sized(req, billingKind, { ...answering(undefined, { helper }), ...textSize(params.system, messages), maxTokens: params.maxTokens });
    const call = { kind, billingKind, installId, ip, units, attested, ref: body.requestKey, ...(kind === 'vision' ? { feature: 'photoQuestion' } : {}), ...consent };
    const left = () => (helper ? questionsLeft(installId, attested) : {});
    if (!body.stream) {
      const text = await paidCall(call, () => ai.chat(params));
      return send(res, 200, { text, ...left() });
    }
    // Server‑sent events: data: {"delta":"…"} … data: {"done":true}
    // Списание, сверка и возврат — как у обычного ответа (paidCall): не дороже показанной цены, обрыв — возврат за вычетом
    // потраченного ИИ, повтор с тем же ключом — тот же ответ. Поток открывается после списания: отказ (402) — обычный JSON.
    let open = false, started = false;
    const write = (event) => {
      if (!open) { open = true; res.writeHead(200, { 'Content-Type': 'text/event-stream; charset=utf-8', 'Cache-Control': 'no-store', Connection: 'keep-alive', 'X-Accel-Buffering': 'no' }); res.flushHeaders(); }
      if (event) res.write(event);
    };
    const heartbeat = setInterval(() => write(': ping\n\n'), 15_000);
    try {
      const text = await paidCall(call, () => {
        write();
        return ai.chat({ ...params, onDelta: (delta) => { started = true; write(`data: ${JSON.stringify({ delta })}\n\n`); } });
      });
      // Готовый ответ по ключу (или модель без потока) — одним куском.
      if (!started && text) write(`data: ${JSON.stringify({ delta: text })}\n\n`);
      write(`data: ${JSON.stringify({ done: true, ...left() })}\n\n`);
    } catch (error) {
      if (!open) throw error;
      logHidden(error);
      res.write(`data: ${JSON.stringify(errorBody(error))}\n\n`);
    } finally {
      clearInterval(heartbeat);
      if (open) res.end();
    }
    return;
  }

  if (url.pathname === '/v1/ai/price-estimate') {
    // Не больше 40 позиций за запрос — столько и оплачено (maxItems из запроса приложения не берётся: иначе тысячи
    // позиций шли по цене сорока).
    const request = { ...body, maxItems: 40 };
    const items = Math.min(40, Array.isArray(body.items) ? body.items.length : 0);
    // По размеру: ищутся только позиции без свежей цены в кэше; готовые — бесплатно.
    const units = sized(req, 'priceEstimate', { missing: estimate.missingCount(request) }, { items });
    return send(res, 200, await paidCall({ kind: 'chat', billingKind: 'priceEstimate', installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits }, () => estimate.priceEstimate(request)));
  }

  if (url.pathname === '/v1/ai/json') {
    const messages = cleanMessages(body.messages, { maxChars: 120_000, maxImages: 4 });
    const name = String(body.name || 'result').replace(/[^A-Za-z0-9_]/g, '_');
    const kind = messages.some((m) => m.image) && !DESIGN_TOOLS.has(name) ? 'vision' : 'json';
    if (!body.schema || typeof body.schema !== 'object') throw new ApiError(400, 'Нет схемы ответа.');
    // `model` — the model the user picked on the «Дизайн» step; the answer says which model really answered.
    const meta = {};
    const model = typeof body.model === 'string' ? body.model.slice(0, 120) : undefined;
    // Концепция дизайна и план по картинке — со «средним» размышлением: замер 02.12 на одном запросе — Sonnet 5.5 за 15 с
    // вместо 29 с, Opus 5.5 за 34 с вместо 58 с, без ошибок расстановки и почти так же подробно (13–14 предметов против 15–16).
    const effort = DESIGN_TOOLS.has(name) ? 'medium' : undefined;
    const maxTokens = Math.min(16_000, Number(body.maxTokens) || 8000);
    // Снимки читают свои модели (photo-tools.js), а не выбранная для дизайна, — по ним и цена.
    const reader = photoTools.readerOf(name), own = reader || ownModel(name);
    let units = sized(req, kind, { ...(own ? { model: own.model, price: modelPrice(own.model), out: own.out } : answering(model)), ...textSize(body.system, messages, JSON.stringify(body.schema).length), maxTokens });
    if (kind === 'vision' && !own) units = asShown(units);
    // Бюджет — и на чтение запасной моделью, если первое не сошлось; сверх цены платит сервер.
    if (own && units?.v2) units.budgetCredits = 3 * units.credits;
    // `second` — независимая вторая проверка оплаченного снимка (`parentKey` — его ключ): другая модель, без списания.
    const look = body.second === true;
    if (look && !reader) throw new ApiError(400, 'Второй проверки для этого снимка нет.');
    const ask = async () => {
      const answer = requireContent(name, await photoTools.read(name, {
        system: String(body.system || '').slice(0, 60_000), messages, schema: body.schema, description: String(body.description || '').slice(0, 2_000),
        maxTokens, model, meta, lang, second: look, ...(effort ? { effort } : {}), ...(own && !reader ? { model: own.model, effort: own.effort, timeoutMs: own.timeoutMs, spare: own.spare, exact: true } : {}),
      }), lang);
      // Ответ упёрся в предел длины: хвост потерян, приложение скажет об этом и попросит разделить снимок.
      return meta.truncated && answer && typeof answer === 'object' ? Object.assign(answer, { truncated: true }) : answer;
    };
    const again = DESIGN_TOOLS.has(name) || look ? await redo(installId, kind, body.parentKey, body.requestKey, units, ask, { look }) : null;
    if (look && !again && billing.enabled()) throw new ApiError(409, 'Вторая проверка этого снимка сейчас недоступна. Кредиты не списаны.');
    const result = again ?? await paidCall({ kind, installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits, feature: billing.TOOL_FEATURES[name] }, ask);
    return send(res, 200, { json: result, model: meta.model || meta.provider || null });
  }

  // Дизайн не вышел: в комнату не встал ни один предмет, и второй заход не помог — кредиты возвращаются, как за
  // отбракованный кадр (billing.rejectRender — те же ограничения).
  if (url.pathname === '/v1/ai/json/reject') {
    const key = typeof body.requestKey === 'string' ? body.requestKey : '';
    if (!key || key.length > 300) throw new ApiError(400, 'Нет ключа дизайна.');
    if (!attested && billing.attestStrict().has('reject')) return send(res, 200, { refundedCredits: 0, balance: billing.balanceOf(installId), reason: 'attest' });
    const result = billing.rejectRender(installId, key, { kind: 'json' });
    if (!result.reason) paidAnswers.delete(`${installId}\njson\n${key}`); // «Повторить» — новая попытка, а не прежний пустой ответ
    return send(res, 200, { refundedCredits: result.refunded, balance: result.balance, ...(result.reason ? { reason: result.reason } : {}) });
  }

  // Голосовой помощник: фраза для озвучки + действия в приложении. Цена и бесплатная квота — как у помощника.
  if (url.pathname === '/v1/ai/assistant') {
    const input = assistant.normalize(body);
    const built = assistant.prompt(input);
    const model = config.openrouter.assistantModels[0];
    const units = sized(req, 'assistant', { model, price: modelPrice(model), ...textSize(built.system, built.messages, JSON.stringify(built.schema).length), maxTokens: assistant.MAX_TOKENS });
    // Второй круг (доклад о сделанном после действий в приложении) — часть той же фразы: одно списание на фразу.
    // Приложение шлёт parentKey — requestKey первого круга; бесплатно только если тот отвечен в последние 30 минут, один раз.
    // Повтор второго круга тем же ключом (оборвалась связь) — тот же ответ, а не новый вопрос.
    // Фраза готова раньше всего ответа — голос начинает готовиться сразу (voice-ahead.js).
    const onSay = aiSwitch.off('tts') ? undefined
      : (say) => voiceAhead.start(installId, say, { language: input.language, listening: input.capabilities.includes('ignore') });
    const answer = () => assistant.ask(input, built, { installId, onSay });
    const follow = await followUp(installId, body.parentKey, input.requestKey, answer);
    if (follow) return send(res, 200, { ...follow, ...questionsLeft(installId, attested) });
    // Рядом говорят без конца (телевизор): на фразу, про которую неясно, к Нике ли она, молчим сами — без ИИ и без списаний.
    if (input.capabilities.includes('ignore') && billing.tooNoisy(installId)) return send(res, 200, { ...assistant.silence(input), ...questionsLeft(installId, attested) });
    const receipt = {};
    const reply = await paidCall({ kind: 'assistant', installId, ip, units, attested, ref: input.requestKey, receipt, maxCredits: body.maxCredits,
      voice: (said) => said?.addressed !== false }, answer);
    // Говорили не с Никой (люди рядом, телевизор): она промолчала — вопрос не считается.
    if (reply?.addressed !== false) billing.addressed(installId);
    else if (receipt.op) billing.unanswered(installId, receipt.op, receipt.usd);
    return send(res, 200, { ...reply, ...questionsLeft(installId, attested) });
  }

  // Озвучка ответов помощника: звук (mp3) или JSON‑ошибка (приложение тогда отвечает текстом: голоса iPhone в нём нет).
  // Кредиты за голос не списываются никогда: фразы ответа входят в вопрос (answer-voice.js), остальные новые фразы (ролики,
  // «Послушать») — в дневном лимите озвучки LIMIT_TTS. Вне счёта — готовые из кэша, частые фразы самого приложения и повтор
  // уже озвученной (free-phrases.js). Расход пишется в data/costs.log.
  if (url.pathname === '/v1/ai/tts') {
    const input = tts.normalize(body);
    // Фраза ответа, которую начали готовить заранее, считается сейчас — как любая новая.
    const early = voiceAhead.claim(installId, input);
    const hit = early ? null : tts.cachedVoice(input);
    if (hit) return sendAudio(res, hit);
    let taken = null, counted = null; // чем посчитали фразу: free — вне счёта, answer — запас ответа, day — дневной лимит
    const beforeSynthesis = () => {
      // Своя частая фраза и повтор — первыми: запас голоса остаётся ответу.
      if (freePhrases.isOwn(input) || freePhrases.wasPaid(installId, input)) { consumeUncounted('tts', installId); counted = 'free'; return; }
      taken = answerVoice.take(installId, input.text.length);
      // Фраза без вопроса — только подлинному приложению (ATTEST_STRICT) и не аккаунту, чьи функции ИИ остановлены.
      if (!taken && (billing.isOverdrawn(installId) || (!attested && ['tts', 'helper', 'all'].some((k) => billing.attestStrict().has(k))))) {
        throw new ApiError(403, 'Живой голос сейчас недоступен.');
      }
      try {
        if (taken) consumeAnswerVoice(installId, taken); else limitConsume('tts', installId, ip);
        counted = taken ? 'answer' : 'day';
      } catch (error) { answerVoice.giveBack(installId, taken); throw error; }
    };
    const giveBack = () => {
      if (!counted) return;
      if (counted === 'free') { refundUncounted('tts'); return; }
      answerVoice.giveBack(installId, taken);
      if (taken) refundAnswerVoice(taken); else limitRefund('tts', installId, ip);
    };
    try {
      // Расход на голос пишется к вопросу, на который он отвечает; остальные фразы и сбой — расход сервера.
      if (early) { beforeSynthesis(); early.paid = Boolean(taken?.paid); }
      const ready = await metered('tts', 0, async () => {
        const speech = await tts.open(input, early ? {} : { beforeSynthesis });
        if (body.stream === true && config.tts.stream && speech.live) { await streamAudio(res, speech); return null; }
        return { ...speech, audio: await speech.whole };
      }, { installId, free: (ok) => !ok || !taken?.paid, paidBy: () => (taken?.paid ? 'credits' : 'free') });
      if (counted && counted !== 'free') freePhrases.notePaid(installId, input);
      return ready ? sendAudio(res, ready) : undefined;
    } catch (error) {
      giveBack();
      if (!counted) voiceAhead.forgetInstall(installId); // голос не положен (лимит) — и заранее его не готовим
      throw error;
    }
  }

  // Детали отделки по кадрам скана (короба, балки, плинтусы, трубы…): разбор фото — цена как у разбора фото (vision),
  // своя дневная квота без оплаты.
  if (url.pathname === '/v1/ai/scan-details') {
    const input = scanDetails.normalize(body);
    const built = scanDetails.prompt(input);
    const units = asShown(sized(req, 'vision', { ...answering(undefined), ...textSize(built.system, built.messages, JSON.stringify(built.schema).length), maxTokens: scanDetails.MAX_TOKENS }));
    return send(res, 200, await paidCall({ kind: 'scanDetails', billingKind: 'vision', installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits, feature: 'scanDetails' }, () => scanDetails.analyze(input, built)));
  }

  if (url.pathname === '/v1/ai/material-identify') {
    if (typeof body.image !== 'string' || body.image.length < 1000) throw new ApiError(400, 'Нет изображения.');
    const units = sized(req, 'material', { model: 'anthropic/claude-sonnet-5.5', price: modelPrice('anthropic/claude-sonnet-5.5'), chars: 2_500 + String(body.text || '').slice(0, 4000).length, images: 1, maxTokens: 3_000 });
    return send(res, 200, await paidCall({ kind: 'vision', billingKind: 'material', installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits }, () => materials.identify(body)));
  }

  // «Дом снаружи», этап 0: крыша по 3–5 фото (тип, детали, уклон, конёк, метки достоверности).
  if (url.pathname === '/v1/ai/house/roof') {
    return send(res, 200, await paidCall({ kind: 'vision', billingKind: 'houseRoof', installId, ip, attested }, () => roof.analyze(body)));
  }

  if (url.pathname === '/v1/ai/image-edit') {
    // Рецепт (новые версии): правила для ИИ собираются здесь из рецепта и фактов сцены — замок геометрии, без бликов,
    // что за окном, роли образцов с номерами картинок. Без рецепта — прежняя инструкция приложения + precisePrompt.
    const recipe = normalizeRecipe(body.recipe);
    // Настоящий снимок, а не 3D‑эскиз: фото комнаты или дома, скан, правка готового рендера — свои движки.
    const photo = !recipe || recipe.feature === 'scan' || recipe.feature === 'room-edit';
    // "auto" (or nothing) — the engines in order with fallback, `prefer` (the model picked on the «Дизайн» step) first;
    // an engine id — only that one (comparing engines), or first with a recipe (the engine of this house).
    const requested = (typeof body.engine === 'string' && body.engine) || 'auto';
    const engines = frameEngines({ requested, prefer: body.prefer, recipe: Boolean(recipe), photo });
    if (engines.length === 0) throw new ApiError(400, 'Этот генератор не подключён на сервере.');
    if (typeof body.image !== 'string' || body.image.length < 1000) throw new ApiError(400, 'Нет изображения.');
    const valid = (r) => typeof r === 'string' && r.length > 1000;
    const sent = Array.isArray(body.references) ? body.references : [];
    let references, prompt;
    if (recipe) {
      // Роль идёт вместе со своим образцом (по позиции): пустой образец или образец с неизвестной ролью выпадает
      // вместе с ролью, номера и подписи остальных картинок не сбиваются.
      const roles = alignRoles(recipe.roles, sent.length);
      const pairs = sent.map((image, i) => ({ image, role: roles[i] })).filter((pair) => valid(pair.image) && pair.role).slice(0, MAX_ROLES);
      references = pairs.map((pair) => pair.image);
      recipe.roles = pairs.map((pair) => pair.role);
      prompt = composeRecipePrompt(recipe, String(body.facts || '').slice(0, MAX_FACTS));
    } else {
      references = sent.filter(valid).slice(0, 4);
      prompt = precisePrompt(String(body.prompt || '').slice(0, 30_000));
    }
    const params = { image: body.image, prompt, size: body.size, aspectRatio: aspectRatio(body.aspectRatio), references,
      resolution: RESOLUTIONS.has(body.resolution) ? body.resolution : undefined };
    // Seed — одинаковый «почерк» всех кадров дома; передаётся только моделям, которые его принимают.
    if (Number.isInteger(body.seed) && body.seed >= 0 && body.seed <= 2_147_483_647) params.seed = body.seed;
    // По размеру: движок, который рисует первым, разрешение (4K — у панорамы 360°), длина инструкции и образцы.
    const resolution = params.resolution || config.images.resolution;
    const units = sized(req, 'imageEdit', { model: engines[0].model, resolution, promptChars: params.prompt.length, references: references.length });
    // Бюджет расхода на ИИ — на три первых движка очереди вместе: подстраховка и запасной дороже первого рисуют и при пустом
    // балансе (иначе — 413 вместо кадра). Разницу берёт на себя сервер, но не больше второй цены кадра.
    if (units?.v2) {
      const three = engines.slice(0, 3).reduce((usd, engine) => usd + engineCost(engine, resolution), 0);
      units.budgetCredits = Math.max(units.credits, Math.min(2 * units.credits, billing.creditsFor(three)));
    }
    if (recipe && units?.v2) {
      // Кадр по рецепту не дороже цены, которую приложение показало на кнопке. Приложение показывает цену первого
      // движка сервера (defaultEngine), а дом может быть закреплён за другим (кадр «строгой» сверки или запасной движок
      // ответил первым), и прогон может перейти на «auto» посреди работы: поэтому потолок — меньшая из цен первого
      // и закреплённого движка. И списание, и доплата по факту не выше её.
      const prices = [imageEngines()[0]?.id, requested === 'auto' ? null : requested]
        .filter(Boolean).map((id) => frameCredits(id, resolution));
      if (prices.length > 0) {
        units.cap = Math.min(...prices);
        units.credits = Math.min(units.credits, units.cap);
      }
    }
    // Без оплаты кадры по рецепту считаются по своей дневной квоте (их много на одну функцию), оплата — как у правки фото.
    const kind = recipe ? 'imageEditRecipe' : 'imageEdit';
    const answer = await keyedRender(installId, body.requestKey, async () => {
      const draw = () => renderWithFallback(engines, params);
      const frame = frameHashOf(body.image);
      const free = units?.v2 && freeRedraw(installId, body.requestKey, units, { frame, attested });
      // «Перерисовать бесплатно» без права на неё (прошло больше 3 часов, уже перерисовывали, лимит суток) — не списываем
      // молча: приложение показало «бесплатно», новую цену человек увидит на кнопке «Рендер HD».
      // Платные функции остановлены (расход больше оплаты, лимит тестовых покупок) — эта причина, а не «уже использована».
      if (!free && billing.enabled() && isUserRedraw(body.requestKey)) {
        const stopped = billing.overdrawnText(installId, redrawRub(units));
        throw stopped ? new ApiError(402, stopped) : new ApiError(409, USER_REDRAW_REFUSED);
      }
      const receipt = {};
      const { image, engine } = free
        ? await redrawCall(installId, units, draw)
        : await paidCall({ kind, billingKind: 'imageEdit', installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits, receipt }, draw);
      // Цена оплаченной попытки — в кэше ответа: по ней проверяются бесплатные перерисовки этого кадра.
      // chargedCredits — фактически списано этим запросом (после сверки по факту; пакет — 0 кредитов).
      return { image, engine: engine.id, title: engine.title, chargedCredits: free ? 0 : (receipt.charged ?? 0),
        ...(free ? carriedPaid(installId, body.requestKey) : { paidCredits: Number(units?.credits) || 0, frame }) };
    });
    // Повтор из кэша (тот же ключ) ничего не списывает; остаток — после этого запроса.
    return send(res, 200, renderReceipt(installId, answer));
  }

  // Приложение отбраковало кадр (геометрия не прошла проверку ни в одной попытке, показан точный 3D‑кадр):
  // кредиты за оплаченную попытку «…:a1» возвращаются. См. billing.rejectRender — ограничения.
  if (url.pathname === '/v1/ai/render/reject') {
    const key = typeof body.requestKey === 'string' ? body.requestKey : '';
    if (!key || key.length > 300) throw new ApiError(400, 'Нет ключа кадра.');
    // Возвращаем за первую (оплаченную) попытку кадра, даже если приложение прислало ключ перерисовки.
    const paidKey = key.replace(/:a[23]$/, ':a1');
    // Брак кадра определяет приложение — сервер его не проверит; поэтому возврат только подлинному приложению (ATTEST_STRICT).
    if (!attested && billing.attestStrict().has('reject')) {
      const balance = billing.balanceOf(installId);
      return send(res, 200, { refundedCredits: 0, balance, reason: 'attest' });
    }
    const result = billing.rejectRender(installId, paidKey, { attempts: attemptKeys(paidKey) });
    if (!result.reason || result.reason === 'already') forgetRender(installId, paidKey);
    if (result.refunded > 0) console.log('[render-reject]', String(body.reason || 'geometry').slice(0, 40), result.refunded);
    return send(res, 200, { refundedCredits: result.refunded, balance: result.balance, ...(result.reason ? { reason: result.reason } : {}) });
  }

  if (url.pathname === '/v1/ai/image') {
    const prompt = String(body.prompt || '').slice(0, 3000);
    const engines = frameEngines({ prefer: body.prefer });
    const units = sized(req, 'image', { model: engines[0]?.model || 'unknown', resolution: config.images.resolution, promptChars: prompt.length, references: -1 });
    const answer = await paidCall({ kind: 'image', installId, ip, units, attested, ref: body.requestKey, maxCredits: body.maxCredits }, async () => {
      // The photoreal engines draw best (the one picked in the app first); Kandinsky or Alice AI ART when none is set up or all fail.
      if (engines.length > 0) {
        try {
          const { image, engine } = await renderWithFallback(engines, { prompt, aspectRatio: aspectRatio(body.aspectRatio) });
          return { image, engine: engine.id, title: engine.title };
        } catch (error) {
          if (!ai.canGenerateImages()) throw error;
        }
      }
      return { image: await ai.generateImage({ prompt }) };
    });
    return send(res, 200, answer);
  }

  return send(res, 404, { error: 'Не найдено' });
}

const RATIOS = new Set(['1:1', '4:3', '3:4', '3:2', '2:3', '16:9', '9:16', '5:4', '4:5', '21:9']);
// «Живой рендер 360°» просит панораму 21:9 в 4K; остальное — как задано на сервере.
const RESOLUTIONS = new Set(['1K', '2K', '4K']);
const aspectRatio = (value) => (RATIOS.has(value) ? value : '4:3');

/** Страница для владельца сервера: чем кончилось подключение hh.ru или Avito. */
const page = (res, status, title, text) => html(res, shell({ title, heading: title, body: `<div class="card"><p>${esc(text)}</p></div>`, langs: false }), status);

async function handleHH(req, res, url) {
  const parts = url.pathname.split('/').filter(Boolean); // v1, hh, ...
  // Owner connects the employer account: open /v1/auth/hh/start?key=ADMIN_KEY in a browser.
  if (req.method === 'GET' && url.pathname === '/v1/auth/hh/start') {
    res.writeHead(302, { Location: hh.startURL(url.searchParams.get('key')) });
    return res.end();
  }
  if (req.method === 'GET' && url.pathname === '/v1/auth/hh/callback') {
    if (url.searchParams.get('error')) return page(res, 400, 'Подключение отменено', 'hh.ru не дал доступ. Откройте ссылку подключения ещё раз.');
    try {
      const result = await hh.finishOAuth(url.searchParams.get('code') || '', url.searchParams.get('state') || '');
      return page(res, 200, 'hh.ru подключён ✓', `Аккаунт работодателя «${result.employer}» подключён к серверу СтройПлан 3D. Вакансии публикует только владелец (ключ администратора), отклики и чат — по ссылке заявки. Это окно можно закрыть.`);
    } catch (error) {
      return page(res, error.status || 500, 'Не получилось', error.message || 'Ошибка подключения.');
    }
  }
  if (req.method === 'POST' && parts[2] === 'webhook' && parts[3]) {
    const event = await readBody(req, 256 * 1024).catch(() => ({}));
    const result = hh.webhook(parts[3], event);
    return send(res, result.duplicate ? 409 : 200, { ok: true });
  }
  if (req.method === 'GET' && url.pathname === '/v1/hh/status') return send(res, 200, await hh.status(url.searchParams.get('key')));

  // App requests
  if (config.appToken && !validToken(req.headers['x-app-token'])) return send(res, 401, { error: 'Нет доступа.' });
  const installId = installIdOf(req);
  if (!INSTALL_ID.test(installId)) return send(res, 400, { error: 'Обновите приложение.' });
  const orderToken = String(req.headers['x-hh-order-token'] || '');

  if (req.method === 'GET' && url.pathname === '/v1/hh/enabled') return send(res, 200, { enabled: hh.hhEnabled() });
  if (req.method === 'POST' && url.pathname === '/v1/hh/vacancies') {
    if (!vacancyPublishAllowed(req, process.env.HH_ADMIN_KEY)) return send(res, 403, { error: 'Публикация вакансий доступна только владельцу сервера.' });
    const body = await readBody(req, 64 * 1024);
    return send(res, 200, await hh.publishOrder(installId, {
      orderId: body.orderId, category: String(body.category || '').slice(0, 100), city: String(body.city || '').slice(0, 100),
      details: String(body.details || '').slice(0, 4000), budget: String(body.budget || '').slice(0, 100),
    }));
  }
  // /v1/hh/orders/{orderId}/responses  and  /v1/hh/orders/{orderId}/chats/{chatId}/messages
  if (parts[2] === 'orders' && parts[3]) {
    const orderId = decodeURIComponent(parts[3]);
    if (req.method === 'GET' && parts[4] === 'responses') return send(res, 200, await hh.responses(orderId, orderToken));
    if (parts[4] === 'chats' && parts[5] && parts[6] === 'messages') {
      if (req.method === 'GET') return send(res, 200, await hh.messages(orderId, orderToken, parts[5]));
      if (req.method === 'POST') { const body = await readBody(req, 64 * 1024); return send(res, 200, await hh.sendMessage(orderId, orderToken, parts[5], body.text)); }
    }
  }
  return send(res, 404, { error: 'Не найдено' });
}

/**
 * Публикация вакансии идёт с аккаунта работодателя владельца на hh.ru / Avito и тратит его публикации; приложение
 * заказчика её не вызывает. Поэтому на рабочем сервере (задан APP_TOKEN) — только с ключом владельца (заголовок
 * X-Admin-Key). VACANCY_PUBLISH=app — открыть всем установкам приложения, off — выключить совсем, owner — только владелец.
 */
function vacancyPublishAllowed(req, adminKey) {
  const mode = String(process.env.VACANCY_PUBLISH || (config.appToken ? 'owner' : 'app')).toLowerCase();
  if (mode === 'off') return false;
  if (mode === 'app') return true;
  return Boolean(adminKey) && sameToken(req.headers['x-admin-key'], adminKey);
}

/**
 * «Где купить»: шаблоны поиска магазинов из market-prices/stores.json ({ stores: [{ id, title, template, cities?, disabled? }] }).
 * Нет файла — пустой список: приложение берёт свой. Только https, плейсхолдер {q} и id из латиницы; `cities` — только в этих
 * городах/регионах; `disabled: true` скрывает встроенный в приложение магазин с этим id (например, сломалась ссылка).
 */
function storeLinks(url) {
  const file = process.env.MARKET_DIR ? path.join(process.env.MARKET_DIR, 'stores.json') : new URL('../market-prices/stores.json', import.meta.url);
  let list;
  try { list = JSON.parse(fs.readFileSync(file, 'utf8'))?.stores; } catch { return { stores: [] }; }
  const city = market.normalizePlace(url.searchParams.get('city')), region = market.normalizePlace(url.searchParams.get('region'));
  const out = [];
  for (const s of Array.isArray(list) ? list.slice(0, 60) : []) {
    const id = String(s?.id || ''), title = String(s?.title || '').trim().slice(0, 60), template = String(s?.template || '').trim();
    if (!/^[a-z0-9-]{2,40}$/.test(id)) continue;
    if (s.disabled === true) { out.push({ id, disabled: true }); continue; }
    let domain = '';
    try { domain = new URL(template.replace('{q}', 'q')).hostname; } catch { continue; }
    if (!title || !template.startsWith('https://') || !template.includes('{q}') || !domain || template.length > 300) continue;
    const cities = Array.isArray(s.cities) ? s.cities.map(market.normalizePlace).filter(Boolean) : [];
    if (cities.length && !cities.includes(city) && !cities.includes(region)) continue;
    out.push({ id, title, template, domain });
  }
  return { stores: out };
}

const searchCache = new Map();
/** Vacancies of other employers on hh.ru and Avito (construction, the chosen city) — one merged list for the app. */
async function handleMarketSearch(req, res, url) {
  if (config.appToken && !validToken(req.headers['x-app-token'])) return send(res, 401, { error: 'Нет доступа.' });
  const installId = installIdOf(req);
  if (!INSTALL_ID.test(installId)) return send(res, 400, { error: 'Обновите приложение.' });
  const text = String(url.searchParams.get('text') || '').slice(0, 100);
  const city = String(url.searchParams.get('city') || 'Сочи').slice(0, 60);
  const board = url.searchParams.get('board') || 'all';
  const page = Math.max(0, Math.min(10, Number.parseInt(url.searchParams.get('page') || '0', 10) || 0));
  const key = `${board}|${text}|${city}|${page}`;
  const hit = searchCache.get(key);
  if (hit && Date.now() - hit.at < 10 * 60_000) return send(res, 200, hit.value);
  consume('search', installId, clientIP(req));
  const [fromHH, fromAvito] = await Promise.all([
    board === 'avito' ? [] : hh.searchVacancies({ text, city, page }).catch((e) => { console.warn('[market] hh:', e.message); return null; }),
    board === 'hh' || page > 0 ? [] : avito.searchVacancies({ text, city }).catch((e) => { console.warn('[market] avito:', e.message); return null; }),
  ]);
  const items = [];
  const a = fromHH || [], b = fromAvito || [];
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) { if (a[i]) items.push(a[i]); if (b[i]) items.push(b[i]); }
  const value = { items, sources: { hh: fromHH !== null, avito: fromAvito !== null } };
  searchCache.set(key, { at: Date.now(), value });
  if (searchCache.size > 300) searchCache.delete(searchCache.keys().next().value);
  return send(res, 200, value);
}

/** Resume search with photos — only for the owner (resume data must not reach clients of the app). */
async function handleResumeSearch(req, res, url) {
  const key = String(req.headers['x-admin-key'] || '');
  const admin = process.env.HH_ADMIN_KEY || '';
  const a = Buffer.from(key), b = Buffer.from(admin);
  if (!admin || a.length !== b.length || !crypto.timingSafeEqual(a, b)) return send(res, 403, { error: 'Раздел только для владельца АртСтроя. Неверный ключ.' });
  if (url.pathname === '/v1/market/owner') return send(res, 200, { ok: true });
  const text = String(url.searchParams.get('text') || '').slice(0, 100);
  const city = String(url.searchParams.get('city') || 'Сочи').slice(0, 60);
  const board = url.searchParams.get('board') || 'all';
  const page = Math.max(0, Math.min(20, Number.parseInt(url.searchParams.get('page') || '0', 10) || 0));
  const errors = {};
  const [fromHH, fromAvito] = await Promise.all([
    board === 'avito' ? [] : hh.searchResumes({ text, city, page }).catch((e) => { errors.hh = e.message; return []; }),
    board === 'hh' ? [] : avito.searchResumes({ text, city, page }).catch((e) => { errors.avito = e.message; return []; }),
  ]);
  const items = [];
  for (let i = 0; i < Math.max(fromHH.length, fromAvito.length); i += 1) { if (fromHH[i]) items.push(fromHH[i]); if (fromAvito[i]) items.push(fromAvito[i]); }
  return send(res, 200, { items, errors });
}

/** Same flow as hh.ru for another job board (Avito): connect, webhook, publish, responses, chat. */
async function handleMarket(req, res, url, provider, slug, title) {
  const parts = url.pathname.split('/').filter(Boolean);
  if (req.method === 'GET' && url.pathname === `/v1/auth/${slug}/start`) {
    res.writeHead(302, { Location: provider.startURL(url.searchParams.get('key')) });
    return res.end();
  }
  if (req.method === 'GET' && url.pathname === `/v1/auth/${slug}/callback`) {
    if (url.searchParams.get('error')) return page(res, 400, 'Подключение отменено', `${title} не дал доступ. Откройте ссылку подключения ещё раз.`);
    try {
      const result = await provider.finishOAuth(url.searchParams.get('code') || '', url.searchParams.get('state') || '');
      return page(res, 200, `${title} подключён ✓`, `Аккаунт «${result.name}» подключён к серверу СтройПлан 3D. Вакансии на ${title} публикует только владелец (ключ администратора), отклики и чат — по ссылке заявки. Это окно можно закрыть.`);
    } catch (error) {
      return page(res, error.status || 500, 'Не получилось', error.message || 'Ошибка подключения.');
    }
  }
  if (req.method === 'POST' && parts[2] === 'webhook' && parts[3]) {
    const event = await readBody(req, 256 * 1024).catch(() => ({}));
    try { provider.webhook(parts[3], event); } catch (error) { return send(res, error.status || 404, { ok: false }); }
    return send(res, 200, { ok: true });
  }
  if (req.method === 'GET' && url.pathname === `/v1/${slug}/status`) return send(res, 200, await provider.status(url.searchParams.get('key')));

  if (config.appToken && !validToken(req.headers['x-app-token'])) return send(res, 401, { error: 'Нет доступа.' });
  const installId = installIdOf(req);
  if (!INSTALL_ID.test(installId)) return send(res, 400, { error: 'Обновите приложение.' });
  const orderToken = String(req.headers['x-hh-order-token'] || req.headers['x-order-token'] || '');
  if (req.method === 'POST' && url.pathname === `/v1/${slug}/vacancies`) {
    if (!vacancyPublishAllowed(req, process.env[`${slug.toUpperCase()}_ADMIN_KEY`] || process.env.HH_ADMIN_KEY)) {
      return send(res, 403, { error: 'Публикация вакансий доступна только владельцу сервера.' });
    }
    const body = await readBody(req, 64 * 1024);
    return send(res, 200, await provider.publishOrder(installId, {
      orderId: body.orderId, category: String(body.category || '').slice(0, 100), city: String(body.city || '').slice(0, 100),
      details: String(body.details || '').slice(0, 4000), budget: String(body.budget || '').slice(0, 100),
    }));
  }
  if (parts[2] === 'orders' && parts[3]) {
    const orderId = decodeURIComponent(parts[3]);
    if (req.method === 'GET' && parts[4] === 'responses') return send(res, 200, await provider.responses(orderId, orderToken));
    if (parts[4] === 'chats' && parts[5] && parts[6] === 'messages') {
      const chatId = decodeURIComponent(parts[5]);
      if (req.method === 'GET') return send(res, 200, await provider.messages(orderId, orderToken, chatId));
      if (req.method === 'POST') { const body = await readBody(req, 64 * 1024); return send(res, 200, await provider.sendMessage(orderId, orderToken, chatId, body.text)); }
    }
  }
  return send(res, 404, { error: 'Не найдено' });
}

async function handlePartners(req, res, url) {
  if (url.pathname === '/v1/admin/partners') {
    market.checkAdmin(req);
    if (req.method === 'GET') return send(res, 200, { partners: market.listPartners(), stats: market.partnerStats() });
    if (req.method === 'PUT') return send(res, 200, market.savePartners((await readBody(req, 2 * 1024 * 1024)).partners));
  }
  if (req.method === 'GET' && url.pathname === '/v1/partners') {
    const q = (k) => url.searchParams.get(k);
    return send(res, 200, { partners: market.partnersFor({ city: q('city'), region: q('region'), category: q('category'), trade: q('trade') }) });
  }
  const event = url.pathname.match(/^\/v1\/partners\/([a-z0-9-]{2,40})\/events$/);
  if (req.method === 'POST' && event) return send(res, 200, market.recordEvent(event[1], (await readBody(req, 4096)).type, clientIP(req)));
  return send(res, 404, { error: 'Не найдено' });
}

// Сбой в фоне не рвёт ответы остальным. Неожиданная ошибка — перезапуск с чистого листа, но не из‑за полного диска: сервер вышел
// бы на тот же диск и падал бы по кругу.
process.on('unhandledRejection', (error) => console.error('[crash]', error));
process.on('uncaughtException', (error) => {
  console.error('[crash]', error);
  if (!['ENOSPC', 'EDQUOT', 'EIO'].includes(error?.code)) process.exit(1);
});
/** Продолжить прерванное перезапуском: сбой одного раздела не мешает серверу подняться. */
const wake = (name, fn) => { try { return fn(); } catch (error) { console.error(`[${name}] запуск`, error); return null; } };

const server = http.createServer((req, res) => {
  handle(req, res).catch((failure) => {
    const error = failure instanceof URIError ? new ApiError(400, 'Неверный адрес.') : failure; // «%E0%A4» в адресе
    const status = error instanceof ApiError ? error.status : 500;
    if (!(error instanceof ApiError)) console.error(error);
    logHidden(error);
    if (!res.headersSent) send(res, status, sectionNames(errorBody(error), req, appBuild(req)));
    else res.end();
  });
});
// ЮKassa autopay of plans: checked every hour.
// Очередь CAD после перезапуска, возврат кредитов при сбое обработчика, уборка старых заданий.
wake('cad', () => cad.start({ refund }));
// Вызовы ИИ, прерванные перезапуском: вернуть списанное — до приёма запросов.
try { const n = billing.recoverInterrupted(); if (n) console.log(`[billing] после перезапуска: возвращено незавершённых списаний — ${n}`); } catch (error) { console.error('[billing] recover', error.message); }
// Удаление данных, прерванное перезапуском, — закончить; адреса в журнале прежних версий — отпечатками.
erase.resume().then(() => billing.hideOldPlaces()).catch((error) => console.error('[erase] resume', error.message));
setInterval(() => payments.renewPlans().catch((error) => console.warn('[pay]', error.message)), 3_600_000).unref();
server.requestTimeout = 300_000;
server.headersTimeout = 60_000;
// Свободное соединение держим дольше, чем прокси перед сервером (Caddy — 2 минуты, nginx — минуту): иначе он изредка отправил
// бы запрос в соединение, которое сервер в ту же секунду закрыл, и человек увидел бы ошибку связи.
server.keepAliveTimeout = 130_000;
dexatel.look(); // WhatsApp: утверждён ли текст сообщения
// Живая связь «Гуляем вместе»: других постоянных соединений у сервера нет.
server.on('upgrade', (req, socket) => { socket.on('error', () => socket.destroy()); if (!together.upgrade(req, socket)) socket.destroy(); });
server.listen(config.port, config.host, () => console.log(`АртСтрой server on ${config.host}:${config.port}, AI: ${ai.activeProviders().join(', ') || 'нет ключей'}; pictures: ${imageEngines().map((e) => e.title).join(', ') || 'нет'}; hh.ru: ${hh.hhEnabled() ? 'настроен' : 'нет'}; Avito: ${avito.avitoEnabled() ? 'настроен' : 'нет'}`));
// «Дом снаружи»: вернуть в очередь сканы, прерванные перезапуском; уборка старых пакетов раз в 6 часов.
wake('house', () => houseScans.resume());
// Сметы, которые считались во время перезапуска: продолжить; нельзя — вернуть кредиты.
try { const r = smeta.resume(); if (r.resumed || r.refunded) console.log(`[smeta] после перезапуска: продолжено ${r.resumed}, возвращено ${r.refunded}`); } catch (error) { console.error('[smeta] resume', error.message); }
support.onErase((installId) => erase.run(installId, { memory: forgetAnswers }));
support.startPolling();
// Сборки на видеокарте: после перезапуска — продолжить; при сбое — вернуть кредиты.
photo3d.onFailure((job) => refund('photo3d', job.installId, job.ip || '', job.paid || 0, 0, undefined, { ref: job.id }));
wake('photo3d', () => photo3d.resume());
media.onFailure((job) => refund(job.kind, job.installId, job.ip || '', job.paid || 0, 0, undefined, { ref: job.id }));
wake('media', () => media.resume());
// Уборка по расписанию: сбой одной уборки (файл удалён параллельно и т. п.) не роняет сервер — ждёт следующего раза.
const every = (ms, name, fn) => setInterval(() => {
  try { Promise.resolve(fn()).catch((error) => console.warn(`[${name}]`, error.message)); } catch (error) { console.warn(`[${name}]`, error.message); }
}, ms).unref();
every(3_600_000, 'media', () => media.sweep());
every(6 * 3600_000, 'photo3d', () => photo3d.sweep());
every(6 * 3600_000, 'house-scans', () => houseScans.cleanup());
every(6 * 3600_000, 'model-shares', () => modelShares.enforceCap());
every(6 * 3600_000, 'walk-shares', () => walkShares.enforceCap());
every(6 * 3600_000, 'vote-shares', () => voteShares.enforceCap());
every(24 * 3600_000, 'shares', () => shares.cleanup());
every(24 * 3600_000, 'proposals', () => proposals.cleanup());
every(6 * 3600_000, 'proposals', () => proposals.enforceCap());
every(3 * 3600_000, 'crew', () => crew.sweep());
every(24 * 3600_000, 'objects', () => objectSync.cleanup(Date.now(), people.isWallet));
every(24 * 3600_000, 'tenders', () => tenders.cleanup());
every(6 * 3600_000, 'tender-pictures', () => tenders.capPictures());
every(24 * 3600_000, 'attest', () => attest.cleanup());
every(24 * 3600_000, 'support', () => support.cleanup());
every(24 * 3600_000, 'billing', () => billing.dropEmpty());
every(24 * 3600_000, 'reports', () => reports.cleanup());
server.once('listening', () => {
  const { cities, updatedAt } = house.pricesStatus();
  console.log(`[house] цены для сметы дома: ${cities ? `городов ${cities}, последний сбор ${String(updatedAt).slice(0, 10)}` : 'не собирались — считаем по ориентиру'}`);
});
if (attest.mode() !== 'off') server.once('listening', () => console.log(attest.startupLine()));
// Остановка и перезапуск: без обработчика SIGTERM обрывает процесс на полуслове, а в контейнере, где сервер — первый процесс,
// не доставляется вовсе. С ним балансы, счётчики и ключи дописывают обработчики 'exit' своих модулей.
for (const signal of ['SIGTERM', 'SIGINT']) process.once(signal, () => process.exit(0));
