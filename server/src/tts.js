// Озвучка ответов голосового помощника (POST /v1/ai/tts): живой голос вместо голоса iPhone.
// Провайдеры по порядку TTS_PROVIDERS (OpenRouter — модели OPENROUTER_TTS_MODELS по очереди, затем Yandex SpeechKit);
// первый, кто ответил звуком, — ответ. Готовые фразы лежат в кэше на диске (DATA_DIR/tts-cache): ключ — sha256 от
// текста, голоса, интонации, скорости и языка (не от провайдера), поэтому «Готово», «Секунду» и другие частые фразы
// второй раз не синтезируются и не тратят ни деньги, ни дневной лимит. Кэш ограничен по размеру и сроку, старые
// (давно не звучавшие) фразы удаляются первыми. Кредиты за озвучку не списываются.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config, hasOpenRouter, hasYandex } from './config.js';
import { ApiError, markUnmetered, addUnmeteredEstimate } from './util.js';
import * as openrouter from './providers/openrouter.js';
import * as yandex from './providers/yandex.js';

export const MAX_TEXT = 700;
export const VOICES = ['female', 'male'];
export const EMOTIONS = ['neutral', 'good', 'sorry', 'excited'];
export const LANGUAGES = ['ru', 'en', 'es', 'zh'];

// ---------- запрос ----------

/** Убирает то, что не произносится: разметку, эмодзи, ссылки; длинный текст режет по концу предложения или слова. */
export function speakable(text) {
  let s = String(text ?? '')
    .replace(/https?:\/\/\S+/g, ' ')
    .replace(/[*_`#>~|]+/g, ' ')
    .replace(/\p{Extended_Pictographic}|\uFE0F|\u200D/gu, ' ')
    .replace(/\s+/g, ' ')
    .replace(/ ([,.!?…:;])/g, '$1')
    .trim();
  if (s.length > MAX_TEXT) {
    const cut = s.slice(0, MAX_TEXT);
    const sentence = Math.max(cut.lastIndexOf('. '), cut.lastIndexOf('! '), cut.lastIndexOf('? '));
    s = sentence > MAX_TEXT * 0.5 ? cut.slice(0, sentence + 1) : cut.slice(0, Math.max(cut.lastIndexOf(' '), MAX_TEXT * 0.8)).trim();
  }
  return s;
}

/** Проверка запроса: {text, voice, emotion, speed, language}; плохое — 400 с понятным текстом. */
export function normalize(body = {}) {
  if (typeof body?.text !== 'string') throw new ApiError(400, 'Нет текста для озвучки.');
  const text = speakable(body.text);
  if (!text || !/[\p{L}\p{N}]/u.test(text)) throw new ApiError(400, 'Нет текста для озвучки.');
  const voice = VOICES.includes(body.voice) ? body.voice : 'female';
  const emotion = EMOTIONS.includes(body.emotion) ? body.emotion : 'neutral';
  const asked = Number(body.speed);
  const speed = Number.isFinite(asked) ? Math.round(Math.min(1.3, Math.max(0.8, asked)) * 100) / 100 : 1;
  const lang = String(body.language || 'ru').toLowerCase().split(/[-_]/)[0];
  const language = LANGUAGES.includes(lang) ? lang : 'ru';
  return { text, voice, emotion, speed, language };
}

/** Ключ кэша — от того, ЧТО и КАК сказать, не от того, кто озвучил. */
export const cacheKey = ({ text, voice, emotion, speed, language }) =>
  crypto.createHash('sha256').update(JSON.stringify([text, voice, emotion, speed, language])).digest('hex');

// ---------- кэш на диске ----------
// Файл <ключ>.tts: первая строка — JSON {type, provider}, дальше — байты звука. Время изменения файла = когда фраза
// звучала последний раз (обновляется при каждом попадании) — по нему удаляются самые давние.

const cacheDir = () => path.join(config.dataDir, 'tts-cache');
const cacheFile = (key) => path.join(cacheDir(), `${key}.tts`);
let writesSincePrune = 0;
let lastPrune = 0;

export function cached(key) {
  const file = cacheFile(key);
  try {
    const data = fs.readFileSync(file);
    const newline = data.indexOf(0x0a);
    if (newline <= 0 || newline > 512) return null;
    const meta = JSON.parse(data.subarray(0, newline).toString('utf8'));
    const audio = data.subarray(newline + 1);
    if (audio.length < 200 || typeof meta?.type !== 'string') return null;
    if (Date.now() - fs.statSync(file).mtimeMs > config.tts.cacheDays * 86_400_000) return null;
    const now = new Date();
    try { fs.utimesSync(file, now, now); } catch { /* только отметка «звучала» */ }
    return { audio, type: meta.type, provider: String(meta.provider || 'cache'), cached: true };
  } catch { return null; }
}

function remember(key, result) {
  try {
    fs.mkdirSync(cacheDir(), { recursive: true });
    const tmp = `${cacheFile(key)}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
    fs.writeFileSync(tmp, Buffer.concat([Buffer.from(`${JSON.stringify({ type: result.type, provider: result.provider })}\n`), result.audio]));
    fs.renameSync(tmp, cacheFile(key));
    writesSincePrune += 1;
    // Уборка не на каждую запись: раз в 25 новых фраз или раз в 10 минут.
    if (writesSincePrune >= 25 || Date.now() - lastPrune > 10 * 60_000) pruneCache();
  } catch (error) { console.warn('[tts] кэш:', error.message); }
}

/**
 * Удаляет фразы старше TTS_CACHE_DAYS и, если кэш больше TTS_CACHE_MAX_MB, — давно не звучавшие, пока не станет
 * меньше 80 % предела. Возвращает {files, bytes, removed}.
 */
export function pruneCache({ maxBytes = config.tts.cacheMaxMB * 1024 * 1024, maxAgeMs = config.tts.cacheDays * 86_400_000 } = {}) {
  writesSincePrune = 0;
  lastPrune = Date.now();
  let files = [];
  try {
    files = fs.readdirSync(cacheDir()).map((name) => {
      const file = path.join(cacheDir(), name);
      try { const st = fs.statSync(file); return { file, at: st.mtimeMs, size: st.size, tmp: name.endsWith('.tmp') }; } catch { return null; }
    }).filter(Boolean).sort((a, b) => a.at - b.at);
  } catch { return { files: 0, bytes: 0, removed: 0 }; }
  let total = files.reduce((t, f) => t + f.size, 0);
  let removed = 0;
  const now = Date.now();
  const target = maxBytes * 0.8;
  let over = total > maxBytes;
  const kept = [];
  for (const f of files) {
    // Недописанный файл старше минуты — остаток упавшей записи.
    const stale = f.tmp ? now - f.at > 60_000 : now - f.at > maxAgeMs;
    if (stale || (over && !f.tmp)) {
      try { fs.rmSync(f.file); total -= f.size; removed += 1; } catch { /* уже нет */ }
      if (over && total <= target) over = false;
      continue;
    }
    kept.push(f);
  }
  return { files: kept.length, bytes: total, removed };
}

// ---------- провайдеры ----------

const PROVIDERS = {
  openrouter: { ready: () => hasOpenRouter() && config.openrouter.ttsModels.length > 0, speak: speakOpenRouter },
  yandex: { ready: hasYandex, speak: (input, options) => { markUnmetered(); addUnmeteredEstimate('yandexTts'); return yandex.speech({ ...input, ...options }); } },
};

/** Какие провайдеры озвучки сейчас настроены (по порядку TTS_PROVIDERS). */
export const activeProviders = () => config.tts.providers.filter((name) => PROVIDERS[name]?.ready());
export const available = () => activeProviders().length > 0;

/**
 * OpenRouter: модели по очереди; ключ или деньги кончились — дальше другие модели не пробуем. Модель упала — сразу
 * следующая; молчит дольше TTS_HEDGE_MS — следующая запускается рядом, отвечает первая успевшая (вторая оплачивается
 * только в такие медленные разы).
 */
function speakOpenRouter(input, { deadline }) {
  const models = config.openrouter.ttsModels;
  const hedge = config.tts.hedgeMs;
  return new Promise((resolve, reject) => {
    let next = 0;
    let running = 0;
    let done = false;
    let stop = false;
    let lastError;
    let timer;
    const finish = (settle, value) => { if (done) return; done = true; clearTimeout(timer); settle(value); };
    const launch = () => {
      clearTimeout(timer);
      if (done) return;
      const left = deadline - Date.now();
      if (stop || next >= models.length || left < 1_500) {
        if (!running) finish(reject, lastError || new ApiError(504, 'Озвучка не успела. Попробуйте ещё раз.', { retryable: true }));
        return;
      }
      const model = models[next];
      next += 1;
      running += 1;
      if (hedge > 0 && next < models.length) timer = setTimeout(launch, hedge);
      openrouter.speech({ ...input, model, timeoutMs: Math.min(config.tts.attemptMs, left) }).then(
        (result) => { running -= 1; finish(resolve, result); },
        (error) => {
          running -= 1;
          if (done) return;
          lastError = error;
          console.warn(`[tts] openrouter ${model}: ${error.message}`);
          if (error.stopProvider || error.outOfFunds) stop = true;
          launch();
        },
      );
    };
    launch();
  });
}

async function synthesize(input) {
  const names = activeProviders();
  if (!names.length) throw new ApiError(503, 'Озвучка на сервере не настроена.');
  const deadline = Date.now() + config.tts.deadlineMs;
  let lastError;
  for (const name of names) {
    const left = deadline - Date.now();
    if (left < 1_500) break;
    try {
      const result = await PROVIDERS[name].speak(input, { deadline, timeoutMs: Math.min(config.tts.attemptMs, left) });
      return { ...result, provider: name };
    } catch (error) {
      lastError = error;
      console.warn(`[tts] ${name} failed: ${error.message}`);
    }
  }
  throw lastError || new ApiError(504, 'Озвучка не успела. Попробуйте ещё раз.', { retryable: true });
}

const inflight = new Map();

/**
 * Озвучить фразу: из кэша, либо дождаться такой же, что уже озвучивается, либо синтезировать (перед этим —
 * `beforeSynthesis()`: дневной лимит; он может отказать 429) и положить в кэш. Возвращает {audio, type, provider, cached}.
 */
export async function speak(input, { beforeSynthesis } = {}) {
  const key = cacheKey(input);
  const hit = cached(key);
  if (hit) return hit;
  if (inflight.has(key)) return { ...(await inflight.get(key)), cached: true };
  beforeSynthesis?.();
  const job = (async () => {
    const result = await synthesize(input);
    remember(key, result);
    return { ...result, cached: false };
  })();
  inflight.set(key, job);
  try { return await job; } finally { inflight.delete(key); }
}
