// Daily quotas per installation and per IP + a per‑minute burst limit. Saved to disk so a restart does not reset them.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError } from './util.js';

const file = path.join(config.dataDir, 'usage.json');
let state = { day: today(), counts: {} };
const minute = new Map(); // key → [timestamps]

function today() { return new Date().toISOString().slice(0, 10); }

try {
  fs.mkdirSync(config.dataDir, { recursive: true });
  const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (saved.day === today()) state = saved;
} catch { /* first start */ }

let dirty = false;
setInterval(() => {
  // Счётчики «в минуту» старше минуты не нужны: без уборки Map рос на каждый новый номер установки навсегда.
  const now = Date.now();
  for (const [key, list] of minute) if (!list.length || now - list[list.length - 1] > 60_000) minute.delete(key);
  if (!dirty) return;
  dirty = false;
  fs.writeFile(file, JSON.stringify(state), () => {});
}, 15_000).unref();

const LABELS = { search: 'поисков вакансий', chat: 'вопросов ИИ', json: 'проектов дизайна', vision: 'анализов фото', imageEdit: 'фотореалистичных визуализаций', image: 'картинок', smeta: 'смет по документам', smetaQuote: 'оценок смет по документам', photo3d: 'сборок 3D на видеокарте', walk: 'кино‑прогулок', enhance: 'улучшений до 4K', finish: 'примерок отделки', assistant: 'вопросов голосовому помощнику', tts: 'озвучек ответов помощника', scanDetails: 'разборов деталей по скану', prompt: 'переводов пожеланий к картинке' };
/** Виды со своей защитой от зацикливания в минуту (озвучка идёт фраза за фразой и не должна съедать общий лимит). */
const OWN_BURST = { tts: () => config.limits.ttsPerMinute };
/**
 * Бесплатные виды, за которые платим мы, — ещё и общий потолок суток на всех и строгий потолок на адрес: номер
 * установки меняется бесплатно, поэтому лимит «на установку» сам по себе их не держит. Озвучка: 300 фраз в сутки на
 * адрес (не ×4) и не больше LIMIT_TTS_GLOBAL на всех.
 */
const GLOBAL = { tts: () => Number(process.env.LIMIT_TTS_GLOBAL || 5000) }; // голос ответов на бесплатные вопросы — тоже сюда
const IP_MULTIPLIER = { tts: 1 };

/** Оплаченных вызовов в минуту с одной установки — защита от зацикливания (бот, ошибка в приложении), не лимит. */
const PER_MINUTE_PAID = Number(process.env.LIMIT_PER_MINUTE_PAID || 60);

/** Пределы «в минуту» для приложения (/v1/ai/capabilities → rate): оно держит темп кадров рендера ниже них. */
export function perMinuteLimits() {
  return { perMinute: config.limits.perMinute, perMinutePaid: PER_MINUTE_PAID };
}

function burst(installId, max) {
  const now = Date.now();
  const recent = (minute.get(installId) || []).filter((t) => now - t < 60_000);
  // code 'busy' — приложение подождёт и повторит тем же ключом задачи (кадр рендера не станет точным 3D).
  if (recent.length >= max) throw new ApiError(429, 'Слишком много запросов подряд. Подождите минуту.', { code: 'busy', retryable: true });
  recent.push(now);
  minute.set(installId, recent);
}

/**
 * Вызов, оплаченный кредитами или пакетом: без дневных лимитов — человек делает сколько хочет и каждый раз платит
 * (вызов не дороже своей цены, см. billing.js). Остаётся только защита от зацикливания.
 */
export function consumePaid(installId) {
  burst(installId, PER_MINUTE_PAID);
}

/** Бесплатный вызов (квота дня, оплата выключена): 429 с понятным текстом, когда дневной лимит исчерпан; иначе считаем. */
export function consume(kind, installId, ip) {
  if (state.day !== today()) state = { day: today(), counts: {} };
  const limit = config.limits[kind] ?? 50;
  if (OWN_BURST[kind]) burst(`${installId}:${kind}`, OWN_BURST[kind]());
  else burst(installId, config.limits.perMinute);

  const byInstall = `${kind}:i:${installId}`;
  const byIP = `${kind}:ip:${ip}`;
  if ((state.counts[byInstall] || 0) >= limit) {
    throw new ApiError(429, `Дневной лимит ${LABELS[kind] || 'запросов'} исчерпан (${limit}). Попробуйте завтра.`);
  }
  if ((state.counts[byIP] || 0) >= limit * (IP_MULTIPLIER[kind] ?? config.limits.ipMultiplier)) {
    throw new ApiError(429, 'С этой сети сегодня слишком много запросов. Попробуйте завтра.');
  }
  const byAll = `${kind}:all`;
  if (GLOBAL[kind] && (state.counts[byAll] || 0) >= GLOBAL[kind]()) {
    throw new ApiError(429, `Сегодня лимит ${LABELS[kind] || 'запросов'} исчерпан у всех. Попробуйте завтра.`);
  }
  state.counts[byInstall] = (state.counts[byInstall] || 0) + 1;
  state.counts[byIP] = (state.counts[byIP] || 0) + 1;
  if (GLOBAL[kind]) state.counts[byAll] = (state.counts[byAll] || 0) + 1;
  dirty = true;
}

/**
 * Голос ответа Ники (answer-voice.js): фраза входит в вопрос, поэтому дневного лимита на установку и адрес у неё нет —
 * только защита от зацикливания в минуту и, пока вопрос бесплатный, общий потолок озвучки суток.
 */
export function consumeAnswerVoice(installId, { paid = false } = {}) {
  if (state.day !== today()) state = { day: today(), counts: {} };
  burst(`${installId}:tts`, OWN_BURST.tts());
  if (paid) return;
  if ((state.counts['tts:all'] || 0) >= GLOBAL.tts()) throw new ApiError(429, `Сегодня лимит ${LABELS.tts} исчерпан у всех. Попробуйте завтра.`);
  state.counts['tts:all'] = (state.counts['tts:all'] || 0) + 1;
  dirty = true;
}
/** Фраза ответа не озвучилась — общий счётчик суток назад. */
export function refundAnswerVoice({ paid = false } = {}) {
  if (paid || !(state.counts['tts:all'] > 0)) return;
  state.counts['tts:all'] -= 1;
  dirty = true;
}

/** Gives the quota back when the AI itself failed (the user should not pay for our errors). */
export function refund(kind, installId, ip) {
  for (const key of [`${kind}:i:${installId}`, `${kind}:ip:${ip}`, ...(GLOBAL[kind] ? [`${kind}:all`] : [])]) {
    if (state.counts[key] > 0) state.counts[key] -= 1;
  }
  dirty = true;
}

export function remaining(installId) {
  const result = {};
  for (const kind of Object.keys(LABELS)) result[kind] = Math.max(0, (config.limits[kind] ?? 0) - (state.counts[`${kind}:i:${installId}`] || 0));
  return result;
}
