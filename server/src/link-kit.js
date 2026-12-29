// Общее у ссылок, которые открываются в браузере без приложения: подрядчику и мастеру (/s), прогулка (/w), 3D‑модель (/m),
// запрос цен (/t). Чья ссылка и о каком объекте, открывал ли её человек и что он увидит, когда ссылку закрыли.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { ownerTag } from './guard.js';
import { APP } from './page-kit.js';
import { namesIn } from './files.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const validId = (id) => /^[A-Za-z0-9_-]{12}$/.test(String(id));

/** Хозяин ссылки: сам номер установки в файлах ссылок не хранится. */
export { ownerTag };
/** Номер объекта от приложения (заголовок X-Object-ID); нет или не похож на номер — null. */
export const objectId = (value) => (UUID.test(String(value ?? '')) ? String(value).toUpperCase() : null);

/**
 * Что записать к новой ссылке: чья, о каком объекте, для кого (имя мастера или «contractor»). `opens: 0` — открытия считаем
 * с первого дня; у ссылок старше этого счёта поля нет, и сказать «ещё не открывали» про них нельзя.
 */
export function linkMeta(installId, { object, to } = {}) {
  const who = String(to ?? '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 60);
  return { owner: ownerTag(installId), object: objectId(object), ...(who ? { to: who } : {}), opens: 0 };
}

// ---------- открывали ли ----------

/** Страницу загрузил не человек: превью ссылки в мессенджере и на самом iPhone, поисковик. «CUBOT» — это телефон. */
const isPreview = (agent) => /bot\b|crawler|spider|facebookexternalhit/i.test(String(agent || '').replace(/cubot/gi, ''));

/** Запись «открыли сейчас»; null — считать нечего (превью или та же страница перезагрузилась). */
export function openedNow(meta, agent, now = Date.now()) {
  if (isPreview(agent) || (meta.openedAt && now - Date.parse(meta.openedAt) < 10_000)) return null;
  return { ...meta, opens: (Number(meta.opens) || 0) + 1, openedAt: new Date(now).toISOString() };
}

/**
 * Страница сама сообщает, что её видит человек: превью мессенджеров скриптов не выполняют. Хозяин, который смотрит свою
 * ссылку из приложения (адрес с «#own»), не считается.
 */
export const seenScript = (address, nonce = '') => `<script${nonce ? ` nonce="${nonce}"` : ''}>(function(){var d=document,sent=location.hash==='#own';function go(){if(sent||d.visibilityState!=='visible')return;sent=1;try{navigator.sendBeacon('${address}/open')}catch(e){}}setTimeout(go,900);d.addEventListener('visibilitychange',function(){setTimeout(go,900)})})()</script>`;

// ---------- заголовки страниц ----------

/**
 * Страница со своими скриптами: исполняется и грузится только своё (`nonce` — у каждого ответа новый), в чужую рамку не
 * встаёт, адрес с ключом другим сайтам не уходит.
 */
export const pageHeaders = (nonce) => ({
  'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer', 'X-Frame-Options': 'DENY',
  'Content-Security-Policy': `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; img-src 'self' data: blob:; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'`,
});
export const newNonce = () => crypto.randomBytes(16).toString('base64url');

// ---------- ссылки, у которых своя папка (/s, /w, /m) ----------

/**
 * Ссылки одного вида: `dir()` — папка вида, `file` — запись ссылки в её папке, `days` — срок. Закрытая ссылка теряет
 * содержимое сразу, а запись «закрыта» доживает срок: человек увидит, что доступ закрыл хозяин, а не ошибку.
 */
export function folderLinks({ dir, file, days }) {
  const record = (id) => path.join(dir(), id, file);
  function raw(id) {
    if (!validId(id)) return null;
    try { return JSON.parse(fs.readFileSync(record(id), 'utf8')); } catch { return null; }
  }
  // Чья ссылка — в памяти: свои списки и «Что нового» спрашивают часто, а читать с диска записи всех людей незачем.
  let owners = null, ownersDir = null;
  function index() {
    if (!owners || ownersDir !== dir()) { ownersDir = dir(); owners = new Map(ids().map((id) => [id, raw(id)?.owner ?? null])); }
    return owners;
  }
  function save(id, meta) {
    fs.writeFileSync(`${record(id)}.tmp`, JSON.stringify(meta));
    fs.renameSync(`${record(id)}.tmp`, record(id));
    if (ownersDir === dir()) owners?.set(id, meta.owner ?? null);
  }
  const ids = () => namesIn(dir()).filter(validId);
  /** Общий срок вида: дольше ссылка не живёт. */
  const last = (meta) => new Date(Date.parse(meta.createdAt) + days * 86_400_000).toISOString();
  /** До какого дня открывается: общий срок вида или день, который назвал хозяин, — что раньше. */
  const until = (meta) => (Date.parse(meta.closesAt ?? '') < Date.parse(last(meta)) ? meta.closesAt : last(meta));
  /** Живая ссылка: не закрыта и срок не вышел. */
  function alive(id) {
    const meta = raw(id);
    return meta && !meta.closedAt && Date.now() <= Date.parse(until(meta)) ? meta : null;
  }
  return {
    ids,
    raw,
    alive,
    /** Новая ссылка: запись — последней, когда остальные файлы уже в папке. */
    add: save,
    /** Ссылки одного хозяина (`ownerTag`). */
    of: (owner) => [...index()].filter(([id, one]) => one === owner && (fs.existsSync(record(id)) || !owners.delete(id))).map(([id]) => id),
    /** Сколько места занимает папка ссылки. */
    bytes: (id) => namesIn(path.join(dir(), id)).reduce((sum, name) => sum + (fs.statSync(path.join(dir(), id, name), { throwIfNoEntry: false })?.size ?? 0), 0),
    /** Дописать к живой ссылке; закрытую не оживляет. */
    update(id, patch) {
      const meta = alive(id);
      if (meta) save(id, { ...meta, ...patch });
      return Boolean(meta);
    },
    closed: (id) => Boolean(raw(id)?.closedAt),
    until,
    last,
    /** Открыта до названного дня; null — общий срок вида. */
    limit(id, closesAt) {
      const { closesAt: _, ...meta } = alive(id) ?? {};
      if (meta.createdAt) save(id, closesAt ? { ...meta, closesAt } : meta);
    },
    opened(id, agent) {
      const meta = alive(id);
      const next = meta && openedNow(meta, agent);
      if (next) save(id, next);
    },
    close(id) {
      const meta = raw(id);
      if (!meta || meta.closedAt) return;
      // Сначала отметка — страница перестаёт открываться сразу, потом содержимое.
      save(id, { createdAt: meta.createdAt, closedAt: new Date().toISOString() });
      for (const name of fs.readdirSync(path.join(dir(), id))) if (name !== file) fs.rmSync(path.join(dir(), id, name), { force: true });
    },
  };
}

// ---------- страница закрытой ссылки ----------

const CLOSED = {
  ru: { closed: ['Ссылка закрыта', 'Доступ закрыл тот, кто её прислал. Если страница ещё нужна, попросите у него новую ссылку.'],
    gone: ['Ссылка больше не работает', 'Срок вышел или в адресе ошибка. Попросите новую ссылку у того, кто её прислал.'] },
  en: { closed: ['This link is closed', 'The person who sent it has turned access off. If you still need the page, ask them for a new link.'],
    gone: ['This link no longer works', 'It has expired or the address is wrong. Ask the person who sent it for a new one.'] },
  es: { closed: ['Este enlace está cerrado', 'Quien lo envió ha cerrado el acceso. Si aún necesita la página, pídale un enlace nuevo.'],
    gone: ['Este enlace ya no funciona', 'Ha caducado o la dirección tiene un error. Pida un enlace nuevo a quien se lo envió.'] },
  zh: { closed: ['链接已关闭', '发送者已关闭访问权限。如仍需查看，请向对方索取新链接。'],
    gone: ['链接已失效', '链接已过期或地址有误。请向发送者索取新链接。'] },
};

/** Язык браузера: ru, en, es, zh; не сказано — русский, незнакомый — английский. */
function browserLanguage(req) {
  const wanted = String(req?.headers?.['accept-language'] || '*').toLowerCase().split(',').map((x) => x.trim().slice(0, 2));
  return wanted.find((lang) => CLOSED[lang]) || (wanted[0] === '*' ? 'ru' : 'en');
}

/** Вместо пустого «Не найдено»: что случилось и что делать. `closed` — закрыл хозяин, иначе вышел срок. */
export function closedPage(req, closed) {
  const lang = browserLanguage(req);
  const t = CLOSED[lang];
  const [title, text] = closed ? t.closed : t.gone;
  return `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><meta name="color-scheme" content="light dark"><title>${title}</title>
<style>
:root{--page:#ECECE9;--card:#fff;--ink:#17181A;--muted:#55585D;--line:rgba(0,0,0,.1);--tick:#17181A}
@media (prefers-color-scheme:dark){:root{--page:#17181A;--card:#26282B;--ink:#F5F5F2;--muted:#ABAEB3;--line:rgba(255,255,255,.11);--tick:#F5F5F2}}
*{box-sizing:border-box}body{margin:0;min-height:100vh;min-height:100dvh;display:flex;align-items:center;justify-content:center;padding:24px 20px;background:var(--page);color:var(--ink);font:17px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
main{width:100%;max-width:440px;background:var(--card);border:1px solid var(--line);border-radius:18px;padding:24px 22px 20px}
.mark{display:flex;align-items:center;justify-content:center;width:56px;height:56px;border-radius:15px;background:#FFC400;color:#17181A}
h1{margin:18px 0 8px;font-size:27px;line-height:1.12;font-weight:900;letter-spacing:-.03em}p{margin:0;color:var(--muted)}
.rule{height:10px;margin:22px 0 12px;background:repeating-linear-gradient(90deg,var(--tick) 0 2px,transparent 2px 25%) 0 0/100% 6px no-repeat,linear-gradient(var(--tick),var(--tick)) 100% 0/2px 6px no-repeat,linear-gradient(#FFC400,#FFC400) 0 100%/100% 3px no-repeat}
small{color:var(--muted);font-size:15px;font-weight:600}
</style></head><body><main>
<div class="mark" aria-hidden="true"><svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><rect x="4.5" y="10.5" width="15" height="10" rx="2.6"/><path d="M8 10.5V7.4a4 4 0 0 1 8 0v3.1"/></svg></div>
<h1>${title}</h1><p>${text}</p><div class="rule"></div><small>${APP[lang]}</small></main></body></html>`;
}

/**
 * Что удалить, чтобы ссылки уместились в `cap` байт: по одной самой давней — у того, кто занимает больше всех. Одна установка с
 * десятком больших моделей вытесняет свои прежние ссылки, а не чужие. `items` — [{ owner, size, at }]; последняя остаётся всегда.
 */
export function overflow(items, cap) {
  const owners = new Map(), gone = [];
  let total = 0;
  for (const item of [...items].sort((a, b) => a.at - b.at)) {
    const mine = owners.get(item.owner) || { size: 0, list: [] };
    mine.size += item.size; mine.list.push(item); owners.set(item.owner, mine);
    total += item.size;
  }
  while (total > cap && gone.length < items.length - 1) {
    const most = [...owners.values()].reduce((a, b) => (b.size > a.size ? b : a)), item = most.list.shift();
    if (!most.list.length) owners.delete(item.owner);
    most.size -= item.size; total -= item.size;
    gone.push(item);
  }
  return gone;
}
