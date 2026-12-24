// Поддержка: человек пишет из приложения → менеджер получает в Telegram (бот, чат TELEGRAM_CHAT_ID или SUPPORT_CHAT_ID)
// вместе с номером аккаунта, балансом, пакетами и последними списаниями → отвечает ответом (reply) на сообщение бота →
// ответ появляется в приложении. Команды менеджера в ответе на обращение:
//   /кредиты 25 — начислить кредиты (компенсация), /закрыть — закрыть обращение,
//   /удалить 1005 (номер этого обращения) — удалить все данные человека с сервера вместе с обращениями (erase.js).
// С сайта (/support) пишут с контактом — ответ уходит письмом, звонком или в Telegram со страницы обращения — или с
// номером аккаунта: тогда обращение видно и в приложении. /аккаунт SP‑… — привязать позже.
// Хранится в DATA_DIR/support.json (фото — DATA_DIR/support-photos). Лимиты: 5 новых обращений и 40 сообщений в сутки.
// SUPPORT_TELEGRAM=minimal (по умолчанию): в Telegram уходит только «обращение №N · экран X», без текста, фото и
// аккаунта; читать и отвечать — на странице /support/admin (пароль SUPPORT_ADMIN_KEY) или ответом в Telegram.
// SUPPORT_TELEGRAM=full — как раньше, всё обращение в Telegram.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError, request } from './util.js';
import * as billing from './billing.js';
import { keepCopy, namesIn, readState, renewCopies, writeWhole } from './files.js';
import * as tenders from './tenders.js';
import { cleanText, cut, fingerprint, freeSpace, limiter } from './guard.js';
import { APP, esc, languageOf } from './page-kit.js';

export const TOPICS = {
  broken: 'Не работает функция',
  paid: 'Оплатил, но не получил результат',
  howto: 'Не разобрался, как пользоваться',
  payment: 'Оплата и возврат',
  idea: 'Предложение',
  other: 'Другое',
};
const MAX_TEXT = 2000;
const MAX_PHOTO = 1_500_000;

let state = null;
const file = () => path.join(config.dataDir, 'support.json');
const clean = (value, max) => String(value ?? '').replace(/[\u0000-\u0008\u000b-\u001f]/g, ' ').trim().slice(0, max);
const chatId = () => process.env.SUPPORT_CHAT_ID || process.env.TELEGRAM_CHAT_ID || '';
const token = () => process.env.TELEGRAM_BOT_TOKEN || '';
export const telegramFull = () => process.env.SUPPORT_TELEGRAM === 'full';
const photoDir = () => path.join(config.dataDir, 'support-photos');

/** Фото обращения — на диске сервера, менеджер смотрит его на странице обращения. Возвращает имя файла. */
function keepPhoto(t, photo) {
  if (!photo) return undefined;
  // Места почти нет: слова важнее — обращение сохранится без фото, последние мегабайты нужны балансам.
  if (freeSpace() - photo.length < 100 * 1024 * 1024) { console.warn('[support] нет места: обращение без фото'); return undefined; }
  const name = `${t.id}-${crypto.randomBytes(4).toString('hex')}.jpg`;
  fs.mkdirSync(photoDir(), { recursive: true });
  fs.writeFileSync(path.join(photoDir(), name), photo);
  return name;
}
/** Сообщение человека; фото не поместилось — это видно и ему, и менеджеру. */
function message(t, text, at, photo) {
  const photoFile = keepPhoto(t, photo);
  return { from: 'user', text: photo && !photoFile ? `${text}\n[Фото не сохранилось: на сервере нет места. Пришлите его позже.]` : text, at, photo: Boolean(photoFile), photoFile };
}
const where = (t) => t.screen || t.feature;
/** Написали с сайта и аккаунта не назвали: в приложении ответа никто не увидит. */
const outside = (t) => t.installId.startsWith('web-');

function load() {
  if (state) return state;
  ({ state } = readState(file()));
  state.tickets ||= {}; state.byMessage ||= {}; state.offset ||= 0; state.seq ||= 1000;
  return state;
}
function save() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  keepCopy(file());
  writeWhole(file(), state);
}
/** For tests: прочитать файл заново. */
export function reload() { state = null; }
/** For tests. */
export function reset() { state = { tickets: {}, byMessage: {}, offset: 0, seq: 1000 }; }

const isToday = (at) => Date.parse(at) > Date.now() - 86_400_000;
/** Сколько написано сегодня из приложения (обращения с сайта этого предела не занимают). */
const countToday = (installId, pick) => Object.values(load().tickets).filter((t) => t.installId === installId).flatMap(pick).filter(isToday).length;

/** «Удалить данные» установки (erase.js): её обращения с фото и связью с сообщениями в Telegram. */
/** Гость вошёл в аккаунт: его обращения — аккаунта. */
export function moveInstall(from, to) {
  const mine = Object.values(load().tickets).filter((t) => t.installId === from);
  for (const t of mine) t.installId = to;
  if (mine.length) save();
}
export function forgetInstall(installId, { dry = false } = {}) {
  const mine = new Set(Object.values(load().tickets).filter((t) => t.installId === installId).map((t) => t.id));
  if (!dry && mine.size) drop(mine);
  return mine.size;
}
/** Обращения (`ids`) — с фото и связью с сообщениями в Telegram. */
function drop(ids) {
  const s = load();
  for (const id of ids) delete s.tickets[id];
  for (const [message, id] of Object.entries(s.byMessage)) if (ids.has(id)) delete s.byMessage[message];
  for (const name of namesIn(photoDir())) if (ids.has(name.slice(0, 36))) fs.rmSync(path.join(photoDir(), name), { force: true });
  save();
  renewCopies(file());
}
/** Обращения живут год после последнего письма; фото без обращения не нужны вовсе. */
const KEEP_DAYS = 365;
export function cleanup(now = Date.now()) {
  const { tickets } = load(), old = Object.values(tickets).filter((t) => now - Date.parse(t.updatedAt) > KEEP_DAYS * 86_400_000).map((t) => t.id);
  if (old.length) drop(new Set(old));
  for (const name of namesIn(photoDir())) if (!Object.hasOwn(tickets, name.slice(0, 36))) fs.rmSync(path.join(photoDir(), name), { force: true });
  return old.length;
}
let eraser = null;
/** Как удалить все данные установки — для команды менеджера /удалить (ставит index.js). */
export function onErase(run) { eraser = run; }

/** Ответы менеджера после `time` — для «Что нового» (news.js): по одному на обращение, самый свежий. */
export function news(installId, time) {
  return Object.values(load().tickets).filter((t) => t.installId === installId).flatMap((t) => {
    const fresh = t.messages.filter((m) => m.from === 'manager' && Date.parse(m.at) > time), last = fresh.at(-1);
    return last ? [{ kind: 'support', id: t.id, number: t.number, title: `Обращение №${t.number}`, text: cut(last.text, 140), count: fresh.length, at: last.at }] : [];
  });
}

/** Что видит приложение: без installId и служебных полей. */
function view(t) {
  return {
    id: t.id, number: t.number, topic: t.topic, topicTitle: TOPICS[t.topic] || TOPICS.other, feature: t.feature || null,
    status: t.status, createdAt: t.createdAt, updatedAt: t.updatedAt,
    messages: t.messages.map(({ from, text, at, photo, credits }) => ({ from, text, at, photo: Boolean(photo), credits: credits || null })),
  };
}

export function list(installId) {
  return { tickets: Object.values(load().tickets).filter((t) => t.installId === installId)
    .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt)).slice(0, 30).map(view), topics: TOPICS };
}

function decodePhoto(value) {
  if (!value) return null;
  const buffer = Buffer.from(String(value), 'base64');
  if (buffer.length > MAX_PHOTO) throw new ApiError(413, 'Снимок слишком большой — до 1,5 МБ.');
  if (buffer[0] !== 0xff || buffer[1] !== 0xd8) throw new ApiError(400, 'Снимок должен быть JPEG.');
  return buffer;
}

export async function create(installId, body) {
  if (clean(body?.text, MAX_TEXT).length < 3) throw new ApiError(400, 'Опишите, что случилось.');
  if (countToday(installId, (t) => (t.site ? [] : [t.createdAt])) >= 5) throw new ApiError(429, 'Сегодня уже 5 обращений — ответим на них, а завтра можно написать снова.');
  return view(await open(installId, body));
}
/** `site` — у обращения с сайта: отпечаток адреса. */
async function open(installId, body, site) {
  const text = clean(body?.text, MAX_TEXT);
  const photo = decodePhoto(body?.photo);
  const s = load();
  const now = new Date().toISOString();
  const ticket = {
    id: crypto.randomUUID(), number: ++s.seq, installId, topic: Object.hasOwn(TOPICS, String(body?.topic)) ? body.topic : 'other',
    feature: clean(body?.feature, 80) || null, screen: clean(body?.screen, 80) || null, contact: clean(body?.contact, 120) || null,
    appVersion: clean(body?.appVersion, 30), device: clean(body?.device, 40), language: clean(body?.language, 10),
    status: 'open', createdAt: now, updatedAt: now, messages: [], ...(site ? { site } : {}),
  };
  ticket.messages.push(message(ticket, text, now, photo));
  s.tickets[ticket.id] = ticket;
  save();
  if (telegramFull()) await forward(ticket, header(ticket) + `\n\n${text}`, photo);
  else await forward(ticket, `🆘 Обращение №${ticket.number}${where(ticket) ? ` · экран «${where(ticket)}»` : ''}\n↩️ ${outside(ticket) ? `Ответить по контакту: /support/admin/${ticket.number}` : 'Прочитать: /support/admin. Ответ на это сообщение придёт в приложение.'}`);
  return ticket;
}

// ---------- обращение с сайта ----------

/** Почта, телефон и Telegram из одной строки — что нашлось. */
export function contactsIn(value) {
  let rest = cleanText(value, 200);
  const take = (pattern) => { const found = pattern.exec(rest); if (found) rest = rest.replace(found[0], ' '); return found?.[1] ?? null; };
  const email = take(/([^\s,;:<>()"'@]+@[^\s,;:<>()"'@]+\.[\p{L}\d-]{2,})/u);
  const telegram = take(/(?:t|telegram)\.me\/([a-z]\w{3,31})/i) ?? take(/@([a-z]\w{3,31})(?!\w)/i);
  const phone = (rest.match(/[+\d][\d\s().‐-―-]{6,}\d/g) || []).map(tenders.phoneFrom).find(Boolean) ?? null;
  return { email, telegram, phone };
}
const reachable = ({ email, telegram, phone }) => Boolean(email || telegram || phone);
const samePerson = (a, b) => ['email', 'telegram', 'phone'].some((k) => a[k] && a[k].toLowerCase() === b[k]?.toLowerCase());
/** Подбирать номера аккаунтов формой не выйдет: после стольких неверных — перерыв. */
const wrongCodes = limiter({ max: 10, ms: 3_600_000 });
const SITE_PER_DAY = 200;

/** Почему обращение не принято: `code` — слова страницы (pages.js), `field` — какое поле поправить. */
function refuse(status, code, field) {
  return Object.assign(new ApiError(status, 'Не получилось отправить обращение.', { code }), { field });
}
/**
 * Обращение с сайта. Нужен контакт или номер аккаунта (можно и в поле контакта). Возвращает { number, contact, inApp }.
 */
export async function fromSite({ text, contact, account, language }, ip) {
  if (clean(text, MAX_TEXT).length < 3) throw refuse(400, 'text', 'text');
  const written = cleanText(contact, 120), code = cleanText(account, 60) || /\bSP-[0-9A-F-]{8,40}/i.exec(written)?.[0] || '';
  const reach = contactsIn(written);
  if (written && !reachable(reach) && !code) throw refuse(400, 'unclear', 'contact');
  if (!written && !code) throw refuse(400, 'contact', 'contact');
  const from = fingerprint('support', ip);
  if (code && wrongCodes.full(from)) throw refuse(429, 'tries', 'account');
  const found = code ? billing.findByCode(code) : null;
  if (code && !found) { wrongCodes.add(from); throw refuse(400, 'account', 'account'); }
  const recent = Object.values(load().tickets).filter((t) => t.site && isToday(t.createdAt));
  if (recent.filter((t) => t.site.from === from).length >= 5) throw refuse(429, 'address');
  if (recent.filter((t) => samePerson(contactsIn(t.contact), reach) || t.installId === found?.installId).length >= 3) throw refuse(429, 'repeated');
  if (recent.length >= SITE_PER_DAY) throw refuse(503, 'busy');
  const ticket = await open(found?.installId ?? `web-${from}`, { text, contact: written, topic: 'other', language, screen: 'Сайт: поддержка' }, { from });
  return { number: ticket.number, contact: reachable(reach) ? written : '', inApp: Boolean(found) };
}

export async function reply(installId, id, body) {
  const t = load().tickets[id];
  if (!t || t.installId !== installId) throw new ApiError(404, 'Обращение не найдено.');
  const text = clean(body?.text, MAX_TEXT);
  if (!text) throw new ApiError(400, 'Пустое сообщение.');
  if (countToday(installId, (x) => x.messages.filter((m) => m.from === 'user').map((m) => m.at)) >= 40) throw new ApiError(429, 'Слишком много сообщений за сутки.');
  const photo = decodePhoto(body?.photo);
  const now = new Date().toISOString();
  t.messages.push(message(t, text, now, photo));
  if (t.messages.length > 200) {
    for (const old of t.messages.splice(1, t.messages.length - 200)) if (old.photoFile) fs.rmSync(path.join(photoDir(), old.photoFile), { force: true });
  }
  t.status = 'open'; t.updatedAt = now;
  if (t.site) t.site.own = true; // ответил из приложения — номер аккаунта и правда его
  save();
  if (telegramFull()) await forward(t, `💬 Обращение №${t.number} · ${billing.codeFor(t.installId)}\n\n${text}`, photo);
  else await forward(t, `💬 Обращение №${t.number}: новое сообщение`);
  return view(t);
}

/** Кто написал и с чем: строки для менеджера. */
function facts(t) {
  const acc = outside(t) ? null : billing.account(t.installId);
  const packs = Object.entries(acc?.packs || {}).filter(([, n]) => n > 0).map(([k, n]) => `${k}×${n}`).join(', ');
  const recent = billing.history(t.installId, 5).map((e) => `  ${e.at.slice(5, 16).replace('T', ' ')} ${e.type}${e.kind ? ' ' + e.kind : ''}${e.credits ? ' ' + e.credits : ''}`);
  return [
    acc ? `Аккаунт: ${acc.code} · баланс ${acc.credits} кр.${packs ? ` · пакеты: ${packs}` : ''}${acc.plan?.until ? ` · тариф до ${acc.plan.until.slice(0, 10)}` : ''}` : 'Написали с сайта, аккаунт не назвали: ответ — по контакту',
    acc && t.site && !t.site.own ? 'Номер аккаунта назвали на сайте — может быть чужим: о балансе и покупках пишите ответом в приложение, а не по контакту' : '',
    t.feature ? `Функция: ${t.feature}` : '', t.screen ? `Экран: ${t.screen}` : '',
    t.site ? `Язык ${t.language || 'ru'}` : `Версия ${t.appVersion || '—'} · ${t.device || 'iPhone'} · язык ${t.language || 'ru'}`,
    t.contact ? `Контакт: ${t.contact}` : '',
    recent.length ? `Последние операции:\n${recent.join('\n')}` : '',
  ].filter(Boolean).join('\n');
}
const header = (t) => [
  `🆘 Обращение №${t.number}: ${TOPICS[t.topic] || TOPICS.other}`, facts(t),
  outside(t) ? `↩️ Ответить по контакту: /support/admin/${t.number}`
    : `↩️ Ответьте на это сообщение — ответ придёт в приложение. /кредиты 25 — начислить, /закрыть — закрыть, /удалить ${t.number} — удалить все данные человека.`,
].join('\n');

async function forward(t, text, photo) {
  if (!token() || !chatId()) { console.warn('[support] Telegram не настроен — обращение только сохранено', t.number); return; }
  try {
    let response;
    if (photo) {
      const form = new FormData();
      form.append('chat_id', chatId());
      form.append('caption', text.slice(0, 1000));
      form.append('photo', new Blob([photo], { type: 'image/jpeg' }), 'screen.jpg');
      response = await request(`https://api.telegram.org/bot${token()}/sendPhoto`, { method: 'POST', body: form }, 30_000);
      if (text.length > 1000) await send(text.slice(1000));
    } else {
      response = await send(text);
    }
    const json = await response.json().catch(() => ({}));
    if (json?.result?.message_id) { load().byMessage[json.result.message_id] = t.id; save(); }
  } catch (error) { console.warn('[support] Telegram:', error.message); }
}

function send(text) {
  return request(`https://api.telegram.org/bot${token()}/sendMessage`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ chat_id: chatId(), text: text.slice(0, 4000), disable_web_page_preview: true }),
  }, 15_000);
}

/** Сообщение менеджеру не по обращению (без имён и телефонов — они на странице); не настроено или нет связи — только в журнал. */
export function notice(text) {
  if (!token() || !chatId()) { console.log(`[support] ${text}`); return; }
  send(text).catch((error) => console.warn('[support] Telegram:', error.message));
}

/** Сообщение менеджера из Telegram: ответ на сообщение бота → в обращение. Возвращает true, если обработано. */
export async function managerMessage(message) {
  if (!message || String(message.chat?.id) !== String(chatId())) return false;
  const repliedTo = message.reply_to_message?.message_id;
  const id = repliedTo && load().byMessage[repliedTo];
  const t = id && state.tickets[id];
  if (!t) return false;
  const text = clean(message.text || message.caption, MAX_TEXT);
  if (!text) return false;
  const { gone } = await act(t, text, { fromTelegram: true });
  if (gone) return true;
  load().byMessage[message.message_id] = t.id; // ответ на ответ менеджера тоже попадёт в это обращение
  save();
  return true;
}

const COMMANDS = { удалить: 'erase', delete: 'erase', кредиты: 'credits', credits: 'credits', закрыть: 'close', close: 'close', аккаунт: 'account', account: 'account' };
/** Что человек прочитает в приложении после команды — на его языке. */
const DONE = {
  ru: { credits: 'Начислили кредиты: %s. Извините за неудобства.', closed: 'Обращение закрыто. Если вопрос остался — просто напишите сюда.' },
  en: { credits: 'We added credits: %s. Sorry for the trouble.', closed: 'This request is closed. If you still have a question, just write here.' },
  es: { credits: 'Hemos añadido créditos: %s. Disculpe las molestias.', closed: 'La solicitud está cerrada. Si aún tiene dudas, escriba aquí.' },
  zh: { credits: '已为您补发积分：%s。给您带来不便，敬请谅解。', closed: '该请求已关闭。如仍有疑问，请直接在这里留言。' },
};
const words = (t) => DONE[languageOf(t.language)] ?? DONE.ru;

/**
 * Ответ менеджера (из Telegram или со страницы обращения): текст или команда. Возвращает {note — менеджеру, gone —
 * обращения больше нет}. `who` — кто отвечает.
 */
async function act(t, text, { fromTelegram = false, who } = {}) {
  const at = new Date().toISOString(), [, word = '', rest = ''] = /^\/(\p{L}+)\s*(.*)$/su.exec(text) || [];
  const command = COMMANDS[word.toLowerCase()];
  const say = async (note) => { if (fromTelegram) await send(note); return { note, gone: !load().tickets[t.id] }; };
  const write = (message, status) => { t.messages.push({ from: 'manager', at, ...(who ? { by: who } : {}), ...message }); t.status = status ?? t.status; };
  if (command === 'erase') return say(await erase(t, rest));
  if (command === 'account') {
    if (!t.site) return say('Это обращение из приложения — аккаунт у него уже есть.');
    const found = billing.findByCode(rest);
    if (!found) return say('Такого аккаунта нет. Проверьте номер: /аккаунт SP-1234-ABCD');
    t.installId = found.installId; delete t.site.own;
    if (t.messages.some((m) => m.draft)) t.status = 'answered'; // сохранённый ответ человек теперь прочитает в приложении
    for (const m of t.messages) delete m.draft;
    t.updatedAt = at;
    save();
    return say(`Обращение №${t.number} привязано к ${found.account.code}: человек увидит его и ответы в приложении.`);
  }
  let note = 'Отправлено.';
  if (command === 'credits') {
    const n = Number(/^\d{1,4}(?!\d)/.exec(rest)?.[0]);
    if (!n) return say('Сколько начислить? Например: /кредиты 25');
    if (outside(t)) return say('Начислить некуда: человек написал с сайта без номера аккаунта. Спросите номер SP‑… (в приложении: Профиль → «Написать нам», внизу) и привяжите обращение: /аккаунт SP‑…');
    billing.compensate(t.installId, n, `support-${t.number}`);
    write({ text: words(t).credits.replace('%s', n), credits: n });
    note = `✅ №${t.number}: начислено ${n} кр.${telegramFull() ? `, баланс ${billing.peek(t.installId)?.credits ?? n}` : ''}`;
  } else if (command === 'close') {
    if (outside(t)) t.status = 'closed'; else write({ text: words(t).closed }, 'closed');
    note = `☑️ №${t.number} закрыто`;
  } else if (outside(t)) {
    // Сам ответ до человека не дойдёт: ждёт на странице обращения, пока его не отправят по контакту.
    write({ text, draft: true });
    note = fromTelegram ? `№${t.number} — с сайта: отсюда ответ до человека не дойдёт. Он сохранён — отправьте по контакту и нажмите «Ответили»: /support/admin/${t.number}`
      : 'Текст сохранён, но человеку ещё не отправлен: отправьте его кнопкой ниже и нажмите «Ответили».';
  } else write({ text }, 'answered');
  t.updatedAt = at;
  save();
  if (fromTelegram && note !== 'Отправлено.') await send(note);
  return { note };
}
/** «Ответили»: письмо, звонок или Telegram уже у человека. */
function answered(t, who) {
  const at = new Date().toISOString(), drafts = t.messages.filter((m) => m.draft);
  for (const m of drafts) { delete m.draft; m.by = who; }
  if (!drafts.length) t.messages.push({ from: 'manager', text: 'Ответили по контакту.', at, by: who });
  t.status = 'answered'; t.updatedAt = at;
  save();
}
/** «/удалить 1005»: только с номером этого обращения — случайная команда ничего не сотрёт (и не уйдёт человеку ответом). */
async function erase(t, number) {
  if (number.replace('№', '').trim() !== String(t.number)) return `Чтобы удалить все данные этого человека (и его обращения), напишите: /удалить ${t.number}`;
  if (outside(t)) { drop(new Set([t.id])); return `Обращение №${t.number} удалено. Аккаунт человек не назвал — других его данных здесь не видно.`; }
  if (t.site && !t.site.own) return 'Номер аккаунта назвали на сайте — он может быть чужим. Попросите ответить на это обращение из приложения и повторите команду.';
  if (!eraser) return 'Удаление сейчас недоступно.';
  try { await eraser(t.installId); return `Обращение №${t.number}: все данные человека удалены.`; }
  catch (error) { console.error('[support] удаление данных', error); return `Обращение №${t.number}: удалилось не всё, подробности — в журнале сервера.`; }
}

/** Готовое письмо человеку с сайта: ответ (последний сохранённый) и его вопрос — на языке, на котором он писал. */
const LETTER = {
  ru: { subject: 'Обращение №%s', hello: 'Здравствуйте!', from: 'Поддержка', said: 'Вы писали:' },
  en: { subject: 'Your request No. %s', hello: 'Hello!', from: 'Support', said: 'You wrote:' },
};
function letter(t) {
  const lang = languageOf(t.language) === 'ru' ? 'ru' : 'en', w = LETTER[lang], answer = t.messages.findLast((m) => m.from === 'manager')?.text ?? '';
  const question = cut(t.messages.findLast((m) => m.from === 'user')?.text ?? '', 400);
  return { answer, subject: `${w.subject.replace('%s', t.number)} — ${APP[lang]}`, body: [w.hello, cut(answer, 1400), `${w.from} ${APP[lang]}`, `${w.said}\n${question}`].join('\n\n').replace(/\n/g, '\r\n') };
}
/** Чем ответить по контакту: письмо, звонок, Telegram. */
function ways(t) {
  const { email, telegram, phone } = contactsIn(t.contact), { answer, subject, body } = letter(t), q = encodeURIComponent;
  const link = (href, title) => `<a class="b" href="${esc(href)}" rel="noreferrer">${title}</a>`;
  return [email && link(`mailto:${email.replace(/[^\w.@+-]/g, q)}?subject=${q(subject)}&body=${q(body)}`, 'Написать письмо'), phone && link(`tel:${phone}`, 'Позвонить'),
    telegram && link(`https://t.me/${telegram}${answer ? `?text=${q(cut(answer, 1400))}` : ''}`, 'Telegram')].filter(Boolean).join(' ');
}

// ——— Страница менеджера: /support/admin (Basic-авторизация, пароль SUPPORT_ADMIN_KEY) ———
const wrongPasswords = limiter({ max: 10, ms: 3_600_000 }); // с одного адреса
function adminAllowed(authorization, ip) {
  const key = process.env.SUPPORT_ADMIN_KEY || '';
  if (key.length < 12) return false;
  if (wrongPasswords.full(ip)) return false;
  const given = /^Basic\s+(.+)$/i.exec(String(authorization || ''))?.[1];
  const password = given ? Buffer.from(given, 'base64').toString('utf8').split(':').slice(1).join(':') : '';
  const hash = (v) => crypto.createHash('sha256').update(v).digest();
  if (crypto.timingSafeEqual(hash(password), hash(key))) return true;
  if (given) wrongPasswords.add(ip); // без пароля браузер приходит сам — это не попытка
  return false;
}
const STATUS = { open: '<b>ждёт ответа</b>', answered: 'ответили', closed: 'закрыто' };
const page = (title, body) => `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>${esc(title)}</title>
<style>body{font:15px/1.45 -apple-system,system-ui,sans-serif;max-width:760px;margin:24px auto;padding:0 14px;color:#1c1c1e}a{color:#0a66d8}
.m{border-radius:12px;padding:10px 12px;margin:8px 0;white-space:pre-wrap}.user{background:#f2f2f7}.manager{background:#e7f0ff}.meta{color:#6e6e73;font-size:13px}
textarea{width:100%;box-sizing:border-box;min-height:110px;padding:10px;font:inherit;border:1px solid #c7c7cc;border-radius:10px}button,.b{display:inline-block;font:inherit;font-weight:600;padding:10px 16px;margin:6px 8px 0 0;border:1px solid #c7c7cc;border-radius:10px;background:#fff;color:#1c1c1e;text-decoration:none}td{padding:4px 8px;vertical-align:top}img{max-width:100%;border-radius:8px}</style></head><body>${body}</body></html>`;

/** Запрос к /support/admin…: { status, headers, body }. */
export async function admin(req, pathname, ip, form) {
  if (!process.env.SUPPORT_ADMIN_KEY) return { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: 'Не найдено' };
  if (!adminAllowed(req.headers.authorization, ip)) {
    return { status: 401, headers: { 'WWW-Authenticate': 'Basic realm="support", charset="UTF-8"', 'Content-Type': 'text/plain; charset=utf-8' }, body: 'Нужен пароль' };
  }
  const htmlOk = (body) => ({ status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'X-Frame-Options': 'DENY', 'Referrer-Policy': 'no-referrer' }, body });
  if (pathname === '/support/admin/catalog') return htmlOk(catalog(form, nameOf(req.headers.authorization)));
  const s = load();
  const byNumber = (n) => Object.values(s.tickets).find((t) => String(t.number) === n);
  const photo = /^\/support\/admin\/(\d+)\/photo\/([0-9a-f-]{36}-[0-9a-f]{8}\.jpg)$/.exec(pathname);
  if (photo) {
    const t = byNumber(photo[1]);
    if (!t || !t.messages.some((m) => m.photoFile === photo[2])) return { status: 404, headers: {}, body: '' };
    try { return { status: 200, headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'no-store' }, body: fs.readFileSync(path.join(photoDir(), photo[2])) }; }
    catch { return { status: 404, headers: {}, body: '' }; }
  }
  const all = (note = '') => {
    const rows = Object.values(s.tickets).sort((a, b) => b.updatedAt.localeCompare(a.updatedAt)).slice(0, 200)
      .map((t) => `<tr><td><a href="/support/admin/${t.number}">№${t.number}</a></td><td>${STATUS[t.status] ?? esc(t.status)}</td><td>${esc(TOPICS[t.topic] || '')}</td><td>${esc(where(t) || '')}</td><td class="meta">${esc(t.updatedAt.slice(0, 16).replace('T', ' '))}</td></tr>`).join('');
    const waiting = tenders.applications().length;
    return htmlOk(page('Обращения', `<p><a href="/support/admin/catalog">Заявки в каталог мастеров: ${waiting || 'нет'}</a></p><h2>Обращения</h2>${note ? `<p><b>${esc(note)}</b></p>` : ''}<table>${rows || '<tr><td>Пока нет</td></tr>'}</table>`));
  };
  const one = /^\/support\/admin\/(\d+)$/.exec(pathname);
  if (one) {
    const t = byNumber(one[1]);
    if (!t) return { status: 404, headers: {}, body: 'Нет такого обращения' };
    let note = '';
    if (form) {
      if (form.get('token') !== adminToken(t)) note = 'Страница устарела — обновите её.';
      else if (form.get('done')) { answered(t, nameOf(req.headers.authorization)); note = 'Отмечено: ответили.'; } else {
        const text = clean(form.get('text'), MAX_TEXT);
        const done = text ? await act(t, text, { who: nameOf(req.headers.authorization) }) : null;
        if (done?.gone) return all(done.note);
        note = done?.note || '';
      }
    }
    return htmlOk(ticketPage(t, note));
  }
  if (pathname === '/support/admin' || pathname === '/support/admin/') return all();
  return { status: 404, headers: {}, body: 'Не найдено' };
}
/** Обращение у менеджера: кто написал, переписка и чем ответить — в приложение или по контакту. */
function ticketPage(t, note) {
  const info = facts(t).split('\n').map(esc).join('<br>'), reach = ways(t);
  const messages = t.messages.map((m) => {
    const who = m.from === 'manager' ? `Менеджер${m.by ? ` · ${esc(m.by)}` : ''}` : 'Пользователь', draft = m.draft ? ' · <b>ещё не отправлено человеку</b>' : '';
    const photo = m.photoFile ? `<br><img src="/support/admin/${t.number}/photo/${esc(m.photoFile)}" alt="">` : m.photo ? '<br><i>фото не сохранено</i>' : '';
    return `<div class="m ${m.from === 'manager' ? 'manager' : 'user'}"><div class="meta">${who} · ${esc(m.at.slice(0, 16).replace('T', ' '))}${draft}</div>${esc(m.text)}${photo}</div>`;
  }).join('');
  const sheet = (inner) => `<form method="post"><input type="hidden" name="token" value="${adminToken(t)}">${inner}</form>`;
  const text = (hint, button) => sheet(`<textarea name="text" placeholder="${hint}"></textarea><p><button>${button}</button></p>`);
  const answer = outside(t) ? `<h3>Ответить по контакту</h3>
<p class="meta">Напишите ответ и сохраните: он встанет в письмо и в Telegram. Отправили — нажмите «Ответили».</p>
${text(`Текст ответа. /аккаунт SP‑… — привязать к аккаунту, /закрыть — закрыть, /удалить ${t.number} — удалить обращение`, 'Сохранить текст')}
<p>${reach || 'Контакт не разобрать.'}</p>${sheet('<input type="hidden" name="done" value="1"><button>Ответили</button>')}`
    : `${text(`Ответ — придёт в приложение. /кредиты 25 — начислить, /закрыть — закрыть, /удалить ${t.number} — удалить все данные человека`, 'Отправить')}${reach ? `<p>${reach}</p>` : ''}`;
  return page(`№${t.number}`, `<p><a href="/support/admin">← Все обращения</a></p><h2>Обращение №${t.number}: ${esc(TOPICS[t.topic] || TOPICS.other)}</h2>
<p class="meta">${info}<br>Статус: ${STATUS[t.status] ?? esc(t.status)}</p>${messages}
${note ? `<p><b>${esc(note)}</b></p>` : ''}${answer}`);
}
/** Кто за страницей: имя, с которым вошёл менеджер (пароль общий). */
const nameOf = (authorization) => clean(Buffer.from(/^Basic\s+(.+)$/i.exec(String(authorization || ''))?.[1] || '', 'base64').toString('utf8').split(':')[0], 40) || 'менеджер';
/** «Заявки в каталог»: позвонили мастеру — отметили. Без звонка не подтверждать: номер мог вписать кто угодно. */
function catalog(form, who) {
  let note = '';
  if (form) {
    const cid = String(form.get('cid') || ''), action = form.get('action') === 'unlist' ? 'unlist' : 'list', yes = form.get('answer') === 'yes';
    if (form.get('token') !== adminToken({ id: `catalog:${cid}` })) note = 'Страница устарела — попробуйте ещё раз.';
    else {
      const done = tenders.decide(cid, action, yes, who);
      note = !done ? 'Эта заявка уже разобрана.' : `${done.name}: ${action === 'list' ? (yes ? 'подтверждено' : 'отказано') : yes ? 'убран из каталога' : 'остаётся в каталоге'}.`;
    }
  }
  const cards = tenders.applications().map((a) => {
    const button = (answer, title) => `<button name="answer" value="${answer}">${title}</button>`;
    const checks = a.rating ? `Приёмок ${a.rating.objects}, заказчиков ${a.customers}, в норме ${Math.round((a.rating.share || 0) * 100)} %` : 'Приёмок пока нет';
    return `<form method="post" class="m user"><b>${a.action === 'unlist' ? 'Просит убрать: ' : ''}${esc(a.name)}</b>${a.company ? ` · ${esc(a.company)}` : ''}
<a href="tel:${esc(a.phone)}">${esc(a.phone)}</a> · ${esc(a.city || 'город не указан')}
${esc(a.trades.join(', ') || 'специальность не указана')}
<span class="meta">${checks}${a.action === 'list' && a.customers < a.needed ? ' — заказчики увидят после приёмок у двух' : ''} · заявка ${esc(String(a.at).slice(0, 16).replace('T', ' '))}${a.listed && a.action === 'list' ? ' · уже в каталоге, меняет запись' : ''}</span>
<input type="hidden" name="cid" value="${esc(a.cid)}"><input type="hidden" name="action" value="${a.action}"><input type="hidden" name="token" value="${adminToken({ id: `catalog:${a.cid}` })}">${a.action === 'unlist' ? button('yes', 'Убрать') + button('no', 'Оставить') : button('yes', 'Подтвердить') + button('no', 'Отказать')}</form>`;
  }).join('');
  return page('Заявки в каталог', `<p><a href="/support/admin">← Обращения</a></p><h2>Заявки в каталог мастеров</h2><p class="meta">Позвоните по номеру: это сам мастер и он согласен, чтобы имя, телефон и рейтинг видели заказчики его города? Тогда — «Подтвердить».</p>${note ? `<p><b>${esc(note)}</b></p>` : ''}${cards || '<p>Заявок нет.</p>'}`);
}

/** Метка формы ответа: из пароля и номера обращения. */
const adminToken = (t) => crypto.createHmac('sha256', process.env.SUPPORT_ADMIN_KEY || '').update(`reply:${t.id}`).digest('hex').slice(0, 32);

/** Получение ответов менеджера: long polling getUpdates (вебхука у бота нет, бот только у этого сервера). */
export function startPolling() {
  if (!token() || !chatId() || process.env.SUPPORT_POLL === 'off') return;
  let stopped = false;
  const loop = async () => {
    while (!stopped) {
      try {
        const s = load();
        const response = await request(`https://api.telegram.org/bot${token()}/getUpdates?timeout=25&offset=${s.offset}&allowed_updates=%5B%22message%22%5D`, {}, 35_000);
        const json = await response.json();
        if (!json.ok) { await new Promise((r) => setTimeout(r, 30_000)); continue; }
        for (const update of json.result || []) {
          s.offset = update.update_id + 1;
          await managerMessage(update.message).catch((error) => console.warn('[support]', error.message));
        }
        if (json.result?.length) save();
      } catch { await new Promise((r) => setTimeout(r, 15_000)); }
    }
  };
  loop();
  return () => { stopped = true; };
}
