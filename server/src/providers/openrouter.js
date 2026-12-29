// OpenRouter: one key for Claude, GPT and Gemini through an OpenAI-compatible API.
// The first model in OPENROUTER_MODELS answers; when it fails (outage, rate limit, refusal) OpenRouter itself
// tries the next ones. Docs: https://openrouter.ai/docs (chat completions, structured outputs, model fallbacks).
// Any other OpenAI-compatible gateway works too: set OPENROUTER_BASE; OpenRouter-only fields are then left out.
import fs from 'node:fs';
import path from 'node:path';
import { config } from '../config.js';
import { writeWhole } from '../files.js';
import { ApiError, request, readJSON, readSSE, parseLooseJSON, addCost, addWaste, outOfFunds, isOutOfFunds, budgetLeft } from '../util.js';

const url = () => `${config.openrouter.base}/chat/completions`;
export const isOpenRouter = () => {
  try { return /(^|\.)openrouter\.ai$/.test(new URL(config.openrouter.base).hostname); } catch { return false; }
};
const headers = () => ({ Authorization: `Bearer ${config.openrouter.apiKey}`, 'Content-Type': 'application/json' });

function toMessages(system, messages, cachePrefix = 0) {
  const cut = Number(cachePrefix) || 0;
  // Постоянное начало системной подсказки (правила, общие инструменты) — отдельным куском с cache_control:
  // Claude кэширует его, и следующие вызовы быстрее и дешевле. Остальные модели такой кусок просто читают. Срок — час: пять
  // минут (по умолчанию) между вопросами проходят почти всегда.
  const result = !system ? [] : cut > 0 && cut < system.length
    ? [{ role: 'system', content: [
      { type: 'text', text: system.slice(0, cut), cache_control: { type: 'ephemeral', ttl: '1h' } },
      { type: 'text', text: system.slice(cut) },
    ] }]
    : [{ role: 'system', content: system }];
  for (const message of messages) {
    const role = message.role === 'assistant' ? 'assistant' : 'user';
    if (message.image && role === 'user') {
      // Text first, then the picture (OpenRouter's advice for image inputs).
      result.push({ role, content: [
        { type: 'text', text: message.text || '(без текста)' },
        { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${message.image}` } },
      ] });
    } else {
      result.push({ role, content: message.text || '(без текста)' });
    }
  }
  return result;
}

function failure(status, body) {
  const message = body?.error?.message || body?.message || body?.raw || '';
  if (status === 401) return new ApiError(502, 'OpenRouter: ключ не подошёл. Проверьте OPENROUTER_API_KEY на сервере.');
  if (status === 402) return outOfFunds('OpenRouter: на счёте закончились кредиты. Пополните баланс.');
  if (status === 403 && /limit/i.test(message)) return outOfFunds('OpenRouter: ключ сервера исчерпал свой лимит расходов.');
  if (status === 403) return new ApiError(502, `OpenRouter отклонил запрос${message ? `: ${message}` : ''}.`);
  if (status === 429) return new ApiError(429, 'ИИ занят: слишком много запросов. Подождите минуту.', { retryable: true });
  if (status === 408 || status >= 500) return new ApiError(502, `ИИ временно недоступен (${status}). Попробуйте через минуту.`, { retryable: true });
  return new ApiError(502, `OpenRouter: ${message || `ошибка ${status}`}`);
}

const DESIGN_TITLES = {
  'anthropic/claude-opus-5.5': 'Claude Opus 5.5',
  'anthropic/claude-sonnet-5.5': 'Claude Sonnet 5.5',
  'openai/gpt-6.2-astra': 'GPT‑6.2 Astra',
  'google/gemini-4-carbon': 'Gemini 4 Carbon',
};

/** Models the app may choose for the concept and the layout (only with OpenRouter itself, whose ids they are). */
export function designChoices() {
  if (!config.openrouter.apiKey || !isOpenRouter()) return [];
  return config.openrouter.designChoices.map((id) => ({ id, title: DESIGN_TITLES[id] || id }));
}

/** Эту модель можно спросить: на OpenRouter — любую, на другом шлюзе — только из его списка. */
export const offers = (model) => Boolean(config.openrouter.apiKey) && (isOpenRouter() || config.openrouter.models.includes(model));

/**
 * Models in the order to try: the one the app picked (one of the configured models, or of the design choices on
 * OpenRouter) first, then the configured chain. OpenRouter takes up to three fallbacks; anything else is ignored.
 */
export function modelOrder(requested, anyModel = false) {
  const configured = config.openrouter.models;
  // anyModel: the server itself picked the model (an estimate stage), not the app — any OpenRouter model is fine.
  const allowed = typeof requested === 'string' && requested.includes('/')
    && (configured.includes(requested) || (isOpenRouter() && (anyModel || config.openrouter.designChoices.includes(requested))));
  return (allowed ? [requested, ...configured.filter((model) => model !== requested)] : configured).slice(0, 4);
}

/**
 * Common request body. All four flagship models think before answering (reasoning cannot be switched off),
 * so the reply gets its own budget on top of the reasoning; the reasoning text itself is not sent back.
 * `exact` — модель и размышление выбрала сама задача (чтение снимков, photo-tools.js): без общей цепочки и OPENROUTER_EFFORT.
 */
function body({ system, messages, maxTokens, effort, requireParameters = false, model, tier, anyModel = false, cachePrefix = 0, exact = false }) {
  const helper = tier === 'helper' && config.openrouter.helperModels.length > 0;
  // Голосовой помощник: свои быстрые модели и своё (низкое) размышление — ответ голосом ждут, общий OPENROUTER_EFFORT не действует.
  const assistant = tier === 'assistant' && config.openrouter.assistantModels.length > 0;
  const [primary, ...fallbacks] = exact ? [model] : assistant ? config.openrouter.assistantModels : helper ? config.openrouter.helperModels : modelOrder(model, anyModel);
  const result = {
    model: primary,
    messages: toMessages(system, messages, isOpenRouter() && /^anthropic\//.test(primary || '') ? cachePrefix : 0),
    // The helper is a small, cheap model: no large reasoning budget on top of the answer.
    max_tokens: helper || assistant
      ? Math.min(4_000, Math.max(300, Number(maxTokens) || 1_200) + 1_000)
      : Math.min(64_000, Math.max(1_000, Number(maxTokens) || 2_000) + 16_000),
  };
  if (isOpenRouter()) {
    if (fallbacks.length) result.models = fallbacks.slice(0, 3);
    result.usage = { include: true }; // the answer carries its price: estimates count what they spend
    result.reasoning = { effort: exact ? effort : assistant ? (config.openrouter.assistantEffort || effort) : (config.openrouter.effort || effort), exclude: true };
    const provider = {};
    if (requireParameters) provider.require_parameters = true; // only endpoints that really enforce the JSON schema
    if (config.openrouter.dataCollection === 'deny') provider.data_collection = 'deny';
    if (Object.keys(provider).length) result.provider = provider;
  }
  return result;
}

// ---------- потолок расходов одного вызова ----------
// Цены моделей ($ за токен) — из списка моделей OpenRouter, раз в 12 часов (копия на диске на случай перезапуска).
// Подорожала модель — потолок сам станет строже: вызов не выйдет дороже бюджета, который дали его кредиты.
const pricesFile = () => path.join(config.dataDir, 'model-prices.json');
/** Повышенная цена длинного запроса начинается не раньше этого, а сервер таких длинных не шлёт (текст — до 120 тысяч знаков). */
const LONG_PROMPT = 100_000;
/** Модель без цены в списке считаем дорогой. */
const UNKNOWN_PRICE = { prompt: 10e-6, completion: 50e-6 };
let modelPrices = {};
try { modelPrices = JSON.parse(fs.readFileSync(pricesFile(), 'utf8')).prices || {}; } catch { /* ещё не скачаны */ }

export async function refreshPrices() {
  if (!isOpenRouter()) return 0;
  const response = await request(`${config.openrouter.base}/models`, { headers: { Accept: 'application/json' } }, 30_000);
  const list = (await readJSON(response))?.data;
  if (!response.ok || !Array.isArray(list) || list.length < 10) return 0;
  const prices = {};
  for (const m of list) {
    const p = m?.pricing || {};
    const over = (Array.isArray(p.overrides) ? p.overrides : []).filter((o) => !(Number(o?.min_prompt_tokens) >= LONG_PROMPT));
    // Цена меняется с длиной запроса: берём самую высокую.
    const max = (key) => Math.max(Number(p[key]) || 0, ...over.map((o) => Number(o?.[key]) || 0));
    prices[m.id] = { prompt: max('prompt'), completion: Math.max(max('completion'), Number(p.internal_reasoning) || 0), request: Number(p.request) || 0 };
  }
  modelPrices = prices;
  fs.mkdirSync(config.dataDir, { recursive: true });
  writeWhole(pricesFile(), { at: new Date().toISOString(), prices });
  return list.length;
}
if (process.env.NODE_ENV !== 'test') {
  refreshPrices().catch((error) => console.warn('[openrouter] цены моделей:', error.message));
  setInterval(() => refreshPrices().catch(() => {}), 12 * 3_600_000).unref();
}
export const modelPrice = (id) => modelPrices[id] || UNKNOWN_PRICE;
/** Для тестов. */
export function setModelPrices(prices) { modelPrices = prices || {}; }

/** Снимок 1568×1176, как шлёт приложение: у Claude — клетка 28×28 точек на токен, у GPT чуть меньше. */
const IMAGE_TOKENS = 2_400;
/** Токены запроса с запасом: русский текст ≈ 2,5 знака на токен, картинка — IMAGE_TOKENS. */
function inputTokens(messages, extraChars = 0) {
  let chars = extraChars, images = 0;
  for (const m of messages || []) {
    if (typeof m.content === 'string') chars += m.content.length;
    else for (const part of m.content || []) { if (part?.type === 'text') chars += String(part.text || '').length; else images += 1; }
  }
  return Math.ceil(chars / 2.5) + images * IMAGE_TOKENS;
}

/** Модель заметно дороже основной: оплаченный вызов ей не отдаём. */
const dearer = (id, main) => {
  const p = modelPrice(id), base = modelPrice(main);
  return p.prompt > base.prompt * 1.25 || p.completion > base.completion * 1.25;
};

/**
 * Укладывает вызов в бюджет: убирает запасные модели заметно дороже основной, ограничивает длину ответа (max_tokens)
 * так, чтобы даже самая дорогая из оставшихся моделей не вышла за остаток бюджета. Не помещается и короткий ответ —
 * отказ до вызова (ничего не потрачено).
 */
export function capToBudget(payload, { minOut = 600, extraChars = 0 } = {}) {
  const left = budgetLeft();
  if (left === Infinity) return payload;
  if (payload.models) {
    payload.models = payload.models.filter((id) => !dearer(id, payload.model));
    if (!payload.models.length) delete payload.models;
  }
  const worst = [payload.model, ...(payload.models || [])].map(modelPrice)
    .reduce((a, b) => ({ prompt: Math.max(a.prompt, b.prompt), completion: Math.max(a.completion, b.completion), request: Math.max(a.request || 0, b.request || 0) }));
  const inputCost = inputTokens(payload.messages, extraChars) * worst.prompt + (worst.request || 0);
  const room = Math.floor((left - inputCost) / Math.max(worst.completion, 1e-9));
  if (room < minOut) {
    const error = new ApiError(413, 'Запрос получился слишком большим для одной операции — сократите текст или число фото и попробуйте ещё раз.');
    error.budget = true;
    throw error;
  }
  payload.max_tokens = Math.min(payload.max_tokens, room);
  return payload;
}

/** Strict JSON schema (OpenAI style): every object closed and every property required. */
export function strictSchema(schema) {
  if (Array.isArray(schema)) return schema.map(strictSchema);
  if (!schema || typeof schema !== 'object') return schema;
  const copy = {};
  for (const [key, value] of Object.entries(schema)) {
    copy[key] = key === 'properties' && value && typeof value === 'object'
      ? Object.fromEntries(Object.entries(value).map(([name, property]) => [name, strictSchema(property)]))
      : strictSchema(value);
  }
  if (copy.type === 'object' && copy.properties) {
    copy.additionalProperties = false;
    copy.required = Object.keys(copy.properties);
  }
  return copy;
}

export async function chat({ system, messages, maxTokens = 2000, onDelta, tier }) {
  const payload = capToBudget({ ...body({ system, messages, maxTokens, effort: tier === 'helper' ? 'low' : 'medium', tier }), stream: Boolean(onDelta) }, { minOut: tier === 'helper' ? 200 : 400 });
  const response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(payload) });
  if (!response.ok) throw failure(response.status, await readJSON(response));
  // Пустой ответ — сбой: сработает запасной поставщик, а не сработает — кредиты вернутся.
  const said = (text) => { if (!String(text ?? '').trim()) throw new ApiError(502, 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true }); return text; };
  if (!onDelta) { const result = await readJSON(response); addCost(result?.usage); return said(result?.choices?.[0]?.message?.content); }
  let full = '';
  await readSSE(response, (data) => {
    if (data === '[DONE]') return false;
    let event;
    try { event = JSON.parse(data); } catch { return true; } // keep-alive comments and partial lines
    if (event?.error) {
      // The model broke off after the headers were sent (OpenRouter sends an error event).
      const error = new ApiError(502, 'ИИ прервал ответ. Попробуйте ещё раз.', { retryable: true });
      error.streamStarted = full.length > 0;
      throw error;
    }
    if (event?.usage) addCost(event.usage);
    const delta = event?.choices?.[0]?.delta?.content;
    if (delta) { full += delta; onDelta(delta); }
    return true;
  });
  return said(full);
}

/**
 * Structured answer: the JSON schema is enforced by the model; if a route rejects the schema, plain JSON is repaired.
 * `model` — the model the app picked (see modelOrder); `meta.model` receives the model that really answered,
 * `meta.truncated` — the answer hit the length limit: its tail is lost, although the repaired JSON looks whole.
 * `spare` — { model, effort… }: свой запасной у задачи — другим запросом, потому что размышление у него своё; ответил он — `meta.spare`.
 */
export async function json({ spare, ...ask }) {
  if (!spare) return structured(ask);
  try {
    return await structured({ ...ask, loose: false });
  } catch (error) {
    if (isOutOfFunds(error)) throw error;
    console.warn(`[openrouter] ${ask.model} failed: ${error.message}`);
    if (ask.meta) ask.meta.spare = true;
    return structured({ ...ask, ...spare });
  }
}

async function structured({ system, messages, schema, name = 'result', maxTokens = 8000, model, meta, timeoutMs, effort = 'high', anyModel = false, tier, cachePrefix = 0, exact = false, partial = false, loose = true }) {
  const strictSystem = `${system}\n\nОтветь ТОЛЬКО одним JSON‑объектом по схеме, без текста вокруг.`;
  const schemaChars = JSON.stringify(schema || {}).length;
  // Короткий ответ голосового помощника: хватает и 600 токенов.
  const minOut = tier === 'assistant' ? 600 : 1_000;
  const strict = capToBudget({
    ...body({ system: strictSystem, messages, maxTokens, effort, requireParameters: true, model, anyModel, tier, cachePrefix, exact }),
    response_format: { type: 'json_schema', json_schema: { name, strict: true, schema: strictSchema(schema) } },
  }, { minOut, extraChars: schemaChars });
  let response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(strict) }, timeoutMs);
  if (response.status === 400 && loose) {
    await readJSON(response);
    const plain = capToBudget({ ...body({ system: strictSystem, messages, maxTokens, effort, model, anyModel, tier, cachePrefix, exact }), response_format: { type: 'json_object' } }, { minOut, extraChars: schemaChars });
    response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(plain) }, timeoutMs);
  }
  const result = await readJSON(response);
  if (!response.ok) throw failure(response.status, result);
  addCost(result?.usage);
  if (meta && typeof result?.model === 'string') meta.model = result.model;
  const choice = result?.choices?.[0];
  const content = choice?.message?.content;
  // Claude 5.6 так заканчивает ответ, который не удержался в схеме. А чтению снимков не годится и оборванный: список точек или
  // строк без хвоста выглядел бы готовым (`partial` — оборванный годится: о нём скажет `meta.truncated`).
  const whole = (choice?.finish_reason ?? 'stop') === 'stop' || (partial && choice.finish_reason === 'length');
  const broken = choice?.native_finish_reason === 'schema_enforcement_failed' || (exact && !whole);
  if (!content || broken) {
    throw new ApiError(502, broken || choice?.finish_reason === 'length' ? 'ИИ не успел ответить полностью. Попробуйте ещё раз.' : 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true });
  }
  if (meta) meta.truncated = choice.finish_reason === 'length';
  return parseLooseJSON(content);
}

// ---------- ответ Ники: потоком, с близнецом и запасной моделью ----------
// Человек ждёт у телефона. Первого слова нет дольше ASSISTANT_TWIN_MS (обычно оно приходит за 2–3 с) — рядом уходит такой же запрос
// той же модели мимо молчащего поставщика, ещё через столько же — запасной модели. Отвечает тот, кто заговорил первым, остальные
// прерываются за счёт сервера. Отказ, обрыв или испорченный ответ — следующая попытка сразу: обрубок человеку не уходит.

/** Запросов на один ответ: модель, близнец, запасная. */
const STARTS = 3;
/** Кто отвечал последним в этом разговоре (session): близнец идёт мимо него. */
const lastProvider = new Map();
const isClaude = (model) => /^anthropic\//.test(model || '');
/** Поставщики для ответа голосом: медленные — в конец списка. У Claude их несколько и цена одна, другие модели раздают десятки — берём дешёвого из быстрых. */
const quickProvider = (model) => (isClaude(model) ? { preferred_max_latency: { p90: 3 } }
  : { sort: 'price', preferred_min_throughput: { p90: 40 }, preferred_max_latency: { p90: 1 } });

/**
 * Тело запроса к модели `model` — одной: с запасными рядом OpenRouter заменил бы её и просто за медлительность. `session` — вопросы этого
 * разговора к одному поставщику (кэш подсказки лежит у него), `avoid` — мимо какого идти.
 */
function quickBody({ model, session, avoid, cachePrefix, ...params }) {
  const payload = body({ ...params, cachePrefix: isClaude(model) ? cachePrefix : 0 });
  payload.model = model;
  delete payload.models;
  if (!isOpenRouter()) return payload;
  const spare = model !== config.openrouter.assistantModels[0];
  if (session) payload.session_id = session;
  // Запасную DeepSeek зовут, когда ждать уже некогда, — она отвечает без размышления.
  if (spare && /^deepseek\//.test(model)) payload.reasoning.effort = 'none';
  // Поставщиков у запасной десятки — только те, кто не хранит запросы и не учится на них, что бы ни стояло в настройках.
  payload.provider = { ...quickProvider(model), ...(avoid ? { ignore: [avoid] } : {}), ...payload.provider, ...(spare ? { data_collection: 'deny' } : {}) };
  return payload;
}

/** Запрос со строгой схемой и запасной, простым JSON, — если маршрут схему не принял. */
function quickPayloads({ system, schema, name, reminder, ...params }) {
  // Claude схему видит, у остальных за ней следит только поставщик: им она показана ещё и текстом.
  const shown = isClaude(params.model) ? '' : `\nСхема ответа: ${JSON.stringify(schema)}${reminder ? `\n${reminder}` : ''}`;
  const ask = { ...params, system: `${system}\n\nОтветь ТОЛЬКО одним JSON‑объектом по схеме, без текста вокруг.${shown}` };
  const room = { minOut: 600, extraChars: JSON.stringify(schema).length };
  return {
    strict: capToBudget({ ...quickBody({ ...ask, requireParameters: true }), response_format: { type: 'json_schema', json_schema: { name, strict: true, schema: strictSchema(schema) } } }, room),
    loose: () => capToBudget({ ...quickBody(ask), response_format: { type: 'json_object' } }, room),
  };
}

/** Ответ JSON по схеме моделями Ники (`assistantModels`). `onText` — всё, что написано к этой минуте; `meta.model` — кто ответил. */
export function quickJSON({ timeoutMs = 20_000, session, onText, meta, ...params }) {
  const [main, ...rest] = config.openrouter.assistantModels;
  if (!main) return json({ ...params, timeoutMs, meta });
  const plan = [main, main, ...rest.filter((id) => budgetLeft() === Infinity || !dearer(id, main))];
  const twinMs = config.openrouter.assistantTwinMs;
  const at = Date.now();
  const flying = new Set(), tried = new Set();
  let starts = 0, winner = null, asked = null, firstMs = 0, timer = null, limit = null;
  return new Promise((resolve, reject) => {
    const drop = (run) => { flying.delete(run); run.stop.abort(); addWaste(run.usd); };
    const finish = (settle, result) => {
      clearTimeout(timer);
      clearTimeout(limit);
      plan.length = 0;
      for (const run of [...flying]) drop(run);
      settle(result);
    };
    const canLaunch = () => plan.length > 0 && starts < STARTS && Date.now() - at < timeoutMs - 1_500;
    const launch = () => {
      clearTimeout(timer);
      if (!canLaunch()) return;
      const model = plan.shift(), twin = starts > 0 && model === main;
      const avoid = twin ? asked.provider || lastProvider.get(session) : undefined;
      let payloads;
      try {
        // Кто молчит, неизвестно — близнец не просится к поставщику разговора: скорее всего, это он и есть.
        payloads = quickPayloads({ ...params, model, avoid, session: twin && !avoid ? undefined : session });
      } catch (error) { // не помещается в бюджет вопроса
        if (!flying.size) finish(reject, error);
        return;
      }
      starts += 1;
      tried.add(model);
      const run = { model, stop: new AbortController(), provider: '', usage: null, usd: 0, inputUsd: inputTokens(payloads.strict.messages) * modelPrice(model).prompt };
      if (model === main) asked = run;
      flying.add(run);
      if (twinMs > 0 && canLaunch()) timer = setTimeout(launch, twinMs);
      const heard = (text) => {
        if (!flying.has(run)) return;
        if (winner !== run) {
          winner = run;
          firstMs = Date.now() - at;
          for (const other of [...flying]) if (other !== run) drop(other);
        }
        // Заговорила и замолчала — это тоже обрыв.
        clearTimeout(timer);
        if (twinMs > 0 && canLaunch()) timer = setTimeout(() => run.stop.abort(), twinMs);
        onText?.(text);
      };
      answer(run, payloads, timeoutMs, heard).then((result) => {
        if (!flying.delete(run)) return; // прерван: говорит другой
        addCost(run.usage);
        if (meta) meta.model = run.model;
        if (run.provider && model === main) lastProvider.set(session, run.provider);
        console.log(`[assistant] первое слово ${firstMs} мс, всё ${Date.now() - at} мс, запросов ${starts}, из кэша ${run.usage?.prompt_tokens_details?.cached_tokens ?? 0} токенов — ${nameOf(run)}`);
        finish(resolve, result);
      }, (error) => {
        if (!flying.delete(run)) return;
        addWaste(run.usd);
        console.warn(`[assistant] ${nameOf(run)}: ${error.message}`);
        if (error.outOfFunds || error.stopProvider) { finish(reject, error); return; }
        // Отказала, не сказав ни слова, или не уместилась в предел — сразу та, которую ещё не звали: эта, скорее всего, повторит то же.
        const next = winner === run && !error.cut ? -1 : plan.findIndex((id) => !tried.has(id));
        if (next > 0) plan.unshift(...plan.splice(next, 1));
        if (canLaunch()) launch(); else if (!flying.size) finish(reject, error);
      });
    };
    limit = setTimeout(() => finish(reject, new ApiError(502, 'ИИ отвечал слишком долго. Попробуйте ещё раз.', { retryable: true })), timeoutMs);
    launch();
  });
}
const nameOf = (run) => `${run.model}${run.provider ? ` (${run.provider})` : ''}`;

/** Одна попытка: `heard(text)` — всё, что пришло к этой минуте; возвращает разобранный ответ. Поставщик и расход — в `run`. */
async function answer(run, { strict, loose }, timeoutMs, heard) {
  const send = (payload) => request(url(), { method: 'POST', headers: headers(), body: JSON.stringify({ ...payload, stream: true }), signal: run.stop.signal }, timeoutMs);
  let response = await send(strict);
  if (response.status === 400) {
    await readJSON(response);
    response = await send(loose());
  }
  if (!response.ok) {
    const error = failure(response.status, await readJSON(response));
    if (response.status === 401) error.stopProvider = true;
    throw error;
  }
  run.usd = run.inputUsd; // запрос принят: прерванный тоже оплачен — хотя бы за прочитанное
  let text = '', end = '';
  const take = (event, piece) => {
    if (typeof event?.provider === 'string') run.provider = event.provider;
    if (event?.error) throw failure(Number(event.error.code) || 502, event);
    if (event?.usage) { run.usage = event.usage; run.usd = Number(event.usage.cost) || run.usd; }
    if (typeof piece === 'string' && piece) { text += piece; heard(text); }
    end = event?.choices?.[0]?.finish_reason || end;
  };
  if (!/event-stream/i.test(response.headers.get('content-type') || '')) { // шлюз без потока отвечает целиком
    const result = await readJSON(response);
    take(result, result?.choices?.[0]?.message?.content);
    end ||= 'stop';
  } else {
    try {
      await readSSE(response, (data) => {
        if (data === '[DONE]') { end ||= 'stop'; return false; }
        let event;
        try { event = JSON.parse(data); } catch { return true; } // keep-alive comments and partial lines
        take(event, event?.choices?.[0]?.delta?.content);
        return true;
      });
    } catch (error) {
      if (error instanceof ApiError) throw error;
      if (!end) throw new ApiError(502, `ИИ прервал ответ (${error?.cause?.code || error?.name || 'сеть'}). Попробуйте ещё раз.`, { retryable: true });
    }
  }
  if (!end || end === 'error' || end === 'content_filter') throw new ApiError(502, 'ИИ прервал ответ. Попробуйте ещё раз.', { retryable: true });
  // Оборванный разбирается в правильный JSON, но без последних действий — отвечает запасная модель.
  if (!text || end === 'length') {
    const error = new ApiError(502, end === 'length' ? 'ИИ не успел ответить полностью. Попробуйте ещё раз.' : 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true });
    throw Object.assign(error, { cut: end === 'length' });
  }
  return parseLooseJSON(text);
}

/** Прогревать есть смысл только у Claude через OpenRouter: остальные модели и шлюзы начало подсказки так не хранят. */
export const canWarm = () => isOpenRouter() && isClaude(config.openrouter.assistantModels[0]);
/**
 * Прогрев: такой же запрос, как вопрос человека, только спрашивать нечего — ответ пустой. Claude помнит начало подсказки час, и следующий
 * вопрос не ждёт, пока модель прочтёт его заново.
 */
export async function warm(params) {
  const messages = [{ role: 'user', text: 'Человек ещё ничего не сказал: say пустой, actions пустые.' }];
  const { strict } = quickPayloads({ ...params, model: config.openrouter.assistantModels[0], messages });
  const response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(strict) }, 20_000);
  const result = await readJSON(response);
  if (!response.ok) throw failure(response.status, result);
  addCost(result?.usage);
}

export const supportsVision = () => true;

// ---------- озвучка (POST /audio/speech) ----------
// Ответ — сами байты звука (mp3), ошибка — JSON. Языка в запросе нет: модель берёт его из текста или голоса, ElevenLabs —
// ещё и из provider.options.elevenlabs.language_code. Цены в ответе нет (только X-Generation-Id): расход считается
// по цене за знак — оценка (estimated) в data/costs.log.

/**
 * Голоса по умолчанию по семейству моделей: женский и мужской; у MAI‑Voice голос задаёт язык.
 * ElevenLabs: женский — Maisie из библиотеки (голос Infinity: ElevenLabs обещает его не отключать; выбор владельца
 * 22.12.2026). Мужской — Eddie, замена стандартному eric (стандартные голоса ElevenLabs отключает 31.12.2026; выбор
 * владельца 22.12.2026). Заданы ID — регистр букв важен. Голос сняли — отвечает запасная модель: отказ одной модели не
 * останавливает другие модели OpenRouter. Свой голос — OPENROUTER_TTS_VOICE_FEMALE/MALE (elevenlabs=<id>), он главнее
 * голоса по умолчанию.
 */
const SPEECH_VOICES = {
  elevenlabs: { female: 'QtY3JBOUKEB5xzrRfOKc', male: 'l7kNoIfnJKPg7779LI2t' },
  google: { female: 'Kore', male: 'Charon' },
  microsoft: {
    female: { ru: 'ru-RU-Masha', en: 'en-US-Harper', es: 'es-MX-Valeria', zh: 'zh-CN-Mei' },
    male: { ru: 'ru-RU-Lev', en: 'en-US-Grant', es: 'es-MX-Alejo', zh: 'zh-CN-Wei' },
  },
};
/** Ориентир цены за знак, $, по семейству (прайс OpenRouter, декабрь 2026); неизвестное — как дорогое. */
const SPEECH_CHAR_USD = { elevenlabs: 4e-5, microsoft: 1.5e-5, google: 2e-5 };
const family = (model) => String(model).split('/')[0].toLowerCase();

/**
 * Голос из OPENROUTER_TTS_VOICE_FEMALE / OPENROUTER_TTS_VOICE_MALE: через запятую «модель=голос» или «семейство=голос»
 * (например elevenlabs=<id голоса>). Иначе — голос по умолчанию семейства.
 */
export function speechVoice(model, voice, language = 'ru') {
  const env = process.env[voice === 'male' ? 'OPENROUTER_TTS_VOICE_MALE' : 'OPENROUTER_TTS_VOICE_FEMALE'] || '';
  for (const entry of env.split(',').map((s) => s.trim()).filter(Boolean)) {
    const at = entry.lastIndexOf('=');
    if (at <= 0) continue;
    const key = entry.slice(0, at).trim().toLowerCase(), value = entry.slice(at + 1).trim();
    if (value && (key === String(model).toLowerCase() || key === family(model))) return value;
  }
  const preset = SPEECH_VOICES[family(model)]?.[voice === 'male' ? 'male' : 'female'];
  if (typeof preset === 'string') return preset;
  if (preset && family(model) === 'microsoft') {
    // Голос по языку + суффикс из названия модели: «…/mai-voice-<версия>-flash» → «ru-RU-Masha:MAI-Voice-<версия>-Flash».
    const suffix = String(model).split('/')[1].split('-').map((p) => (p === 'mai' ? 'MAI' : /^\d/.test(p) ? p : p[0].toUpperCase() + p.slice(1))).join('-');
    return `${preset[language] || preset.ru}:${suffix}`;
  }
  return null;
}

/**
 * Ровный голос ElevenLabs. Модель каждый раз «играет» заново: без настроек одна и та же фраза отличалась почти на два
 * полутона. Устойчивость (voice_settings.stability, 0…1; у Eleven v3 действуют 0, 0,5 и 1) — 1: манера одна в каждой
 * фразе. Остальное (похожесть, усиление голоса) — как у самого голоса. OpenRouter пропускает к ElevenLabs только stability,
 * similarity_boost, style, use_speaker_boost и language_code; seed и previous_text молча выбрасывает.
 * TTS_STABILITY=off — настройки не слать совсем (null), голос звучит как есть.
 */
const stability = () => {
  if (/^off$/i.test((process.env.TTS_STABILITY ?? '').trim())) return null;
  const value = Number.parseFloat(process.env.TTS_STABILITY ?? '');
  return Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : 1;
};
/** Как звучит голос этой модели — часть id голоса (tts.js): сменили — у голоса новая метка, прежний кэш не звучит. */
export const speechStyle = (model) => (family(model) === 'elevenlabs' && stability() !== null ? `s${stability()}` : '');
/** С скольких байт ответ — уже звук, а не один заголовок (тег ID3 — меньше сотни байт, кадр mp3 128 кбит/с — 417). */
const SOUND_BYTES = 200;
/** Инструкция Gemini — одна на все фразы. */
const INSTRUCTION = 'Speak naturally and warmly, like a friendly person in a live conversation, always in the same steady manner.';
/** Модель отвергла настройки голоса — до этого времени просим без них (голос тот же, но такая фраза в кэш не идёт). */
const plainUntil = new Map();

/**
 * Одна попытка озвучки моделью `model`. Звук отдаётся по мере прихода — `onAudio(chunk, type, exact)` (вернул false — звук
 * больше не нужен); возвращает весь: {audio: Buffer, type, exact}; exact = false — без настроек голоса. Сроки: `firstMs` — до первого звука, `idleMs` — пауза
 * между кусками, `timeoutMs` — всё вместе; `signal` — внешняя отмена. Ошибка: ключ не подошёл — `stopProvider`, кончились
 * деньги или лимит ключа — `outOfFunds`, запрос отвергнут — `rejected` (повторять то же бессмысленно).
 */
export async function speech({ model, text, voice = 'female', speed = 1, language = 'ru', timeoutMs = 30_000, firstMs = 4_000, idleMs = 5_000, signal, onAudio,
  plain = (plainUntil.get(model) ?? 0) > Date.now() } = {}) {
  const id = speechVoice(model, voice, language);
  if (!id) throw new ApiError(502, `OpenRouter: для модели озвучки ${model} не задан голос.`);
  const fam = family(model);
  const gemini = fam === 'google';
  const steady = fam === 'elevenlabs' && stability() !== null, tuned = steady && !plain;
  const payload = { model, input: text, voice: id, response_format: gemini ? 'wav' : 'mp3' };
  // Скорость: у ElevenLabs 0,7–1,2; у Gemini её нет — не передаём.
  const rate = Math.round(Math.min(fam === 'elevenlabs' ? 1.2 : 2, Math.max(fam === 'elevenlabs' ? 0.7 : 0.5, Number(speed) || 1)) * 100) / 100;
  if (!gemini && rate !== 1) payload.speed = rate;
  if (gemini) payload.instructions = INSTRUCTION;
  const provider = {};
  if (fam === 'elevenlabs') {
    provider.options = { elevenlabs: {
      ...(/^[a-z]{2}$/.test(language) ? { language_code: language } : {}),
      ...(tuned ? { voice_settings: { stability: stability() } } : {}),
    } };
  }
  if (config.openrouter.dataCollection === 'deny') provider.data_collection = 'deny';
  if (Object.keys(provider).length) payload.provider = provider;

  // Сторож: сначала — срок первого звука, потом — пауза между кусками.
  const stop = new AbortController();
  let guard = setTimeout(() => stop.abort(), firstMs);
  const outer = signal ? AbortSignal.any([signal, stop.signal]) : stop.signal;
  try {
    const response = await request(`${config.openrouter.base}/audio/speech`, { method: 'POST', headers: headers(), body: JSON.stringify(payload), signal: outer }, timeoutMs);
    const type = String(response.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
    if (!response.ok || type.startsWith('application/json') || type.startsWith('text/')) {
      const error = failure(response.ok ? 502 : response.status, await readJSON(response));
      if (response.status === 401) error.stopProvider = true;
      if ([400, 422].includes(response.status) && tuned) {
        // Может быть, не приняли настройки голоса: этим же голосом без них — лучше чуть неровно, чем молча. Помогло —
        // 10 минут просим без них, потом снова с ними.
        clearTimeout(guard);
        const result = await speech({ model, text, voice, speed, language, timeoutMs, firstMs, idleMs, signal, onAudio, plain: true });
        console.warn(`[tts] ${model}: настройки голоса отвергнуты, говорю без них — ${error.message}`);
        plainUntil.set(model, Date.now() + 10 * 60_000);
        return result;
      }
      if ([400, 403, 404, 422].includes(response.status) && !error.outOfFunds) error.rejected = true;
      throw error;
    }
    const kind = type.startsWith('audio/') ? type : (gemini ? 'audio/wav' : 'audio/mpeg');
    const exact = tuned || !steady;
    const chunks = [];
    const usd = [...text].length * (SPEECH_CHAR_USD[fam] ?? 8e-5);
    let size = 0, sounding = false;
    try {
      for await (const part of response.body) {
        const chunk = Buffer.from(part);
        if (!chunk.length) continue;
        chunks.push(chunk);
        size += chunk.length;
        // Первые байты — ещё не звук: заголовок mp3 приходит отдельным куском. До настоящего звука действует срок первого
        // звука, и близнец не прерывается; пустышка после заголовка — осечка, а не «начал и оборвался».
        if (!sounding && size < SOUND_BYTES) continue;
        clearTimeout(guard);
        guard = setTimeout(() => stop.abort(), idleMs);
        const wanted = onAudio?.(sounding ? chunk : Buffer.concat(chunks, size), kind, exact) !== false;
        // Модель взялась за текст — он оплачен целиком, даже если звук потом оборвётся или говорит уже близнец.
        if (!sounding) { if (wanted) addCost({ cost: usd }, { estimated: true }); else addWaste(usd); }
        sounding = true;
        if (!wanted) { stop.abort(); break; }
      }
    } catch (error) {
      if (!sounding && size) addWaste(usd);
      throw new ApiError(502, `OpenRouter: звук оборвался (${error?.cause?.code || error?.name || 'сеть'}).`, { retryable: true });
    }
    if (!sounding) {
      if (size) addWaste(usd);
      throw new ApiError(502, 'OpenRouter: пустой ответ озвучки.', { retryable: true });
    }
    if (tuned) plainUntil.delete(model);
    return { audio: Buffer.concat(chunks, size), type: kind, exact };
  } finally { clearTimeout(guard); }
}
