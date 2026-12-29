// Голос ответа — заранее. Фраза Ники дописана раньше всего ответа: дальше модель пишет действия, ответ идёт до телефона, и только потом
// он просит фразу озвучить. Если у этой установки Ника говорит вслух, озвучка начинается, как только фраза закончена, и просьба
// телефона попадает в уже идущую (tts.js) — первый звук слышен раньше на время дороги и действий. В приложении менять ничего не нужно.
// Говорит ли телефон вслух и с какой скоростью, в вопросе нет — видно по прошлому ответу: телефон попросил его слово в слово. Заготовку
// не попросили — заранее больше не готовим, пока Ника снова не заговорит. Всё в памяти, вместо слов — отпечаток.
import crypto from 'node:crypto';
import * as tts from './tts.js';
import { metered } from './costs.js';

/** Микрофон молчит (спросили текстом, ответили на вопрос Ники) — разговор вслух продолжается столько после последней озвучки. */
const TALK_MS = 2 * 60_000;
const rooms = new Map();
const print = (text) => crypto.createHash('sha256').update(text).digest('base64url');

/**
 * Фраза, как её пришлёт телефон (SpeechChunker.clean в приложении); null — в ней есть то, что он переписывает словами (₽, м², 2×3, списки)
 * или делит на части. Угадывать нельзя: другая буква — другая озвучка, и платили бы дважды.
 */
export function asPhone(say, language) {
  if (!say || say.length > 680 || !/[\p{L}\p{Nd}]/u.test(say) || !/^[\p{L}\p{Nd} .,!?…:;()«»“”"'’—–‑\-+%/¡¿，。！？、；：（）《》]+$/u.test(say)) return null;
  if (/^(?:[-–—+]|\d{1,2}[.)])\s|\d\s*[xх]\s*\d|www\.|sq ft/.test(say)) return null;
  if ((language === 'en' || language === 'zh') && /[«»]|\d,\d/.test(say)) return null;
  return say.replaceAll('...', '…').replace(/\.{2,}/g, '.').replace(/([!?])\./g, '$1');
}

/** Фраза ответа готова (`say`), ответ ещё пишется. `listening` — микрофон слушает: приложение разрешило молчать на чужие слова. */
export function start(installId, say, { language, listening }, now = Date.now()) {
  const text = asPhone(say, language);
  const room = rooms.get(installId) ?? {};
  rooms.delete(installId);
  rooms.set(installId, room);
  if (rooms.size > 20_000) rooms.delete(rooms.keys().next().value);
  if (room.ready) room.asks = null; // прошлую заготовку не попросили
  Object.assign(room, { said: text && print(text), ready: null });
  if (!text || !room.asks || !(listening || now - room.at < TALK_MS)) return;
  const input = tts.normalize({ ...room.asks, text });
  if (!tts.speaker(input) || tts.cachedVoice(input)) return;
  const early = { key: tts.cacheKey(input), paid: false };
  room.ready = early;
  metered('tts', 0, async () => { await (await tts.open(input)).whole; }, { installId, free: () => !early.paid, paidBy: () => (early.paid ? 'credits' : 'free') })
    .catch(() => {}); // не вышло — телефон попросит сам
}

/** Телефон просит озвучить фразу. Готовится именно она — запись о заготовке (`paid` — за вопрос заплатили), иначе null. */
export function claim(installId, input, now = Date.now()) {
  const room = rooms.get(installId);
  if (!room?.said || room.said !== print(input.text)) return null;
  const { ready } = room, { voice, speed, language } = input;
  Object.assign(room, { ready: null, asks: { voice, speed, language }, at: now });
  return ready?.key === tts.cacheKey(input) ? ready : null;
}

/** Голос этой установке не положен (лимит) или она удалила свои данные — заранее не готовим. */
export const forgetInstall = (installId) => rooms.delete(installId);
