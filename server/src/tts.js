// Озвучка ответов голосового помощника (POST /v1/ai/tts): живой голос вместо голоса iPhone.
// Голос ОДИН — всегда и для всех сборок: первый, кто настроен (OPENROUTER_TTS_MODELS, затем SpeechKit) и у кого есть голос
// нужного пола и языка. Запасного голоса нет: не вышло — ошибка, приложение покажет ответ текстом. Поля старых сборок
// `lock` и `prefer` принимаются и ничего не меняют.
// Голос РОВНЫЙ: устойчивость голоса задаёт сервер (providers/openrouter.js, `speechStyle`), пометок настроения нет, поле
// `emotion` не действует — «Готово» звучит одинаково, что бы ни случилось. Как звучит голос, входит в его id: сменили
// модель, голос или устойчивость — меняются ключ кэша и метка X-TTS-Voice, прежние фразы не звучат ни здесь, ни в телефоне.
// Быстрый: `stream: true` — звук отдаётся по мере готовности (первый — через доли секунды, вся фраза готовится 1,5–3 с), те
// же байты mp3, только раньше. Без `stream` — целиком, как раньше. Готовая фраза ложится в кэш на диске; фраза, которая ещё
// готовится, — общая для всех, кто её спросит (повтор после обрыва связи получает тот же звук с начала, второй раз не платим).
// Близнец (TTS_TWIN_MS): за это время нет первого звука — рядом уходит точно такой же запрос тем же голосом, звучит
// начавший первым, второй прерывается.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config, hasOpenRouter, hasYandex } from './config.js';
import { ApiError, markUnmetered, addUnmeteredEstimate } from './util.js';
import { unavailable } from './ai-switch.js';
import * as openrouter from './providers/openrouter.js';
import * as yandex from './providers/yandex.js';

export const MAX_TEXT = 700;
export const VOICES = ['female', 'male'];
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

/** Проверка запроса: {text, voice, speed, language}; плохое — 400 с понятным текстом. `emotion`, `lock`, `prefer` не в счёт. */
export function normalize(body = {}) {
  if (typeof body?.text !== 'string') throw new ApiError(400, 'Нет текста для озвучки.');
  const text = speakable(body.text);
  if (!text || !/[\p{L}\p{N}]/u.test(text)) throw new ApiError(400, 'Нет текста для озвучки.');
  const voice = VOICES.includes(body.voice) ? body.voice : 'female';
  const asked = Number(body.speed);
  const speed = Number.isFinite(asked) ? Math.round(Math.min(1.3, Math.max(0.8, asked)) * 100) / 100 : 1;
  const lang = String(body.language || 'ru').toLowerCase().split(/[-_]/)[0];
  const language = LANGUAGES.includes(lang) ? lang : 'ru';
  return { text, voice, speed, language };
}

/** Ключ кэша — что и каким голосом сказано (`id` — id голоса из `speaker`: модель, голос и как он звучит). */
export const cacheKey = ({ text, voice, speed, language }, id = speaker({ voice, language })?.id || '-') =>
  crypto.createHash('sha256').update(JSON.stringify([text, voice, speed, language, id])).digest('hex');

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
 * Голос помощника для этого пола и языка — один: {provider, model?, id}; null — такого голоса нет ни у кого. id —
 * «провайдер:модель:голос:как звучит». Голоса другого пола не берём (у SpeechKit для английского только мужской).
 */
export function speaker({ voice = 'female', language = 'ru' } = {}) {
  for (const provider of activeProviders()) {
    if (provider === 'openrouter') {
      for (const model of config.openrouter.ttsModels) {
        const name = openrouter.speechVoice(model, voice, language);
        const style = openrouter.speechStyle(model);
        if (name) return { provider, model, id: `openrouter:${model}:${name}${style ? `:${style}` : ''}` };
      }
    } else if (provider === 'yandex') {
      const picked = yandex.speechVoice(voice, language);
      if (picked) return { provider, id: `yandex:${picked.voice}${picked.role ? `:${picked.role}` : ''}` };
    }
  }
  return null;
}

/** Метки голоса для языка приложения (/v1/ai/capabilities): телефон знает их до первой фразы — прежние готовые фразы не звучат. */
export function labels(asked) {
  const language = LANGUAGES.includes(asked) ? asked : 'ru';
  return Object.fromEntries(VOICES.map((voice) => [voice, speaker({ voice, language })]).filter(([, who]) => who).map(([voice, who]) => [voice, voiceTag(who.id)]));
}

// ---------- звук, который ещё готовится ----------

/** Растущий звук: что уже пришло, отдаётся сразу; кто подключился позже — слышит с начала. Обрыв — исключение у всех. */
class Live {
  chunks = [];
  done = false;
  error = null;
  waiting = new Set();
  wake() { for (const go of this.waiting) go(); this.waiting.clear(); }
  push(chunk) { this.chunks.push(chunk); this.wake(); }
  end(error = null) { this.error = error; this.done = true; this.wake(); }
  async* [Symbol.asyncIterator]() {
    for (let i = 0; ;) {
      while (i < this.chunks.length) yield this.chunks[i++];
      if (this.error) throw this.error;
      if (this.done) return;
      await new Promise((go) => { this.waiting.add(go); });
    }
  }
}

/** Одна попытка голосом помощника; `onAudio(chunk, type, exact)` — звук по мере прихода (false в ответ — больше не нужен). */
async function attempt(who, input, { signal, onAudio }) {
  if (who.provider === 'openrouter') {
    return openrouter.speech({ ...input, model: who.model, timeoutMs: config.tts.attemptMs, firstMs: config.tts.firstMs, idleMs: config.tts.idleMs, signal, onAudio });
  }
  markUnmetered();
  addUnmeteredEstimate('yandexTts');
  const result = await yandex.speech({ ...input, timeoutMs: Math.min(config.tts.attemptMs, config.tts.deadlineMs), signal });
  onAudio(result.audio, result.type);
  return result;
}

/** Попыток тем же голосом до первого звука: сама, повтор после осечки и близнец. */
const STARTS = 3;

/**
 * Озвучить голосом `who` в `live`. До первого звука — до трёх запросов: осечка — короткая пауза и ещё раз; долго молчит —
 * близнец рядом. Первый звук пошёл — остальные прерываются; оборвалось посреди фразы — ошибка (другой дубль встык звучал бы
 * как другой голос). `started(type, exact)` — первый звук. Возвращает {audio, type, exact}.
 */
function synthesize(input, who, live, started) {
  const deadline = Date.now() + config.tts.deadlineMs;
  const flying = new Set();
  let starts = 0;
  let winner = null;
  let timer;
  return new Promise((resolve, reject) => {
    const launch = () => {
      clearTimeout(timer);
      if (winner || starts >= STARTS) return;
      starts += 1;
      const stop = new AbortController();
      flying.add(stop);
      // SpeechKit отдаёт фразу только целиком: на длинной «первого звука» честно нет дольше срока близнеца — он лишь удвоил бы расход.
      if (config.tts.twinMs > 0 && who.provider === 'openrouter') timer = setTimeout(launch, config.tts.twinMs);
      const onAudio = (chunk, type, exact = true) => {
        if (winner && winner !== stop) return false;
        if (!winner) {
          winner = stop;
          clearTimeout(timer);
          for (const other of flying) if (other !== stop) other.abort();
          started(type, exact);
        }
        live.push(chunk);
        return true;
      };
      Promise.resolve().then(() => attempt(who, input, { signal: stop.signal, onAudio })).then(
        (result) => { flying.delete(stop); if (winner === stop) resolve(result); },
        (error) => {
          flying.delete(stop);
          if (winner && winner !== stop) return; // близнец прерван — уже говорит другой
          console.warn(`[tts] ${who.provider}${who.model ? ` ${who.model}` : ''}: ${error.message}`);
          const hopeless = winner === stop || error.stopProvider || error.outOfFunds || error.rejected;
          if (!hopeless && starts < STARTS && Date.now() < deadline - 1_500) {
            if (!flying.size) { clearTimeout(timer); timer = setTimeout(launch, 250); }
            return;
          }
          if (flying.size && !hopeless) return; // близнец ещё может ответить
          clearTimeout(timer);
          for (const other of flying) other.abort();
          reject(error);
        },
      );
    };
    launch();
  });
}

/** Готовая фраза голосом помощника — или null. */
export function cachedVoice(input) {
  const who = speaker(input);
  const hit = who && cached(cacheKey(input, who.id));
  return hit ? { ...hit, voice: who.id } : null;
}

/** Фразы, которые озвучиваются прямо сейчас: ключ → {live, first, whole, provider, voice}. */
const inflight = new Map();

/**
 * Озвучить фразу голосом помощника: из кэша, либо подключиться к такой же, что уже озвучивается, либо начать (перед этим —
 * `beforeSynthesis()`: лимит и списание; он может отказать). Ждёт первого звука; до него — ошибка, без звука.
 * Возвращает {type, provider, voice, exact, cached, live, whole}: `live` — звук по мере готовности, `whole` — обещание
 * всего звука, `exact` = false — провайдер не принял настройки голоса (звучит, но никто не хранит).
 */
export async function open(input, { beforeSynthesis } = {}) {
  const who = speaker(input);
  if (!who) throw unavailable('tts', 'Голос сейчас недоступен. Ответ можно прочитать.');
  const key = cacheKey(input, who.id);
  const hit = cached(key);
  if (hit) return { type: hit.type, provider: hit.provider, voice: who.id, cached: true, live: null, whole: Promise.resolve(hit.audio) };
  let job = inflight.get(key);
  const joined = Boolean(job);
  if (!job) {
    beforeSynthesis?.();
    const live = new Live();
    const at = Date.now();
    let first;
    job = { live };
    job.first = new Promise((resolve, reject) => { first = { resolve, reject }; });
    job.first.catch(() => {}); // ошибку до первого звука увидят те, кто её ждёт
    job.whole = synthesize(input, who, live, (type, exact) => { Object.assign(job, { type, exact, firstMs: Date.now() - at }); first.resolve(); }).then(
      (result) => {
        // В кэш — только целая и ровная фраза: обрубок или запасной вариант без настроек голоса звучал бы и дальше.
        const full = !cutShort(input.text, result);
        const keep = full && result.exact !== false;
        let audio = result.audio;
        if (full && result.type === 'audio/mpeg') {
          live.push(END);
          audio = Buffer.concat([audio, END]);
        }
        if (keep) remember(key, { ...result, audio, provider: who.provider });
        live.end();
        console.log(`[tts] первый звук ${job.firstMs} мс, всё ${Date.now() - at} мс, ${audio.length} байт, ${input.text.length} знаков${keep ? '' : ' — не в кэш'}`);
        return audio;
      },
      (error) => { live.end(error); first.reject(error); throw error; },
    ).finally(() => inflight.delete(key));
    job.whole.catch(() => {});
    inflight.set(key, job);
  }
  await job.first;
  return { type: job.type, provider: who.provider, voice: who.id, exact: job.exact, cached: joined, live: job.live, whole: job.whole };
}

/** Озвучить целиком: {audio, type, provider, cached, voice}. */
export async function speak(input, options) {
  const speech = await open(input, options);
  return { audio: await speech.whole, type: speech.type, provider: speech.provider, cached: speech.cached, voice: speech.voice };
}

/**
 * Конец фразы mp3 — пустая метка ID3v1 (128 байт с «TAG»; плееры её пропускают). Нет её в конце — звук не целый: прежние
 * версии Caddy выдают обрыв за обычный конец ответа, и по соединению телефон обрубок от целой фразы не отличит.
 */
export const END = Buffer.concat([Buffer.from('TAG'), Buffer.alloc(124), Buffer.from([12])]);
/** Звук целый: есть конец фразы. У других форматов метки нет — им верим. */
export const complete = ({ audio, type }) => type !== 'audio/mpeg' || audio.subarray(-END.length).equals(END);

/** mp3 заметно короче, чем нужно на такой текст (быстрее 40 знаков в секунду не говорит никто) — модель оборвала фразу. */
function cutShort(text, { audio, type }) {
  if (type !== 'audio/mpeg' || text.length < 40) return false;
  const kbps = mp3Bitrate(audio);
  return kbps > 0 && (audio.length * 8) / (kbps * 1000) < text.length / 40;
}

/** Поток mp3 с постоянным битрейтом: кбит/с по первому кадру; 0 — не разобрали. */
function mp3Bitrate(audio) {
  let i = audio.length > 10 && audio.toString('latin1', 0, 3) === 'ID3' ? 10 + ((audio[6] << 21) | (audio[7] << 14) | (audio[8] << 7) | audio[9]) : 0;
  for (; i + 4 < Math.min(audio.length, 4096); i += 1) {
    if (audio[i] !== 0xff || (audio[i + 1] & 0xe6) !== 0xe2) continue; // синхрослово, Layer III
    const table = (audio[i + 1] >> 3 & 3) === 3 ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
    return table[audio[i + 2] >> 4] || 0;
  }
  return 0;
}
