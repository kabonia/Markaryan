// Yandex AI Studio: YandexGPT through the OpenAI‑compatible API, Qwen for photos, Alice AI ART for pictures.
// Docs: https://aistudio.yandex.ru/docs/ru/ai-studio/
import { config } from '../config.js';
import { ApiError, request, readJSON, readSSE, parseLooseJSON } from '../util.js';

let workingBase = null;
const modelURI = (name) => (name.includes('://') ? name : `gpt://${config.yandex.folderId}/${name}`);
const headers = (extra = {}) => ({
  Authorization: `Api-Key ${config.yandex.apiKey}`,
  'OpenAI-Project': config.yandex.folderId,
  'x-folder-id': config.yandex.folderId,
  'Content-Type': 'application/json',
  ...extra,
});

async function call(path, body, accept = 'application/json') {
  const bases = workingBase ? [workingBase, ...config.yandex.bases.filter((b) => b !== workingBase)] : config.yandex.bases;
  let last;
  for (const base of bases) {
    const response = await request(`${base}${path}`, { method: 'POST', headers: headers({ Accept: accept }), body: JSON.stringify(body) });
    if (response.status === 404) { last = response; continue; }
    workingBase = base;
    return response;
  }
  return last;
}

function failure(status, body) {
  const message = body?.error?.message || body?.message || body?.raw || '';
  if (status === 401 || status === 403) return new ApiError(502, 'YandexGPT: доступ отклонён. Проверьте API‑ключ, folder id и роль ai.languageModels.user.');
  if (status === 429) return new ApiError(429, 'YandexGPT: слишком много запросов. Подождите минуту.', { retryable: true });
  if (status >= 500) return new ApiError(502, `YandexGPT временно недоступен (${status}).`, { retryable: true });
  return new ApiError(502, `YandexGPT: ${message || `ошибка ${status}`}`);
}

function toMessages(system, messages) {
  const result = system ? [{ role: 'system', content: system }] : [];
  for (const message of messages) {
    const role = message.role === 'assistant' ? 'assistant' : 'user';
    if (message.image) {
      result.push({ role, content: [
        { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${message.image}` } },
        { type: 'text', text: message.text || '(без текста)' },
      ] });
    } else {
      result.push({ role, content: message.text || '(без текста)' });
    }
  }
  return result;
}

const pickModel = (messages) => modelURI(messages.some((m) => m.image) ? config.yandex.visionModel : config.yandex.model);

export async function chat({ system, messages, maxTokens = 2000, onDelta }) {
  const body = { model: pickModel(messages), messages: toMessages(system, messages), max_tokens: Math.min(maxTokens, 8000), temperature: 0.4, stream: Boolean(onDelta) };
  const response = await call('/chat/completions', body, onDelta ? 'text/event-stream' : 'application/json');
  if (!response.ok) throw failure(response.status, await readJSON(response));
  if (!onDelta) return (await readJSON(response))?.choices?.[0]?.message?.content ?? '';
  let full = '';
  await readSSE(response, (payload) => {
    if (payload === '[DONE]') return false;
    try {
      const delta = JSON.parse(payload)?.choices?.[0]?.delta?.content;
      if (delta) { full += delta; onDelta(delta); }
    } catch { /* ignore */ }
    return true;
  });
  return full;
}

export async function json({ system, messages, schema, name = 'result', maxTokens = 8000 }) {
  const base = { model: pickModel(messages), messages: toMessages(`${system}\n\nОтветь ТОЛЬКО одним JSON‑объектом по схеме, без текста вокруг.`, messages), max_tokens: Math.min(maxTokens, 8000), temperature: 0.3 };
  let response = await call('/chat/completions', { ...base, response_format: { type: 'json_schema', json_schema: { name, schema } } });
  if (response.status === 400) response = await call('/chat/completions', { ...base, response_format: { type: 'json_object' } });
  const result = await readJSON(response);
  if (!response.ok) throw failure(response.status, result);
  return parseLooseJSON(result?.choices?.[0]?.message?.content ?? '');
}

/** Alice AI ART through the OpenAI-compatible Images API (synchronous; the old async Image Generation API is retired). */
export async function generateImage({ prompt, size = '1024x1024' }) {
  const model = config.yandex.artModel.includes('://') ? config.yandex.artModel : `art://${config.yandex.folderId}/${config.yandex.artModel}`;
  const response = await call('/images/generations', { model, prompt: String(prompt).slice(0, 500), size });
  const result = await readJSON(response);
  if (!response.ok) throw failure(response.status, result);
  const image = result?.data?.[0]?.b64_json;
  if (!image) throw new ApiError(502, 'Alice AI ART не вернул изображение. Попробуйте изменить описание.');
  return image;
}

export const supportsVision = () => Boolean(config.yandex.visionModel);

// ---------- SpeechKit: озвучка (API v3, REST) ----------
// POST {YANDEX_TTS_BASE}/tts/v3/utteranceSynthesis, авторизация Api-Key. Ответ — поток JSON‑сообщений (обычно по одному
// на строку): {"result":{"audioChunk":{"data":"<base64>"},…}}; ошибка посреди потока — {"error":{…}}. Части звука склеиваются.
// Docs: https://yandex.cloud/ru/docs/speechkit/tts-v3/api-ref/rest/Synthesizer/utteranceSynthesis

/** Голоса SpeechKit по языку: русский — alena/filipp (переопределяются в .env), английский — john; других языков нет. */
export function speechVoice(voice, language) {
  const t = config.yandex.tts;
  // Английский у SpeechKit — только мужской голос (john): женский голос помощника им не подменяем.
  if (language === 'en') return voice === 'male' ? { voice: 'john', role: '' } : null;
  if (language && language !== 'ru') return null;
  return voice === 'male' ? { voice: t.male, role: t.maleRole } : { voice: t.female, role: t.femaleRole };
}

/**
 * Достаёт из ответа SpeechKit все JSON‑объекты верхнего уровня (по строкам, «склеенные» без переводов строк,
 * в массиве или с переносами внутри) и собирает звук. Ошибка в потоке — исключение.
 */
export function parseSpeechChunks(text) {
  const objects = [];
  let depth = 0, start = -1, inString = false, escaped = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (ch === '\\') escaped = true;
      else if (ch === '"') inString = false;
      continue;
    }
    if (ch === '"') inString = true;
    else if (ch === '{') { if (depth === 0) start = i; depth += 1; }
    else if (ch === '}' && depth > 0) {
      depth -= 1;
      if (depth === 0 && start >= 0) {
        try { objects.push(JSON.parse(text.slice(start, i + 1))); } catch { /* битый кусок пропускаем */ }
        start = -1;
      }
    }
  }
  const parts = [];
  for (const object of objects) {
    const error = object?.error;
    if (error) throw new ApiError(502, `SpeechKit: ${error.message || error.grpcCode || 'ошибка озвучки'}`, { retryable: true });
    const data = (object?.result ?? object)?.audioChunk?.data;
    if (typeof data === 'string' && data) parts.push(Buffer.from(data, 'base64'));
  }
  return Buffer.concat(parts);
}

export async function speech({ text, voice = 'female', emotion = 'neutral', speed = 1, language = 'ru', timeoutMs = 9_000, signal } = {}) {
  const picked = speechVoice(voice, language);
  if (!picked) throw new ApiError(502, `SpeechKit: нет голоса для языка ${language}.`);
  // Роль (эмоция) — только у голосов, которые её знают: alena — neutral/good. Извинение — нейтрально, радость — good.
  const role = picked.role && emotion === 'sorry' ? 'neutral' : picked.role;
  const hints = [{ voice: picked.voice }, ...(role ? [{ role }] : []), { speed: Math.round(Math.min(1.5, Math.max(0.8, Number(speed) || 1)) * 100) / 100 }];
  const body = {
    text,
    hints,
    outputAudioSpec: { containerAudio: { containerAudioType: 'MP3' } },
    loudnessNormalizationType: 'LUFS',
    // Длинная фраза (больше ~250 знаков) — SpeechKit сам делит её на части.
    unsafeMode: true,
  };
  const response = await request(`${config.yandex.tts.base}/tts/v3/utteranceSynthesis`, {
    method: 'POST', headers: headers({ Accept: 'application/json' }), body: JSON.stringify(body), signal,
  }, timeoutMs);
  if (!response.ok) {
    const result = await readJSON(response);
    if (response.status === 401 || response.status === 403) {
      const error = new ApiError(502, 'SpeechKit: доступ отклонён. Проверьте API‑ключ, folder id и роль ai.speechkit-tts.user.');
      error.stopProvider = true;
      throw error;
    }
    throw failure(response.status, result);
  }
  const audio = parseSpeechChunks(await response.text());
  if (audio.length < 200) throw new ApiError(502, 'SpeechKit: пустой ответ озвучки.', { retryable: true });
  return { audio, type: 'audio/mpeg' };
}
