// Что озвучивается без счёта: частые фразы самого приложения — оно скачивает их заранее, чтобы они звучали сразу и без
// связи, — и фраза, которую сервер этой установке уже озвучивал (звук не дошёл до телефона, голос сменился): второй раз она
// не тратит ни запас ответа, ни дневной лимит озвучки. Остальные — из запаса голоса у ответа (answer-voice.js) или из
// дневного лимита. Кредиты и вопросы дня голос не тратит никогда.
import { cacheKey } from './tts.js';

/**
 * Фразы приложения, как оно их присылает (Views/VoiceAssistant.swift, warmUpVoice): «Секунду…», «Готово.», прощания —
 * целиком и, для прежних сборок, по предложениям. Новая фраза прогрева в приложении — строкой сюда, на всех четырёх языках.
 */
const OWN = {
  ru: ['Секунду…', 'Так, сейчас посмотрю.', 'Минутку.', 'Готово.', 'Пожалуйста!', 'Если что — я рядом.', 'Хорошо.', 'Я рядом, если понадоблюсь.',
    'Всегда рада помочь!', 'Всегда рад помочь!', 'Готово, теперь говорю женским голосом.', 'Готово, теперь говорю мужским голосом.', 'Спасибо!', 'Теперь я понимаю любые просьбы.',
    'Пожалуйста! Если что — я рядом.', 'Хорошо. Я рядом, если понадоблюсь.', 'Спасибо! Теперь я понимаю любые просьбы.'],
  en: ['One second…', 'Okay, let me check.', 'Just a moment.', 'Done.', "You're welcome!", "I'm here if you need me.", 'Okay.', 'Always happy to help!',
    'Done, now I speak in a female voice.', 'Done, now I speak in a male voice.', 'Thank you!', 'Now I understand any request.',
    "You're welcome! I'm here if you need me.", "Okay. I'm here if you need me.", 'Thank you! Now I understand any request.'],
  es: ['Un segundo…', 'A ver, déjame mirar.', 'Un momento.', 'Listo.', '¡De nada!', 'Aquí estoy si me necesitas.', 'Vale.', 'Estoy aquí si me necesitas.',
    '¡Siempre encantada de ayudar!', '¡Siempre encantado de ayudar!', 'Listo, ahora hablo con voz femenina.', 'Listo, ahora hablo con voz masculina.', '¡Gracias!', 'Ahora entiendo cualquier petición.',
    '¡De nada! Aquí estoy si me necesitas.', 'Vale. Estoy aquí si me necesitas.', '¡Gracias! Ahora entiendo cualquier petición.'],
  zh: ['稍等…', '好，我看一下。', '请稍候。', '完成了。', '不客气！有需要随时找我。', '好的。需要我的时候我就在。', '随时乐意帮忙！', '好了，我现在用女声说话。', '好了，我现在用男声说话。', '谢谢！现在我能听懂任何请求了。'],
};
const own = Object.fromEntries(Object.entries(OWN).map(([language, phrases]) => [language, new Set(phrases)]));
/** Фраза самого приложения, а не ответ помощника. */
export const isOwn = ({ text, language }) => Boolean(own[language]?.has(text));

// ---------- уже озвученные ----------
const KEEP_MS = 24 * 3_600_000;
const MAX = 50_000;
const paid = new Map(); // установка и ключ фразы → когда озвучили
/** Без метки голоса: сменились настройки голоса — та же фраза второй раз не считается. */
const keyOf = (installId, input) => `${installId}\n${cacheKey(input, 'paid')}`;

export function wasPaid(installId, input, now = Date.now()) {
  const at = paid.get(keyOf(installId, input));
  return at !== undefined && now - at < KEEP_MS;
}
export function notePaid(installId, input, now = Date.now()) {
  if (paid.size >= MAX) for (const [key, at] of paid) { if (now - at >= KEEP_MS || paid.size >= MAX) paid.delete(key); else break; }
  paid.delete(keyOf(installId, input));
  paid.set(keyOf(installId, input), now);
}
/** Установка удалила свои данные. */
export function forgetInstall(installId) {
  for (const key of paid.keys()) if (key.startsWith(`${installId}\n`)) paid.delete(key);
}
