// OpenRouter: one key for Claude, GPT and Gemini through an OpenAI-compatible API.
// The first model in OPENROUTER_MODELS answers; when it fails (outage, rate limit, refusal) OpenRouter itself
// tries the next ones. Docs: https://openrouter.ai/docs (chat completions, structured outputs, model fallbacks).
// Any other OpenAI-compatible gateway works too: set OPENROUTER_BASE; OpenRouter-only fields are then left out.
import fs from 'node:fs';
import path from 'node:path';
import { config } from '../config.js';
import { ApiError, request, readJSON, readSSE, parseLooseJSON, addCost, outOfFunds, budgetLeft } from '../util.js';

const url = () => `${config.openrouter.base}/chat/completions`;
const isOpenRouter = () => {
  try { return /(^|\.)openrouter\.ai$/.test(new URL(config.openrouter.base).hostname); } catch { return false; }
};
const headers = () => ({ Authorization: `Bearer ${config.openrouter.apiKey}`, 'Content-Type': 'application/json' });

function toMessages(system, messages) {
  const result = system ? [{ role: 'system', content: system }] : [];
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
 */
function body({ system, messages, maxTokens, effort, requireParameters = false, model, tier, anyModel = false }) {
  const helper = tier === 'helper' && config.openrouter.helperModels.length > 0;
  const [primary, ...fallbacks] = helper ? config.openrouter.helperModels : modelOrder(model, anyModel);
  const result = {
    model: primary,
    messages: toMessages(system, messages),
    // The helper is a small, cheap model: no large reasoning budget on top of the answer.
    max_tokens: helper
      ? Math.min(4_000, Math.max(300, Number(maxTokens) || 1_200) + 1_000)
      : Math.min(64_000, Math.max(1_000, Number(maxTokens) || 2_000) + 16_000),
  };
  if (isOpenRouter()) {
    if (fallbacks.length) result.models = fallbacks;
    result.usage = { include: true }; // the answer carries its price: estimates count what they spend
    result.reasoning = { effort: config.openrouter.effort || effort, exclude: true };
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
    const over = Array.isArray(p.overrides) ? p.overrides : [];
    // Длинный контекст у некоторых моделей дороже: берём самую высокую цену.
    const max = (key) => Math.max(Number(p[key]) || 0, ...over.map((o) => Number(o?.[key]) || 0));
    prices[m.id] = { prompt: max('prompt'), completion: Math.max(max('completion'), Number(p.internal_reasoning) || 0), request: Number(p.request) || 0 };
  }
  modelPrices = prices;
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(pricesFile(), JSON.stringify({ at: new Date().toISOString(), prices }));
  return list.length;
}
if (process.env.NODE_ENV !== 'test') {
  refreshPrices().catch((error) => console.warn('[openrouter] цены моделей:', error.message));
  setInterval(() => refreshPrices().catch(() => {}), 12 * 3_600_000).unref();
}
export const modelPrice = (id) => modelPrices[id] || UNKNOWN_PRICE;
/** Для тестов. */
export function setModelPrices(prices) { modelPrices = prices || {}; }

const IMAGE_TOKENS = 1_600;
/** Токены запроса с запасом: русский текст ≈ 2,5 знака на токен, картинка ≈ 1 600 токенов. */
function inputTokens(messages, extraChars = 0) {
  let chars = extraChars, images = 0;
  for (const m of messages || []) {
    if (typeof m.content === 'string') chars += m.content.length;
    else for (const part of m.content || []) { if (part?.type === 'text') chars += String(part.text || '').length; else images += 1; }
  }
  return Math.ceil(chars / 2.5) + images * IMAGE_TOKENS;
}

/**
 * Укладывает вызов в бюджет: убирает запасные модели заметно дороже основной, ограничивает длину ответа (max_tokens)
 * так, чтобы даже самая дорогая из оставшихся моделей не вышла за остаток бюджета. Не помещается и короткий ответ —
 * отказ до вызова (ничего не потрачено).
 */
function capToBudget(payload, { minOut = 600, extraChars = 0 } = {}) {
  const left = budgetLeft();
  if (left === Infinity) return payload;
  const primary = modelPrice(payload.model);
  if (payload.models) {
    payload.models = payload.models.filter((id) => {
      const p = modelPrice(id);
      return p.prompt <= primary.prompt * 1.25 && p.completion <= primary.completion * 1.25;
    });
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
  if (!onDelta) { const result = await readJSON(response); addCost(result?.usage); return result?.choices?.[0]?.message?.content ?? ''; }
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
  return full;
}

/**
 * Structured answer: the JSON schema is enforced by the model; if a route rejects the schema, plain JSON is repaired.
 * `model` — the model the app picked (see modelOrder); `meta.model` receives the model that really answered.
 */
export async function json({ system, messages, schema, name = 'result', maxTokens = 8000, model, meta, timeoutMs, effort = 'high', anyModel = false }) {
  const strictSystem = `${system}\n\nОтветь ТОЛЬКО одним JSON‑объектом по схеме, без текста вокруг.`;
  const schemaChars = JSON.stringify(schema || {}).length;
  const strict = capToBudget({
    ...body({ system: strictSystem, messages, maxTokens, effort, requireParameters: true, model, anyModel }),
    response_format: { type: 'json_schema', json_schema: { name, strict: true, schema: strictSchema(schema) } },
  }, { minOut: 1_000, extraChars: schemaChars });
  let response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(strict) }, timeoutMs);
  if (response.status === 400) {
    await readJSON(response);
    const loose = capToBudget({ ...body({ system: strictSystem, messages, maxTokens, effort, model, anyModel }), response_format: { type: 'json_object' } }, { minOut: 1_000, extraChars: schemaChars });
    response = await request(url(), { method: 'POST', headers: headers(), body: JSON.stringify(loose) }, timeoutMs);
  }
  const result = await readJSON(response);
  if (!response.ok) throw failure(response.status, result);
  addCost(result?.usage);
  if (meta && typeof result?.model === 'string') meta.model = result.model;
  const choice = result?.choices?.[0];
  const content = choice?.message?.content;
  if (!content) {
    throw new ApiError(502, choice?.finish_reason === 'length' ? 'ИИ не успел ответить полностью. Попробуйте ещё раз.' : 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true });
  }
  return parseLooseJSON(content);
}

export const supportsVision = () => true;
