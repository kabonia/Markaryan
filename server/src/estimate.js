// Market estimate for a design project: for every material and work — prices in the user's city (low / typical / high
// per unit), a product example and real sources found by web search (OpenRouter web plugin). Answers are cached
// for 7 days per city and item, so repeated estimates cost almost nothing.
import fs from 'node:fs';
import path from 'node:path';
import { config, hasHermesJson } from './config.js';
import * as hermes from './providers/hermes.js';
import { ApiError, request, readJSON, parseLooseJSON, mapLimit, addCost, outOfFunds, isOutOfFunds, checkBudget, markUnmetered, addUnmeteredEstimate } from './util.js';
import { PRICE_SEARCH_USD } from './pricing.js';
import { normalizePlace } from './market.js';
import { shopEstimate, unknownItems, preferredSites } from './shop-prices.js';
import { similarGoods, similarKey } from './similar.js';

const CACHE_DAYS = 7;
const BATCH = 5;
/** Replaced in tests. */
let ask = (city, items, opts) => askModel(city, items, opts);
export function setAsk(fn) { ask = fn || ((city, items, opts) => askModel(city, items, opts)); }
const cacheFile = () => path.join(config.dataDir, 'estimate-cache.json');
/**
 * Кэш цен — один объект в памяти на весь сервер (раньше файл разбирался дважды на каждый запрос, а параллельные
 * запросы затирали находки друг друга). На диск — в фоне, атомарно (tmp + rename), без записей старше 7 дней.
 */
let cacheMemo = null;
let cacheDir = null;
let cacheTimer = null;
const readCache = () => {
  if (cacheMemo && cacheDir === config.dataDir) return cacheMemo;
  cacheDir = config.dataDir;
  try { cacheMemo = JSON.parse(fs.readFileSync(cacheFile(), 'utf8')); } catch { cacheMemo = {}; }
  return cacheMemo;
};
const writeCache = () => {
  if (cacheTimer) return;
  const file = cacheFile();
  cacheTimer = setTimeout(() => {
    cacheTimer = null;
    const cutoff = Date.now() - CACHE_DAYS * 86_400_000;
    for (const [k, entry] of Object.entries(cacheMemo || {})) if (!(entry?.at > cutoff)) delete cacheMemo[k];
    const data = JSON.stringify(cacheMemo || {});
    fs.promises.mkdir(path.dirname(file), { recursive: true })
      .then(() => fs.promises.writeFile(`${file}.tmp`, data))
      .then(() => fs.promises.rename(`${file}.tmp`, file))
      .catch((error) => console.warn('[estimate] кэш цен не сохранился:', error.message));
  }, 1000);
  cacheTimer.unref?.();
};
/** Для тестов: забыть кэш в памяти. */
export function resetCache() { blockedSites.clear(); cacheMemo = null; cacheDir = null; if (cacheTimer) { clearTimeout(cacheTimer); cacheTimer = null; } }
const key = (city, item) => `${normalizePlace(city)}|${String(item.name).toLowerCase().trim()}|${String(item.unit || '').toLowerCase()}`;

const clean = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n);
const num = (v) => { const x = Number(String(v ?? '').replace(/\s/g, '').replace(',', '.')); return Number.isFinite(x) && x > 0 && x < 1e8 ? x : 0; };

// OpenRouter liveness check (10-minute cache): while the account accepts requests — web prices with links; otherwise — Hermes.
let orLiveCache = { at: 0, live: false, inFlight: null };
export function orAliveReset() { orLiveCache = { at: 0, live: false, inFlight: null }; }
async function orAlive() {
  if (Date.now() - orLiveCache.at < 10 * 60_000) return orLiveCache.live;
  if (!orLiveCache.inFlight) {
    orLiveCache.inFlight = (async () => {
      let live = false;
      try {
        const auth = { Authorization: `Bearer ${config.openrouter.apiKey}` };
        const res = await fetch(`${config.openrouter.base}/auth/balance`, { headers: auth, signal: AbortSignal.timeout(15_000) });
        if (res.ok) {
          const data = await res.json();
          const bal = Number(data?.data?.total_balance ?? 0);
          live = Number.isFinite(bal) && bal > 0;
        } else {
          // The proxy may not expose the balance endpoint: a cheap 1-token request decides.
          const probe = await fetch(`${config.openrouter.base}/chat/completions`, {
            method: 'POST',
            headers: { ...auth, 'Content-Type': 'application/json' },
            body: JSON.stringify({ model: config.openrouter.helperModels[0], messages: [{ role: 'user', content: '.' }], max_tokens: 1, ...noTraining() }),
            signal: AbortSignal.timeout(30_000),
          });
          live = probe.ok;
        }
      } catch { live = false; }
      orLiveCache = { at: Date.now(), live, inFlight: null };
      return live;
    })();
  }
  return orLiveCache.inFlight;
}

/**
 * Цена со страницы источника: число из ответа модели («от 1 469 до 2 490 ₽/м²», «599 ₽ за мешок 25 кг»), которое
 * попадает в вилку строки (от половины low до двух high) и ближе всего к typical. Нет такого числа («по прайсу
 * магазина», цена за другой товар) — undefined: ссылка цену не подтверждает.
 */
export function sourcePrice(value, low, typical, high) {
  const found = typeof value === 'number' ? [num(value)].filter(Boolean) : (String(value ?? '').match(/(?:\d{1,3}(?:[ \u00a0\u202f]\d{3})+|\d+)(?:[.,]\d+)?/g) || [])
    .map((m) => num(m.replace(/[ \u00a0\u202f]/g, ''))).filter(Boolean);
  const fits = found.filter((x) => x >= low / 2 && x <= high * 2);
  if (!fits.length) return undefined;
  return fits.reduce((best, x) => (Math.abs(x - typical) < Math.abs(best - typical) ? x : best));
}

/**
 * Keeps only sane numbers and real links. strict (сметы по документам): остаются только источники, у которых на
 * странице названа цена из вилки строки, — ссылка «для вида» цену не подтверждает, и строка уйдёт на перепроверку.
 */
export function sanitize(row, { strict = false } = {}) {
  let low = num(row.low), typical = num(row.typical), high = num(row.high);
  if (!typical) return null;
  if (!low || low > typical) low = typical;
  if (!high || high < typical) high = typical;
  const sources = (Array.isArray(row.sources) ? row.sources : []).map((s) => ({
    title: clean(s?.title, 80), url: clean(s?.url, 300), price: sourcePrice(s?.price, low, typical, high),
  })).filter((s) => /^https?:\/\/\S+$/.test(s.url) && (!strict || s.price)).slice(0, 4);
  return { name: clean(row.name, 120), unit: clean(row.unit, 20), quantity: num(row.quantity), low, typical, high,
    example: clean(row.example, 140), kind: row.kind === 'work' ? 'work' : 'material', sources };
}

const sameName = (a, b) => {
  const norm = (v) => String(v ?? '').toLowerCase().replace(/ё/g, 'е').replace(/[^a-zа-я0-9]+/g, ' ').trim();
  const x = norm(a), y = norm(b);
  return Boolean(x) && Boolean(y) && (x === y || x.startsWith(y) || y.startsWith(x));
};

/**
 * Ответ модели → по одной строке на каждую позицию запроса, в порядке запроса; чего модель не вернула — undefined
 * (такая позиция ищется повторно, а не получает цену соседней). Сначала по номеру n из ответа, потом по названию;
 * по месту в списке — только когда модель вернула ровно столько строк, сколько спрашивали, и номеров не дала.
 */
export function alignRows(items, rows) {
  const list = (Array.isArray(rows) ? rows : []).filter((r) => r && typeof r === 'object');
  const out = new Array(items.length).fill(undefined);
  const used = new Set();
  const numbered = list.filter((r) => Number.isInteger(Number(r.n)) && Number(r.n) >= 1 && Number(r.n) <= items.length);
  const unique = new Set(numbered.map((r) => Number(r.n)));
  if (numbered.length && unique.size === numbered.length) {
    for (const r of numbered) { out[Number(r.n) - 1] = r; used.add(r); }
  }
  const rest = list.filter((r) => !used.has(r));
  if (!used.size && rest.length === items.length && rest.every((r) => r.n === undefined || r.n === null)) {
    return rest;
  }
  for (const r of rest) {
    const i = items.findIndex((it, k) => out[k] === undefined && sameName(it.name, r.name));
    if (i >= 0) out[i] = r;
  }
  return out;
}

/** OPENROUTER_DATA_COLLECTION=deny: только провайдеры, которые не хранят запросы и не учатся на них. */
const noTraining = () => (config.openrouter.dataCollection === 'deny' ? { provider: { data_collection: 'deny' } } : {});

/** Поставщик для моделей без встроенного поиска: по цене, но только из тех, кто отвечает быстро (90 % запросов). */
export const FAST_CHEAP = { sort: 'price', preferred_min_throughput: { p90: 40 }, preferred_max_latency: { p90: 3 } };

/** Запасная модель поиска цен: другой поставщик, чтобы сбой одного не оставлял смету без цен. PRICE_FALLBACK_MODEL=off — без запасной. */
export function fallbackModel(primary) {
  const env = String(process.env.PRICE_FALLBACK_MODEL || '').trim();
  if (env.toLowerCase() === 'off') return '';
  const helper = config.openrouter.helperModels[0] || 'anthropic/claude-haiku-5.5';
  const other = env || (/^anthropic\//.test(primary) ? 'deepseek/deepseek-v4.1-flash-1017' : helper);
  return other === primary ? '' : other;
}

/**
 * Запрос поиска цен: инструкция и сообщение. Город — и в самом сообщении: поиск Exa (модели без встроенного поиска) ищет
 * по тексту сообщения, а не по инструкции, и без города находил общероссийские справочники вместо магазинов города
 * (замер 14.12.2026). Тем же запросом меряет модели scripts/ai-eval.mjs.
 */
export function pricePrompt(city, items, opts = {}) {
  const list = items.map((it, i) => `${i + 1}. [${it.kind === 'work' ? 'работа' : 'материал'}] ${it.name}${it.amount ? ` — ${it.amount}` : ''}${it.unit ? ` (ед.: ${it.unit})` : ''}${it.quantity ? `, количество ${it.quantity}` : ''}${it.hint ? ` — ВНИМАНИЕ: ${it.hint}` : ''}`).join('\n');
  const unitRule = 'Цена строго за указанную единицу (если продавец даёт за другую — пересчитай: за упаковку → за м², за мешок → за кг и т.д.). Для работ — только стоимость труда без материалов, если не сказано иначе.';
  const webSystem = `Ты сметчик. Найди в интернете актуальные цены в рублях в городе ${city} (или ближайшем крупном городе региона).
Для каждой позиции: цена за единицу — low (дёшево), typical (обычная рыночная), high (дорого); единица измерения; количество (возьми из запроса или вычисли из описания);
пример конкретного товара или исполнителя (для материалов — марка/модель); 1–3 источника с прямыми ссылками на страницы с ценой (магазины, маркетплейсы, прайсы мастеров) — сначала продавцы и мастера города ${city}.
Не выдумывай ссылки и цены; отбрасывай акции «−70%», «от 1 ₽» и прошлые годы. В sources — только страницы, где названа цена именно этой позиции; price — число: цена за единицу с этой страницы. Нет такой страницы — sources пустой.
${unitRule}${opts.strict ? '\nМинимум 2 независимых источников на позицию; typical — медиана реальных предложений города, а не минимальная цена.' : ''}
Ответ — только JSON: {"items":[{"n","name","kind":"material|work","unit","quantity","low","typical","high","example","sources":[{"title","url","price"}]}]}; n — номер позиции из запроса. Верни каждую позицию запроса один раз, в том же порядке.`;
  return { system: webSystem, content: `Город: ${city}. Цены в магазинах и у мастеров города ${city}.\n${list}`, list, unitRule };
}

/** Сайты, которые поиск открыть не может (узнали из его отказа): в фильтр больше не ставим — до перезапуска. */
const blockedSites = new Set();

async function askModel(city, items, opts = {}) {
  const { apiKey, base, helperModels } = config.openrouter;
  // «quality» (estimates from documents): a strong model and more sources per line.
  const primary = opts.model || helperModels[0] || 'anthropic/claude-haiku-5.5';
  // Свой запрос (opts.prompt) — у сравнения магазинов: другие слова и другой ответ, остальное то же.
  const { system: webSystem, content, list, unitRule } = opts.prompt || pricePrompt(city, items, opts);
  // Hermes: цены из знания рынка (батч ~1 мин, без лимита 300 с на веб-агента); веб с ссылками — путь OpenRouter.
  const knowledgeSystem = `Ты сметчик. Оцени актуальные рыночные цены в рублях в городе ${city} (или ближайшем крупном городе региона) на текущий год по своему знанию рынка — без веб-поиска.
Для каждой позиции: цена за единицу — low (дёшево), typical (обычная рыночная), high (дорого); единица измерения; количество (возьми из запроса или вычисли из описания);
пример конкретного товара или исполнителя (марка/тип). Ссылки не нужны — поле sources оставь пустым.
${unitRule}${opts.strict ? '\ntypical — реалистичная рыночная медиана города, а не минимальная цена.' : ''}
Ответ — только JSON: {"items":[{"n","name","kind":"material|work","unit","quantity","low","typical","high","example","sources":[]}]}; n — номер позиции из запроса. Верни каждую позицию запроса один раз, в том же порядке.`;
  // Money on OpenRouter — web prices with links; otherwise — market knowledge via Hermes.
  // webOnly (the weekly price collection): real offers with links or nothing — never prices «from memory».
  const useHermes = !opts.webOnly && (opts.hermes === true || (hasHermesJson() && !(await orAlive())));
  const system = useHermes ? knowledgeSystem : webSystem;
  // Hermes (профиль smeta-json): цены из знания рынка; при сбое — OpenRouter (веб, если живой).
  if (useHermes) {
    markUnmetered(); addUnmeteredEstimate('hermes');
    try {
      const result = await hermes.json({ system, messages: [{ role: 'user', text: list }], maxTokens: 8_000, timeoutMs: 420_000 });
      const rows = Array.isArray(result) ? result : result?.items;
      if (Array.isArray(rows) && rows.length) return alignRows(items, rows.filter((it) => it && it.name));
      console.warn(`[estimate] hermes prices: пустой или неверный ответ: ${JSON.stringify(result).slice(0, 200)}`);
    } catch (error) { console.warn(`[estimate] hermes prices failed: ${error.message}`); }
  }
  if (!apiKey) throw new ApiError(503, 'ИИ не настроен на сервере.');
  // Искать только на этих сайтах (сравнение магазинов): тогда у всех позиций одни и те же магазины.
  let sites = (opts.sites || []).map(([, site]) => site).filter((site) => !blockedSites.has(site));
  const once = async (slug) => {
    // Модели не Anthropic OpenRouter раздаёт десяткам поставщиков, по цене и скорости они расходятся в разы (замер
    // 14.12.2026: от $0,03/0,26 до $0,6/2,4 за млн токенов; один держал пачку 15 с и вернул ошибку). Берём самого
    // дешёвого из быстрых: медленные и перегруженные уходят в конец списка, но остаются запасными. Anthropic не
    // трогаем: встроенный поиск есть не у всех его поставщиков.
    const provider = { ...(noTraining().provider || {}), ...(/^anthropic\//.test(slug) ? {} : FAST_CHEAP) };
    const response = await request(`${base}/chat/completions`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ model: `${slug}:online`, messages: [{ role: 'system', content: system }, { role: 'user', content }],
        // Думающие модели тратят токены ответа на рассуждение: короткое рассуждение и запас 10 000,
        // чтобы JSON с ценами не обрывался на середине (обрыв — повтор и двойной расход).
        max_tokens: opts.maxTokens || 10_000, reasoning: { effort: 'low', exclude: true }, ...(Object.keys(provider).length ? { provider } : {}),
        plugins: [{ id: 'web', max_results: opts.maxResults || 5, ...(sites.length ? { include_domains: sites } : {}) }], usage: { include: true } }),
    }, 240_000);
    const body = await readJSON(response);
    addCost(body?.usage);
    if (response.status === 402) throw outOfFunds('OpenRouter: на счёте закончились кредиты. Пополните баланс.');
    if (response.status === 403 && /limit/i.test(body?.error?.message || '')) throw outOfFunds('OpenRouter: ключ сервера исчерпал свой лимит расходов.');
    const reason = sites.length ? JSON.stringify(body?.error || body?.choices?.[0]?.error || '') : '';
    const refused = sites.filter((site) => reason.includes(site));
    if (refused.length || (sites.length && response.status === 400)) {
      // Поиск не принял сайт из фильтра: названные больше не спрашиваем; не назвал — этот запрос идёт без фильтра.
      for (const site of refused) blockedSites.add(site);
      sites = refused.length ? sites.filter((site) => !refused.includes(site)) : [];
      return once(slug);
    }
    if (!response.ok) throw new ApiError(502, 'Поиск цен не ответил. Попробуйте позже.', { retryable: true });
    const choice = body?.choices?.[0];
    const text = choice?.message?.content ?? '';
    // Оборванный ответ: целые строки остаются (каждая — по своему номеру), недостающие уйдут на повторный поиск.
    if (choice?.finish_reason === 'length') console.warn(`[estimate] ответ с ценами оборван по длине (${slug}, позиций ${items.length})`);
    const parsed = parseLooseJSON(text);
    return alignRows(items, Array.isArray(parsed?.items) ? parsed.items : Array.isArray(parsed) ? parsed : []);
  };
  try {
    return await once(primary);
  } catch (error) {
    // Нет денег — запасная модель не поможет; иначе один раз пробуем другого поставщика (сбой, таймаут, не JSON).
    const spare = opts.fallbackModel === undefined ? fallbackModel(primary) : opts.fallbackModel;
    if (isOutOfFunds(error) || !spare || spare === primary) throw error;
    console.warn(`[estimate] ${primary}: ${error.message} — пробуем ${spare}`);
    checkBudget(PRICE_SEARCH_USD);
    return once(spare);
  }
}

/** Сколько позиций придётся искать (нет свежей цены в кэше или есть уточнение) — по ним считается цена задачи. */
export function missingCount(body, opts = {}) {
  const city = clean(body?.city, 60) || 'Москва';
  const items = (Array.isArray(body?.items) ? body.items : []).slice(0, Math.min(Number(body?.maxItems) || 40, 200))
    .map((it) => ({ name: clean(it?.name, 200), amount: clean(it?.amount, 60), unit: clean(it?.unit, 20), hint: clean(it?.hint, 300) })).filter((it) => it.name);
  const cache = readCache();
  const fresh = (entry) => entry && Date.now() - entry.at < CACHE_DAYS * 86_400_000;
  if (body?.shops === true) return unknownItems(city, items, cache, fresh).length;
  if (body?.similar === true) return items.length && (body.again === true || !fresh(cache[similarKey(city, items[0])])) ? 1 : 0;
  return items.filter((it) => it.hint || !fresh(cache[`${opts.cacheTag || ''}${key(city, it)}`])).length;
}

export async function priceEstimate(body, opts = {}) {
  const city = clean(body?.city, 60) || 'Москва';
  const items = (Array.isArray(body?.items) ? body.items : []).slice(0, Math.min(Number(body?.maxItems) || 40, 200)).map((it) => ({
    name: clean(it?.name, 200), amount: clean(it?.amount, 60), unit: clean(it?.unit, 20), quantity: num(it?.quantity), kind: it?.kind === 'work' ? 'work' : 'material',
    hint: clean(it?.hint, 300),
  })).filter((it) => it.name);
  // The quality search keeps its own cache: quick estimates must not reuse it and vice versa; a hint means «search again».
  const keyOf = (it) => `${opts.cacheTag || ''}${key(city, it)}`;
  const fresh = (entry) => entry && Date.now() - entry.at < CACHE_DAYS * 86_400_000;
  if (!items.length) throw new ApiError(400, 'Нет позиций для сметы.');

  const cache = readCache();
  // «Сравнить магазины»: у каждой позиции — цены разных магазинов города. Цены «по памяти» (Hermes) здесь не нужны.
  if (body?.shops === true) {
    const rows = await shopEstimate({ city, items, prefer: preferredSites(body.prefer), cache, fresh, save: writeCache,
      ask: (batch, options) => ask(city, batch, { ...opts, ...options, webOnly: true, maxResults: 10, maxTokens: 14_000 }) });
    return { city, updatedAt: new Date().toISOString().replace(/\.\d+Z$/, 'Z'), items: rows };
  }
  // «Найти такую же»: одна вещь, карточки похожих товаров с размерами.
  if (body?.similar === true) {
    const rows = await similarGoods({ city, item: items[0], again: body.again === true, cache, fresh, save: writeCache,
      ask: (batch, options) => ask(city, batch, { ...opts, ...options, webOnly: true, maxResults: 10, maxTokens: 8_000 }) });
    // Из памяти — с датой того поиска: «Цены от …» не обещают сегодняшних.
    return { city, updatedAt: new Date(cache[similarKey(city, items[0])].at).toISOString().replace(/\.\d+Z$/, 'Z'), items: rows };
  }
  const missing = items.filter((it) => it.hint || !fresh(cache[keyOf(it)]));
  if (missing.length) {
    // Small batches in parallel: a long list makes the web-search model answer with prose instead of JSON.
    // A batch that fails twice only leaves its lines without a price; the rest of the estimate still comes back.
    const batches = [];
    // Hermes-агент ищет по каждой позиции: мелкие батчи стабильнее и быстрее (250–430 с батч по 5).
    let useHermes = !opts.webOnly && hasHermesJson() && !(await orAlive());
    let size = opts.batch || BATCH;
    if (useHermes) size = Math.min(size, 4); // Hermes без веба: батч до 4 позиций ≈ 1 мин
    for (let i = 0; i < missing.length; i += size) batches.push(missing.slice(i, i + size));
    const errors = [];
    // No money: the remaining batches are not even sent (each would fail the same way).
    const tryAsk = async (batch) => {
      if (errors.some(isOutOfFunds) && !useHermes) return [];
      try {
        // Потолок задачи: следующий поиск не помещается в бюджет (его принесли кредиты задачи) — дальше не ищем,
        // дальше не ищем; найденное остаётся, остальные строки — без цены.
        if (!useHermes) checkBudget(PRICE_SEARCH_USD);
        return await ask(city, batch, useHermes ? { ...opts, hermes: true } : opts);
      } catch (error) {
        // Funds ran out mid-run: drop the «OpenRouter is alive» cache, the rest goes via Hermes.
        if (isOutOfFunds(error) && hasHermesJson() && !opts.webOnly) { orAliveReset(); useHermes = true; }
        errors.push(error);
        return [];
      }
    };
    let priced = 0;
    const left = [];
    const keep = (batch, found) => batch.forEach((it, i) => {
      const row = found[i] && sanitize({ ...found[i], name: it.name, kind: it.kind, quantity: it.quantity || found[i].quantity }, { strict: Boolean(opts.strict) });
      if (row) { cache[keyOf(it)] = { at: Date.now(), row }; priced += 1; } else left.push(it);
    });
    (await mapLimit(batches, useHermes ? 1 : 6, tryAsk)).forEach((found, b) => keep(batches[b], found));
    // Second pass: every line still without a price on its own — a single item is found far more reliably.
    // opts.retryBatch (смета по документам — 2): повтор парами, вдвое меньше запросов на строки, не найденные пачкой.
    const retry = left.splice(0, left.length);
    const again = [];
    const pair = useHermes ? 1 : Math.min(Math.max(Number(opts.retryBatch) || 1, 1), 4);
    for (let i = 0; i < retry.length; i += pair) again.push(retry.slice(i, i + pair));
    (await mapLimit(again, useHermes ? 1 : 8, tryAsk)).forEach((found, i) => keep(again[i], found));
    if (priced) writeCache();
    // What was found stays in the cache (a rerun does not pay for it again); the estimate itself stops, no empty lines.
    const broke = errors.find(isOutOfFunds);
    if (broke) throw broke;
    if (priced) { /* saved above */ } else if (!items.some((it) => fresh(cache[keyOf(it)]))) throw errors.find((e) => e instanceof ApiError) || new ApiError(502, 'Поиск цен не ответил. Попробуйте позже.', { retryable: true });
  }
  const rows = items.map((it) => {
    const cached = cache[keyOf(it)]?.row;
    if (!cached) return { name: it.name, kind: it.kind, unit: it.unit, quantity: it.quantity, missing: true };
    return { ...cached, quantity: it.quantity || cached.quantity };
  });
  return { city, updatedAt: new Date().toISOString().replace(/\.\d+Z$/, 'Z'), items: rows };
}
