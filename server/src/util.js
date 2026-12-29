import { AsyncLocalStorage } from 'node:async_hooks';

export class ApiError extends Error {
  /** @param {number} status HTTP status for the app  @param {string} message Russian text shown to the user */
  constructor(status, message, { retryable = false, code, why } = {}) {
    super(message);
    this.status = status;
    this.retryable = retryable;
    // Машиночитаемая причина для приложения (например, 'reupload' — отправить части скана заново).
    if (code) this.code = code;
    // Уточнение к `code`: прежние версии приложения его не читают.
    if (why) this.why = why;
  }
}

/**
 * fetch with a timeout; network failures become retryable ApiErrors. `options.signal` — ещё и внешняя отмена
 * (кадр уже нарисовал другой движок, вышел общий срок рендера): тогда ошибка помечена `aborted`.
 */
export async function request(url, options = {}, timeoutMs = 170_000) {
  const outer = options.signal;
  const signal = outer ? AbortSignal.any([outer, AbortSignal.timeout(timeoutMs)]) : AbortSignal.timeout(timeoutMs);
  try {
    return await fetch(url, { ...options, signal });
  } catch (error) {
    const reason = error?.cause?.code || error?.name || error?.message || 'network';
    const failure = new ApiError(502, `Сервис ИИ недоступен (${reason}).`, { retryable: true });
    if (outer?.aborted) failure.aborted = true;
    throw failure;
  }
}

export async function readJSON(response) {
  const text = await response.text();
  try { return JSON.parse(text); } catch { return { raw: text.slice(0, 500) }; }
}

/** Reads server-sent events: calls onData(payloadString) for every `data:` line. */
export async function readSSE(response, onData) {
  const decoder = new TextDecoder();
  let buffer = '';
  for await (const chunk of response.body) {
    buffer += decoder.decode(chunk, { stream: true });
    let index;
    while ((index = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, index).replace(/\r$/, '');
      buffer = buffer.slice(index + 1);
      if (line.startsWith('data:')) {
        const payload = line.slice(5).trim();
        if (payload) { if (onData(payload) === false) return; }
      }
    }
  }
  const rest = buffer.trim();
  if (rest.startsWith('data:')) onData(rest.slice(5).trim());
}

/**
 * Extracts a JSON object from model text: code fences, text around it, and a cut‑off end
 * (closes open strings, arrays and objects) are all handled.
 */
export function parseLooseJSON(text) {
  if (text && typeof text === 'object') return text;
  let source = String(text ?? '').trim().replace(/^```(?:json)?/i, '').replace(/```\s*$/, '').trim();
  const start = source.indexOf('{');
  if (start < 0) throw new ApiError(502, 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true });
  source = source.slice(start);
  try { return JSON.parse(source.slice(0, source.lastIndexOf('}') + 1)); } catch { /* repair below */ }
  // Repair a truncated answer.
  const stack = [];
  let inString = false, escaped = false, lastSafe = 0;
  for (let i = 0; i < source.length; i += 1) {
    const ch = source[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (ch === '\\') escaped = true;
      else if (ch === '"') inString = false;
      continue;
    }
    if (ch === '"') inString = true;
    else if (ch === '{' || ch === '[') stack.push(ch === '{' ? '}' : ']');
    else if (ch === '}' || ch === ']') { stack.pop(); if (stack.length === 0) { lastSafe = i + 1; break; } }
    else if (ch === ',') lastSafe = i;
  }
  let candidate = lastSafe > 0 && stack.length === 0 ? source.slice(0, lastSafe) : source;
  if (stack.length > 0) {
    candidate = candidate.replace(/,\s*$/, '');
    if (inString) candidate += '"';
    candidate = candidate.replace(/,\s*"[^"]*"\s*:?\s*"?$/, '').replace(/\{\s*"[^"]*"\s*:?\s*$/, '{').replace(/,\s*$/, '');
    candidate += stack.reverse().join('');
  }
  try { return JSON.parse(candidate); } catch {
    throw new ApiError(502, 'ИИ ответил не полностью. Попробуйте ещё раз.', { retryable: true });
  }
}

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Promise.all with at most `limit` tasks running at once (the order of results matches the input). */
export async function mapLimit(list, limit, fn) {
  const results = new Array(list.length);
  let next = 0;
  const worker = async () => { while (next < list.length) { const i = next++; results[i] = await fn(list[i], i); } };
  await Promise.all(Array.from({ length: Math.min(limit, list.length) }, worker));
  return results;
}

// ---------- AI spending ----------
// A long job (an estimate) runs inside withCost(meter, fn): every AI answer adds its price (OpenRouter usage.cost, $)
// to the meter, by the job's current stage. Outside a meter nothing is counted.
const costScope = new AsyncLocalStorage();
/** `budget` ($) — сколько можно потратить на ИИ внутри этого счётчика (по умолчанию без ограничения). */
export const newMeter = (budget = Infinity) => ({ total: 0, calls: 0, stage: 'start', stages: {}, budget });
export const withCost = (meter, fn) => costScope.run(meter, fn);

/** Сколько ещё можно потратить ($) в текущем платном вызове; Infinity — вызов без бюджета. */
export function budgetLeft() {
  const meter = costScope.getStore();
  if (!meter || !Number.isFinite(meter.budget)) return Infinity;
  return Math.max(0, meter.budget - meter.total);
}

/**
 * Перед каждым обращением к ИИ: если следующий шаг (оценка `nextUsd`) не помещается в бюджет вызова — дальше не тратим.
 * Бюджет — от кредитов этого вызова: ни один вызов не обходится дороже своей цены.
 */
export function checkBudget(nextUsd = 0) {
  const left = budgetLeft();
  if (left === Infinity) return;
  if (left <= 0 || nextUsd > left) {
    const error = new ApiError(413, 'Запрос получился слишком большим для одной операции — сократите текст, число листов или фото и попробуйте ещё раз.');
    error.budget = true;
    throw error;
  }
}
/**
 * Ответил провайдер, который не сообщает цену (Hermes, GigaChat, Yandex): счётчик неполный — по нему нельзя возвращать
 * кредиты «по факту» (billing.settle тогда только дописывает, но не возвращает).
 */
export function markUnmetered() {
  const meter = costScope.getStore();
  if (meter) meter.unmetered = true;
}
/** Потрачено впустую за счёт сервера (кадр подстраховки, прерванный более быстрым): в учёт, но не в цену для человека. */
export function addWaste(usd) {
  const meter = costScope.getStore();
  const cost = Number(usd);
  if (!meter || !(cost > 0)) return;
  meter.wasted = (meter.wasted || 0) + cost;
}
/**
 * Провайдер без цены в ответе (Hermes, GigaChat, Yandex): оценка вызова из UNMETERED_USD («hermes=0.002,yandex=0.003»),
 * чтобы расход не выглядел нулевым. Только в учёт (meter.unmeteredUsd), не в цену для человека.
 */
export function addUnmeteredEstimate(provider) {
  const meter = costScope.getStore();
  if (!meter) return;
  const table = Object.fromEntries(String(process.env.UNMETERED_USD || '').split(',').map((x) => x.split('=').map((y) => y.trim())).filter(([k, v]) => k && Number(v) >= 0));
  meter.unmeteredCalls = (meter.unmeteredCalls || 0) + 1;
  const usd = Number(table[provider]);
  if (usd > 0) meter.unmeteredUsd = (meter.unmeteredUsd || 0) + usd;
  (meter.unmeteredBy ||= {})[provider] = (meter.unmeteredBy[provider] || 0) + 1;
}
export function addCost(usage, { estimated = false } = {}) {
  const meter = costScope.getStore();
  const cost = Number(usage?.cost);
  if (!meter || !Number.isFinite(cost)) return;
  if (estimated) meter.estimated = true;
  meter.total += cost;
  meter.calls += 1;
  meter.stages[meter.stage] = (meter.stages[meter.stage] || 0) + cost;
}

/** The AI account has no money (or the server key hit its limit): retrying or switching models will not help. */
export const isOutOfFunds = (error) => Boolean(error?.outOfFunds);
export function outOfFunds(message = 'На сервере закончился баланс ИИ.') {
  const error = new ApiError(503, message);
  error.outOfFunds = true;
  return error;
}

// ---------- текст ошибки для приложения ----------
// Подробности (провайдеры, ключи, коды ответов) — в журнал сервера; человеку — что случилось и что делать.
const TECHNICAL = /openrouter|anthropic|claude|gemini|openai|\bgpt|gigachat|yandex|hermes|flux|seedream|nano banana|replicate|ideogram|recraft|bfl\.ai|api[_ ]?key|_KEY\b|\.env\b|ключ сервера|ключ не подошёл|сервис ии недоступен/i;
const PROVIDER_CODE = /(недоступен|не ответил|ошибка)\s*\(?\s*[45]\d\d\b/i;

/** Текст ошибки, который можно показать человеку (на русском; приложение переводит по каталогу). */
export function publicMessage(error) {
  if (!(error instanceof ApiError)) return 'Что‑то пошло не так на сервере. Попробуйте ещё раз через минуту.';
  if (error.outOfFunds) return 'ИИ временно недоступен. Попробуйте через полчаса.';
  const text = String(error.message || '');
  if (!TECHNICAL.test(text) && !PROVIDER_CODE.test(text)) return text;
  if (/модерац|moderat|safety/i.test(text)) return 'Картинку не удалось сделать: запрос не прошёл проверку содержания. Измените описание и попробуйте ещё раз.';
  if (error.status === 429 || /занят/i.test(text)) return 'ИИ сейчас занят. Подождите минуту и попробуйте ещё раз.';
  if (/картин|изображен/i.test(text)) return 'ИИ не смог нарисовать картинку. Попробуйте ещё раз — обычно со второго раза получается.';
  if (/не успел|timeout|долго/i.test(text)) return 'ИИ отвечал слишком долго. Попробуйте ещё раз.';
  return 'ИИ временно недоступен. Попробуйте через несколько минут.';
}

/** Тело ответа с ошибкой: текст для человека, `refunded`, если кредиты за этот вызов вернулись целиком, и сколько вернулось из скольких. */
export function errorBody(error) {
  return { error: publicMessage(error), ...(error?.refunded ? { refunded: true } : {}), ...(Number.isFinite(error?.refundedCredits) ? { refundedCredits: error.refundedCredits, paidCredits: error.paidCredits } : {}), ...(error instanceof ApiError && error.code ? { code: error.code } : {}), ...(error instanceof ApiError && error.why ? { why: error.why } : {}), ...(error instanceof ApiError && error.disabled ? { disabled: error.disabled } : {}),
    ...(error instanceof ApiError && error.retryable ? { retryable: true } : {}),
    // Не хватает кредитов или нужно согласие на списание: сколько стоит и сколько на балансе (billing.js).
    ...(error instanceof ApiError && Number.isFinite(error.price) ? { price: error.price, balance: error.balance } : {}) };
}

// ---------- язык ответа ИИ ----------
const LANGUAGE_NAMES = { en: 'English (United States)', es: 'Spanish', zh: 'Simplified Chinese', de: 'German', fr: 'French', pt: 'Portuguese', it: 'Italian' };
/** Язык приложения из заголовка X-App-Language (en, es, zh-Hans…); null — русский (по умолчанию). */
export function appLanguage(req) {
  const raw = String(req?.headers?.['x-app-language'] || '').toLowerCase().slice(0, 12);
  if (!raw || raw.startsWith('ru')) return null;
  return raw.split(/[-_]/)[0];
}
/** Приписка к системной подсказке: отвечать на языке пользователя (поля JSON не переводить). */
export function languageNote(lang) {
  if (!lang) return '';
  const name = LANGUAGE_NAMES[lang] || lang;
  return `\n\nIMPORTANT: the user's app language is ${name}. Write ALL user-facing text of the answer in ${name}, `
    + 'using the construction terms and units customary in that country. Keep JSON keys and enum values exactly as specified.';
}

/** Доступ на время: не дальше года вперёд и не в прошлом; пусто — без своего срока. */
export function dayOf(value, now = Date.now()) {
  if (value === null || value === undefined || value === '') return null;
  const at = Date.parse(value);
  if (!(at > now) || at > now + 366 * 86_400_000) throw new ApiError(400, 'Выберите день в пределах года.', { code: 'bad_day' });
  return new Date(at).toISOString();
}
