// Озвучка ответов голосового помощника (POST /v1/ai/tts): живой голос вместо голоса iPhone.
// Голоса по порядку TTS_PROVIDERS (OpenRouter — модели OPENROUTER_TTS_MODELS по очереди, затем Yandex SpeechKit): первый —
// голос помощника, остальные — запасные, когда он не ответил. Готовые фразы лежат в кэше на диске (DATA_DIR/tts-cache):
// ключ — sha256 от текста, голоса, интонации, скорости, языка и того, КТО озвучил (провайдер, модель, голос). Фраза,
// которую когда‑то сказал запасной голос или прежняя модель, не звучит вместо голоса помощника: голос не скачет от фразы
// к фразе. «Готово», «Секунду» и другие частые фразы второй раз не синтезируются и не тратят ни деньги, ни дневной
// лимит. Кэш ограничен по размеру и сроку, старые (давно не звучавшие) фразы удаляются первыми. В ответе — метка
// голоса (X-TTS-Voice) и пометка запасного (X-TTS-Fallback): приложение держит свой кэш только голосом помощника.
// Один голос на разговор: приложение присылает метку голоса, которым уже идёт разговор (prefer), — он первый в очереди;
// осёкся быстро — ещё одна попытка им же, и только потом запасной. Голос не скачет туда‑обратно посреди разговора.
// Страховка скорости (TTS_HEDGE_MS): модель OpenRouter молчит дольше — рядом запускается следующая, звучит ответившая
// первой; приложение продолжает разговор её голосом, а фраза опоздавшей ложится в кэш её голосом.
// Один голос навсегда (`lock: true` — так просят новые версии приложения): только голос помощника — без запасной модели,
// без другого провайдера и без страховки скорости; быстрая осечка — ещё попытка им же. Не вышло — ошибка: приложение
// покажет ответ текстом, но другим голосом не заговорит.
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
  // Метка голоса, которым уже идёт разговор (X-TTS-Voice прошлого ответа): им и продолжаем.
  const prefer = typeof body.prefer === 'string' && /^[0-9a-f]{12}$/.test(body.prefer) ? body.prefer : null;
  // Только голос помощника, никаких запасных.
  const lock = body.lock === true;
  return { text, voice, emotion, speed, language, ...(prefer ? { prefer } : {}), ...(lock ? { lock } : {}) };
}

/** Ключ кэша — что, как и каким голосом сказано (`speaker` — id голоса из `voices`, по умолчанию — голос помощника). */
export const cacheKey = ({ text, voice, emotion, speed, language }, speaker = voices({ voice, language })[0]?.id || '-') =>
  crypto.createHash('sha256').update(JSON.stringify([text, voice, emotion, speed, language, speaker])).digest('hex');

/** Короткая метка голоса для приложения: тот же голос — та же метка; внутренние имена моделей наружу не уходят. */
export const voiceTag = (id) => crypto.createHash('sha256').update(String(id)).digest('hex').slice(0, 12);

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

const PROVIDERS = { openrouter: () => hasOpenRouter() && config.openrouter.ttsModels.length > 0, yandex: hasYandex };

/** Какие провайдеры озвучки сейчас настроены (по порядку TTS_PROVIDERS). */
export const activeProviders = () => config.tts.providers.filter((name) => PROVIDERS[name]?.());
export const available = () => activeProviders().length > 0;

/**
 * Кто может сказать фразу этим голосом и на этом языке, по порядку: у OpenRouter — каждая модель, у SpeechKit — его
 * голос. id — «провайдер:модель:голос»: первый в настройке (primary) — голос помощника, остальные — запасные. Голоса
 * другого пола нет (у SpeechKit для английского только мужской) — такой провайдер не в списке. `prefer` — метка голоса
 * разговора: он первый в очереди (разговор, начатый запасным голосом, им и продолжается). `lock` — только голос
 * помощника (первый в настройке), `prefer` не в счёт.
 */
export function voices({ voice = 'female', language = 'ru', prefer, lock } = {}) {
  const list = [];
  const add = (candidate) => list.push({ ...candidate, primary: list.length === 0 });
  for (const name of activeProviders()) {
    if (name === 'openrouter') {
      for (const model of config.openrouter.ttsModels) {
        const speaker = openrouter.speechVoice(model, voice, language);
        if (speaker) add({ provider: name, model, id: `openrouter:${model}:${speaker}` });
      }
    } else if (name === 'yandex') {
      const picked = yandex.speechVoice(voice, language);
      if (picked) add({ provider: name, id: `yandex:${picked.voice}` });
    }
  }
  if (lock) return list.slice(0, 1);
  const at = prefer ? list.findIndex((candidate) => voiceTag(candidate.id) === prefer) : -1;
  if (at > 0) list.unshift(...list.splice(at, 1));
  return list;
}

/** Одна попытка одним голосом. */
function attempt(candidate, input, timeoutMs) {
  if (candidate.provider === 'openrouter') return openrouter.speech({ ...input, model: candidate.model, timeoutMs });
  markUnmetered();
  addUnmeteredEstimate('yandexTts');
  return yandex.speech({ ...input, timeoutMs });
}

/** Когда голос (id) последний раз не ответил: сбоит только что — второй попытки нет, сразу запасной. */
const failedAt = new Map();

/**
 * Голоса по очереди, пока кто‑то не ответит звуком. Первый (голос разговора) после быстрой осечки пробуется ещё раз,
 * если не сбоил только что: из‑за одного сбоя голос не меняется. Страховка скорости (TTS_HEDGE_MS): модель OpenRouter
 * молчит дольше — рядом запускается следующая модель OpenRouter, звучит ответившая первой (вторая оплачивается только
 * в такие медленные разы), а опоздавшая ложится в кэш своим голосом. Другой провайдер — только когда все замолчали.
 * Ключ или деньги провайдера кончились — его другие модели не пробуем. Следующий голос сначала ищется в кэше.
 * Возвращает {audio, type, provider, cached, voice, fallback}; fallback — сказал не голос помощника.
 */
function synthesize(input, list) {
  const deadline = Date.now() + config.tts.deadlineMs;
  const hedge = config.tts.hedgeMs;
  const queue = [...list];
  const stopped = new Set();
  const flying = new Set();
  // Один голос (`lock`) — второй попытке им же ничто не мешает: запасного всё равно нет.
  let retry = input.lock || Date.now() - (failedAt.get(list[0].id) ?? 0) > 30_000;
  let done = false;
  let lastError;
  let timer;
  return new Promise((resolve, reject) => {
    const finish = (settle, value) => { if (done) return; done = true; clearTimeout(timer); settle(value); };
    // Рядом говорят только модели OpenRouter: другой провайдер (SpeechKit) ждёт, пока все не замолчат.
    const together = (candidate) => candidate.provider === 'openrouter' && [...flying].every((c) => c.provider === 'openrouter');
    const launch = () => {
      clearTimeout(timer);
      if (done) return;
      while (queue.length && stopped.has(queue[0].provider)) queue.shift();
      const candidate = queue[0];
      if (!candidate || deadline - Date.now() < 1_500) {
        if (!flying.size) finish(reject, lastError || new ApiError(504, 'Озвучка не успела. Попробуйте ещё раз.', { retryable: true }));
        return;
      }
      if (flying.size && !together(candidate)) return;
      queue.shift();
      const key = cacheKey(input, candidate.id);
      const fallback = !candidate.primary;
      // Фразу голоса разговора `speak` уже искал в кэше; у следующих голосов — своя.
      const hit = candidate === list[0] ? null : cached(key);
      if (hit) { finish(resolve, { ...hit, voice: candidate.id, fallback }); return; }
      flying.add(candidate);
      const started = Date.now();
      if (hedge > 0 && candidate.provider === 'openrouter') timer = setTimeout(launch, hedge);
      Promise.resolve().then(() => attempt(candidate, input, Math.min(config.tts.attemptMs, deadline - Date.now()))).then(
        (result) => {
          flying.delete(candidate);
          const value = { ...result, provider: candidate.provider };
          remember(key, value);
          finish(resolve, { ...value, cached: false, voice: candidate.id, fallback });
        },
        (error) => {
          flying.delete(candidate);
          failedAt.set(candidate.id, Date.now());
          if (done) return;
          lastError = error;
          console.warn(`[tts] ${candidate.provider}${candidate.model ? ` ${candidate.model}` : ''}: ${error.message}`);
          if (error.stopProvider || error.outOfFunds) stopped.add(candidate.provider);
          // Голос разговора осёкся быстро, а рядом никто не говорит — короткая пауза и ещё попытка им же. Долго не
          // отвечал — второй раз ждать нечего, следующий голос.
          if (candidate === list[0] && retry && !stopped.has(candidate.provider) && !flying.size && Date.now() - started <= 3_000) {
            retry = false;
            queue.unshift(candidate);
            clearTimeout(timer);
            timer = setTimeout(launch, 250);
            return;
          }
          launch();
        },
      );
    };
    launch();
  });
}

/** Готовая фраза голосом разговора (prefer), иначе голосом помощника — или null (другие голоса не в счёт). */
export function cachedVoice(input) {
  const first = voices(input)[0];
  if (!first) return null;
  const hit = cached(cacheKey(input, first.id));
  return hit ? { ...hit, voice: first.id, fallback: !first.primary } : null;
}

const inflight = new Map();

/**
 * Озвучить фразу голосом разговора (prefer) или помощника: из кэша, либо дождаться такой же, что уже озвучивается, либо
 * синтезировать (перед этим — `beforeSynthesis()`: дневной лимит; он может отказать 429) и положить в кэш. Этот голос
 * не ответил — следующий по очереди. Возвращает {audio, type, provider, cached, voice, fallback}.
 */
export async function speak(input, { beforeSynthesis } = {}) {
  const list = voices(input);
  if (!list.length) throw new ApiError(503, 'Озвучка на сервере не настроена.');
  const key = cacheKey(input, list[0].id);
  const hit = cached(key);
  if (hit) return { ...hit, voice: list[0].id, fallback: !list[0].primary };
  // С `lock` и без — разные задания: одному запасной голос нельзя, другому без него — тишина.
  const flight = input.lock ? `${key}:lock` : key;
  if (inflight.has(flight)) return { ...(await inflight.get(flight)), cached: true };
  beforeSynthesis?.();
  const job = synthesize(input, list);
  inflight.set(flight, job);
  try { return await job; } finally { inflight.delete(flight); }
}
