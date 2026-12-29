// Chooses the provider: the first in AI_PROVIDERS that is configured; on a temporary failure — the next one.
import { config, hasGigaChat, hasHermes, hasHermesJson, hasOpenRouter, hasYandex } from './config.js';
import { ApiError, markUnmetered, addUnmeteredEstimate } from './util.js';
import * as gigachat from './providers/gigachat.js';
import * as hermes from './providers/hermes.js';
import * as openrouter from './providers/openrouter.js';
import * as yandex from './providers/yandex.js';

const registry = {
  hermes: { api: hermes, ready: hasHermes },
  openrouter: { api: openrouter, ready: hasOpenRouter },
  gigachat: { api: gigachat, ready: hasGigaChat },
  yandex: { api: yandex, ready: hasYandex },
};
const draws = (name) => typeof registry[name].api.generateImage === 'function';

export function activeProviders() {
  return config.providers.filter((name) => registry[name]?.ready());
}

/** Some providers answer in text only: pictures come from GigaChat (Kandinsky) or YandexART. */
export const canGenerateImages = () => activeProviders().some(draws);

async function withFallback(task, { needsVision = false, needsImages = false, forceHermes = false, trusted = false } = {}) {
  // trusted — числа, которые некому перепроверить: есть OpenRouter — отвечает только он, а не GigaChat или YandexGPT.
  const chain = trusted && activeProviders().includes('openrouter') ? ['openrouter'] : activeProviders();
  const names = [...(forceHermes && hasHermesJson() ? ['hermes'] : []), ...chain.filter((name) => (!needsVision || registry[name].api.supportsVision()) && (!needsImages || draws(name)))];
  if (names.length === 0) throw new ApiError(503, 'ИИ на сервере не настроен. Добавьте ключ OpenRouter, GigaChat или YandexGPT в .env.');
  let lastError;
  for (const name of names) {
    try {
      if (name !== 'openrouter') { markUnmetered(); addUnmeteredEstimate(name); }
      return await task(registry[name].api, name);
    } catch (error) {
      lastError = error;
      console.warn(`[ai] ${name} failed: ${error.message}`);
      // Streaming that already sent text cannot switch providers mid‑answer.
      if (error.streamStarted) break;
    }
  }
  throw lastError;
}

export const chat = async (params) => {
  // Встроенный помощник (tier helper, только текст) отвечает агент Hermes; при сбое — обычная цепочка. Вопрос с фото —
  // сразу обычной цепочкой моделей: фото человека в Hermes не уходят.
  const photos = params.messages.some((m) => m.image);
  if (params.tier === 'helper' && hasHermes() && !photos) {
    try {
      markUnmetered(); addUnmeteredEstimate('hermes');
      return await hermes.chat(params);
    } catch (error) {
      if (error?.streamStarted) throw error; // стрим уже шёл — цепочку не переключаем
      console.warn(`[ai] hermes failed: ${error.message}`);
    }
  }
  return withFallback((api) => api.chat(params), { needsVision: photos });
};
/** `params.model` — the model the app picked (OpenRouter only); `params.meta` receives the provider and the model that answered. */
export const json = (params) => withFallback((api, name) => {
  if (params.meta) params.meta.provider = name;
  return api.json(params);
}, { needsVision: params.messages.some((m) => m.image), trusted: params.trusted === true });
/**
 * Ответ Ники: у OpenRouter — потоком, с близнецом и запасной моделью, у остальных — обычный JSON. Все поставщики вместе — в пределах срока:
 * приложение дольше не ждёт, а за ответ, который не дошёл, вопрос всё равно списался бы.
 */
export const quickJSON = (params) => {
  const until = Date.now() + (params.timeoutMs ?? 20_000) + 3_000;
  return withFallback(async (api) => {
    if (api.quickJSON) return api.quickJSON(params);
    let timer;
    const late = new Promise((_, reject) => { timer = setTimeout(() => reject(new ApiError(502, 'ИИ отвечал слишком долго. Попробуйте ещё раз.', { retryable: true })), Math.max(0, until - Date.now())); });
    try { return await Promise.race([api.json(params), late]); } finally { clearTimeout(timer); }
  }, { needsVision: params.messages.some((m) => m.image) });
};
/** Прогрев подсказки Ники (providers/openrouter.js, warm): есть ли смысл — отвечает ли Claude через OpenRouter — и сам запрос. */
export const canWarm = () => activeProviders()[0] === 'openrouter' && openrouter.canWarm();
export const warm = (params) => openrouter.warm(params);
/**
 * Смета по документам и цены: Hermes (профиль smeta-json) первым, при сбое — обычная цепочка. Запрос с картинками (лист
 * чертежа без текстового слоя, сортировка листов) — только моделям, которые видят картинки: Hermes их не видит, но ответил
 * бы правильным по форме JSON с выдуманными позициями, и запасная цепочка не включилась бы. Числа сметы — trusted.
 */
export const smetaJson = (params) =>
  hasHermesJson() && !params.messages.some((m) => m.image)
    ? withFallback((api, name) => {
        if (params.meta) params.meta.provider = name;
        // Модель, выбранная в приложении, относится к OpenRouter: Hermes отвечает своей моделью.
        return api.json(name === 'hermes' ? { ...params, model: undefined } : params);
      }, { forceHermes: true, trusted: true })
    : json({ ...params, trusted: true });
export const generateImage = (params) => withFallback((api) => api.generateImage(params), { needsImages: true });
