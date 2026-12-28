// «Пусть выберет семья»: приложение присылает два‑пять вариантов дизайна — близкие открывают /v/<id> в браузере, без приложения,
// листают картинки и ставят сердечки; хозяин видит в приложении, сколько их у каждого. Имён не спрашиваем и адресов не храним:
// голос помнит сам браузер (случайный номер), поэтому передумать можно, а накрутить кнопкой «ещё раз» — нет.
// Хранится 60 дней в DATA_DIR/votes/<id>/. Лимиты: 20 ссылок в сутки на установку, до 5 картинок JPEG до 1,5 МБ, до 100 человек на ссылку.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { folderLinks, linkMeta, newNonce, overflow, ownerTag, pageHeaders, seenScript, validId } from './link-kit.js';
import { APP, day, languageOf, number } from './model-page/texts.js';
import { jpegSize } from './model-page/picture.js';
import { esc, inline } from './model-page/kit.js';

export const DAYS = 60;
const MAX_OPTIONS = 5;
const MAX_PICTURE = 1_500_000;
const MAX_VOTERS = 100;
const dir = () => path.join(config.dataDir, 'votes');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'vote.json', days: DAYS });
const recent = new Map();
const capBytes = () => Number(process.env.VOTE_SHARE_CAP_MB || 1000) * 1024 * 1024;
const isPicture = (image) => image.length > 1000 && image.length <= MAX_PICTURE && image[0] === 0xff && image[1] === 0xd8;

const TEXT = {
  ru: { over: 'Выберите вариант', untitled: 'Дизайн комнаты', hint: 'Листайте и ставьте сердечки — можно несколько', like: 'Нравится', liked: 'Выбрано', thanks: 'Спасибо! Ваш выбор уже виден.',
    failed: 'Не получилось. Проверьте интернет и нажмите ещё раз.', price: (n) => `≈ ${n} ₽`, option: (n, all) => `Вариант ${n} из ${all}`, until: (d) => `Ссылка работает до ${d}.`, made: 'Сделано в' },
  en: { over: 'Pick a favourite', untitled: 'Room design', hint: 'Swipe and tap the hearts — more than one is fine', like: 'I like it', liked: 'Liked', thanks: 'Thank you! Your choice is already visible.',
    failed: 'That didn’t work. Check the internet and tap again.', price: (n) => `≈ ₽${n}`, option: (n, all) => `Option ${n} of ${all}`, until: (d) => `The link works until ${d}.`, made: 'Made in' },
  es: { over: 'Elija su favorito', untitled: 'Diseño de la habitación', hint: 'Deslice y toque los corazones: puede elegir varios', like: 'Me gusta', liked: 'Elegido', thanks: '¡Gracias! Su elección ya se ve.',
    failed: 'No ha funcionado. Compruebe internet y toque otra vez.', price: (n) => `≈ ${n} ₽`, option: (n, all) => `Opción ${n} de ${all}`, until: (d) => `El enlace funciona hasta el ${d}.`, made: 'Hecho en' },
  zh: { over: '选出最喜欢的', untitled: '房间设计', hint: '滑动查看并点心形，可以选多个', like: '喜欢', liked: '已选', thanks: '谢谢！对方已能看到您的选择。',
    failed: '没有成功。请检查网络后再点一次。', price: (n) => `约 ₽${n}`, option: (n, all) => `第 ${n} 个，共 ${all} 个`, until: (d) => `链接有效期至 ${d}。`, made: '制作于' },
};

/** { title, lang, options: [{ image: base64 JPEG, name, price }] } → ссылка /v/<id>; `object` — номер объекта, о котором она. */
export function create(installId, body, { object } = {}) {
  const now = Date.now();
  const list = (recent.get(installId) || []).filter((t) => now - t < 86_400_000);
  if (list.length >= 20) throw new ApiError(429, 'Сегодня уже 20 таких ссылок — попробуйте завтра.');
  const lang = languageOf(body?.lang);
  const title = String(body?.title ?? '').trim().slice(0, 120) || TEXT[lang].untitled;
  const options = (Array.isArray(body?.options) ? body.options : []).slice(0, MAX_OPTIONS).map((o) => ({
    image: Buffer.from(String(o?.image ?? ''), 'base64'), name: String(o?.name ?? '').trim().slice(0, 60),
    price: Number.isFinite(o?.price) && o.price > 0 && o.price < 1e10 ? Math.round(o.price) : null,
  })).filter((o) => isPicture(o.image));
  if (options.length < 2) throw new ApiError(400, 'Нужно хотя бы два варианта.');
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  options.forEach((o, i) => fs.writeFileSync(path.join(folder, `${i}.jpg`), o.image));
  fs.writeFileSync(path.join(folder, 'vote.json'), JSON.stringify({
    title, lang, options: options.map(({ name, price }) => ({ name, price })), preview: jpegSize(options[0].image) || {}, votes: {},
    createdAt: new Date(now).toISOString(), ...linkMeta(installId, { object }),
  }));
  list.push(now);
  recent.set(installId, list);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/v/${id}`, days: DAYS };
}

/** Сколько сердечек у каждого варианта и сколько людей ответило. */
function count(meta) {
  const answers = Object.values(meta.votes || {}).filter((list) => list.length);
  return { hearts: meta.options.map((_, i) => answers.filter((list) => list.includes(i)).length), people: answers.length };
}

/** Для приложения: только хозяину ссылки. Закрыта или вышел срок — `closed: true`, голоса уже не посчитать. */
export function result(installId, id) {
  const raw = links.raw(id);
  if (!raw) throw new ApiError(404, 'Ссылка не найдена.');
  if (raw.closedAt || !links.alive(id)) return { closed: true, hearts: [], people: 0 };
  if (raw.owner !== ownerTag(installId)) throw new ApiError(403, 'Голоса видит только тот, кто сделал ссылку.');
  return { closed: false, ...count(raw), opens: Number(raw.opens) || 0, until: links.until(raw) };
}

/** Со страницы: `who` — случайный номер браузера, `likes` — какие варианты нравятся сейчас (пусто — передумал). */
export function vote(id, body) {
  const meta = links.alive(id);
  if (!meta) throw new ApiError(404, 'Ссылка больше не работает.');
  const who = String(body?.who ?? '');
  if (!/^[A-Za-z0-9_-]{16,40}$/.test(who)) throw new ApiError(400, 'Голос не распознан.');
  const likes = [...new Set((Array.isArray(body?.likes) ? body.likes : []).filter((i) => Number.isInteger(i) && i >= 0 && i < meta.options.length))].sort();
  const votes = { ...meta.votes };
  if (!(who in votes) && Object.keys(votes).length >= MAX_VOTERS) throw new ApiError(429, 'Здесь уже проголосовало очень много людей.');
  if (likes.length) votes[who] = likes; else delete votes[who];
  links.update(id, { votes });
  return { ok: true, ...count({ ...meta, votes }) };
}

export function image(id, index) {
  const meta = links.alive(id);
  if (!meta || !/^\d$/.test(String(index)) || Number(index) >= meta.options.length) return null;
  const file = path.join(dir(), id, `${Number(index)}.jpg`);
  return fs.existsSync(file) ? fs.readFileSync(file) : null;
}

const STYLE = `*{box-sizing:border-box}html,body{margin:0;height:100%;background:#17181A;color:#F5F5F2;font:17px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
body{display:flex;flex-direction:column;min-height:100dvh}.top{padding:calc(env(safe-area-inset-top) + 14px) 18px 10px}.top small{display:block;font-size:15px;font-weight:600;color:#FFC400}
.top h1{margin:2px 0 0;font-size:25px;line-height:1.12;font-weight:900;letter-spacing:-.03em;overflow-wrap:anywhere}
.feed{flex:1 1 auto;display:flex;overflow-x:auto;scroll-snap-type:x mandatory;-webkit-overflow-scrolling:touch;gap:12px;padding:0 18px}.feed::-webkit-scrollbar{display:none}
.card{flex:0 0 min(100%,560px);scroll-snap-align:center;display:flex;flex-direction:column;gap:12px}.shot{position:relative;flex:1 1 auto;min-height:260px;border-radius:18px;overflow:hidden;background:#26282B}
.shot img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}.name{position:absolute;left:0;right:0;bottom:0;padding:44px 16px 14px;background:linear-gradient(rgba(16,17,19,0),rgba(16,17,19,.82))}
.name b{display:block;font-size:24px;line-height:1.15;font-weight:900;letter-spacing:-.02em}.name span{font-size:17px;font-weight:600}
button{width:100%;min-height:56px;border:2px solid #54575C;border-radius:14px;background:transparent;color:#F5F5F2;font:800 18px/1 inherit;font-family:inherit;cursor:pointer}
button[aria-pressed=true]{background:#FFC400;border-color:#FFC400;color:#17181A}button:focus-visible{outline:3px solid #fff;outline-offset:2px}
.foot{padding:12px 18px calc(env(safe-area-inset-bottom) + 14px);color:#ABAEB3;font-size:15px}.foot p{margin:0 0 4px}.note{min-height:21px;color:#F5F5F2;font-weight:600}`;

const PAGE = `(() => {
const t = JSON.parse(document.getElementById('data').textContent), note = document.getElementById('note'), buttons = [...document.querySelectorAll('button')];
const box = (k, v) => { try { return v === undefined ? localStorage.getItem(k) : localStorage.setItem(k, v); } catch { return null; } };
let who = box('who'); if (!who) { who = [...crypto.getRandomValues(new Uint8Array(18))].map((x) => 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_-'[x % 64]).join(''); box('who', who); }
const key = 'likes:' + t.id; let likes = new Set(JSON.parse(box(key) || '[]'));
const show = () => buttons.forEach((b, i) => { const on = likes.has(i); b.setAttribute('aria-pressed', on); b.textContent = (on ? '\\u2665 ' : '\\u2661 ') + (on ? t.liked : t.like); });
buttons.forEach((b, i) => b.addEventListener('click', async () => {
  const before = new Set(likes); likes.has(i) ? likes.delete(i) : likes.add(i); show();
  try {
    const r = await fetch('/v/' + t.id + '/like', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ who, likes: [...likes] }) });
    if (!r.ok) throw 0; box(key, JSON.stringify([...likes])); note.textContent = likes.size ? t.thanks : '';
  } catch { likes = before; show(); note.textContent = t.failed; }
}));
show(); })();`;

/** Страница: варианты лентой, под каждым — сердечко. */
export function open(id, nonce = newNonce()) {
  const meta = links.alive(id);
  if (!meta) return null;
  const lang = languageOf(meta.lang), t = TEXT[lang], base = (process.env.PUBLIC_URL || '').replace(/\/$/, ''), all = meta.options.length;
  const cards = meta.options.map((o, i) => {
    const name = o.name || t.option(i + 1, all);
    return `<section class="card"><div class="shot"><img src="/v/${id}/${i}.jpg" alt="${esc(name)}"${i > 1 ? ' loading="lazy"' : ''}><div class="name"><b>${esc(name)}</b>${o.price ? `<span>${esc(t.price(number(lang, o.price, 0)))}</span>` : ''}</div></div><button type="button" aria-pressed="false">${t.like}</button></section>`;
  }).join('');
  const size = meta.preview?.width ? `<meta property="og:image:width" content="${meta.preview.width}"><meta property="og:image:height" content="${meta.preview.height}">` : '';
  const body = `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="robots" content="noindex"><meta name="theme-color" content="#17181A"><link rel="icon" href="data:,">
<title>${esc(meta.title)} — ${t.over}</title><meta property="og:type" content="website"><meta property="og:site_name" content="${APP[lang]}"><meta property="og:title" content="${esc(meta.title)}"><meta property="og:description" content="${t.over}">
<meta property="og:image" content="${esc(base)}/v/${id}/0.jpg"><meta property="og:image:type" content="image/jpeg">${size}
<style nonce="${nonce}">${STYLE}</style></head><body>
<div class="top"><small>${t.over}</small><h1>${esc(meta.title)}</h1></div><div class="feed">${cards}</div>
<div class="foot"><p class="note" id="note" role="status"></p><p>${t.hint}.</p><p>${t.until(day(lang, links.until(meta)))} ${t.made}${lang === 'zh' ? '' : ' '}${APP[lang]}</p></div>
<script type="application/json" id="data" nonce="${nonce}">${inline({ id, like: t.like, liked: t.liked, thanks: t.thanks, failed: t.failed })}</script><script nonce="${nonce}">${PAGE}</script>${seenScript(`/v/${id}`, nonce)}</body></html>`;
  return { body, headers: pageHeaders(nonce) };
}

/** Просроченное удаляется всегда; если на диске больше разрешённого — ещё и лишнее (link-kit.overflow). */
export function enforceCap() {
  if (!fs.existsSync(dir())) return;
  const items = fs.readdirSync(dir()).filter(validId).map((id) => {
    const folder = path.join(dir(), id), raw = links.raw(id);
    const size = fs.readdirSync(folder).reduce((sum, f) => sum + fs.statSync(path.join(folder, f)).size, 0);
    const at = Date.parse(raw?.createdAt) || fs.statSync(folder).mtimeMs;
    return { folder, size, at, owner: raw?.owner ?? id, alive: Boolean(raw) && Date.now() - at <= DAYS * 86_400_000 };
  });
  const alive = items.filter((it) => it.alive);
  for (const it of [...items.filter((it) => !it.alive), ...overflow(alive, capBytes())]) fs.rmSync(it.folder, { recursive: true, force: true });
}

export function reset() { recent.clear(); }
