// «Прогулка для клиента»: приложение публикует кадры готовой прогулки по рендеру — клиент открывает /w/<id>
// в браузере, без приложения: кадры во весь экран с медленным наездом и перетеканием, подписи комнат, листать пальцем.
// Хранится 60 дней в DATA_DIR/walks/<id>/. Лимиты: 20 ссылок в сутки на установку, до 12 кадров JPEG до 1,5 МБ,
// всего на диске не больше WALK_SHARE_CAP_MB (по умолчанию 2 000 МБ) — старые уходят первыми.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { folderLinks, linkMeta, newNonce, pageHeaders, seenScript, validId } from './link-kit.js';
import { APP, WALK, day, languageOf } from './model-page/texts.js';
import { jpegSize } from './model-page/picture.js';
import { esc, inline } from './model-page/kit.js';

export const DAYS = 60;
const MAX_FRAMES = 12;
const MAX_FRAME = 1_500_000;
const MAX_COVER = 600_000;
const dir = () => path.join(config.dataDir, 'walks');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'walk.json', days: DAYS });
const recent = new Map();
const capBytes = () => Number(process.env.WALK_SHARE_CAP_MB || 2000) * 1024 * 1024;

const isFrame = (image, limit) => image.length > 1000 && image.length <= limit && image[0] === 0xff && image[1] === 0xd8;
/**
 * { title, lang, frames: [{ image: base64 JPEG, room }] } → ссылка /w/<id>; `object` — номер объекта, о котором она.
 * `drawn: false` — это виды с 3D‑модели, а не рендеры; `cover` — маленький JPEG для превью в мессенджере (большие кадры
 * мессенджеры не показывают), без него превью — первый кадр.
 */
export function create(installId, body, { object } = {}) {
  const now = Date.now();
  const list = (recent.get(installId) || []).filter((t) => now - t < 86_400_000);
  if (list.length >= 20) throw new ApiError(429, 'Сегодня уже 20 ссылок на прогулки — попробуйте завтра.');
  const lang = languageOf(body?.lang);
  const title = String(body?.title ?? '').trim().slice(0, 120) || WALK[lang].untitled;
  const frames = (Array.isArray(body?.frames) ? body.frames : []).slice(0, MAX_FRAMES)
    .map((f) => ({ image: Buffer.from(String(f?.image ?? ''), 'base64'), room: String(f?.room ?? '').trim().slice(0, 60) }))
    .filter((f) => isFrame(f.image, MAX_FRAME));
  if (frames.length < 2) throw new ApiError(400, 'Нужно хотя бы 2 кадра прогулки.');
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  frames.forEach((f, i) => fs.writeFileSync(path.join(folder, `${i}.jpg`), f.image));
  const cover = Buffer.from(String(body?.cover ?? ''), 'base64');
  const small = isFrame(cover, MAX_COVER) && jpegSize(cover);
  if (small) fs.writeFileSync(path.join(folder, 'cover.jpg'), cover);
  fs.writeFileSync(path.join(folder, 'walk.json'), JSON.stringify({ title, lang, ...(body?.drawn === false ? { views: true } : {}), preview: { file: small ? 'cover' : '0', ...(small || jpegSize(frames[0].image)) }, rooms: frames.map((f) => f.room), frames: frames.length, createdAt: new Date().toISOString(), ...linkMeta(installId, { object }) }));
  list.push(now);
  recent.set(installId, list);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/w/${id}`, days: DAYS };
}

export function image(id, index) {
  const walk = links.alive(id);
  if (!walk || !(index === 'cover' || (/^\d{1,2}$/.test(String(index)) && Number(index) < walk.frames))) return null;
  const file = path.join(dir(), id, `${index === 'cover' ? index : Number(index)}.jpg`);
  return fs.existsSync(file) ? fs.readFileSync(file) : null;
}

const STYLE = `*{box-sizing:border-box}[hidden]{display:none!important}html,body{margin:0;height:100%;background:#17181A;color:#F5F5F2;font:17px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"PingFang SC","Noto Sans SC",sans-serif;overflow:hidden;-webkit-text-size-adjust:100%}
.s{position:fixed;inset:0;margin:0;opacity:0;transition:opacity 1.3s ease}.s.on{opacity:1;z-index:1}
.s img{width:100%;height:100%;object-fit:cover;transform:scale(1.02)}.s.on img{animation:near 7s ease-out forwards}.s.still img{animation:none}
@keyframes near{from{transform:scale(1.02) translate(0,0)}to{transform:scale(1.13) translate(-1.5%,-1%)}}
.top{position:fixed;left:0;right:0;top:0;z-index:5;padding:calc(env(safe-area-inset-top) + 14px) 18px 44px;background:linear-gradient(rgba(16,17,19,.82),rgba(16,17,19,0));pointer-events:none}
.top small{display:block;font-size:15px;font-weight:600;color:#FFC400}.top h1{margin:2px 0 0;font-size:27px;line-height:1.12;font-weight:900;letter-spacing:-.03em;overflow-wrap:anywhere}
.bottom{position:fixed;left:12px;right:12px;bottom:calc(env(safe-area-inset-bottom) + 12px);z-index:5;max-width:640px;margin:0 auto;border-radius:18px;padding:14px 16px 12px;background:rgba(16,17,19,.84)}
.row{display:flex;align-items:center;gap:12px}.words{flex:1 1 auto;min-width:0}.room{font-size:21px;line-height:1.2;font-weight:900;letter-spacing:-.02em;overflow-wrap:anywhere}.hint,.made{margin:2px 0 0;color:#D0D2D5;font-size:15px}
button{flex:none;min-height:48px;min-width:104px;border:0;border-radius:14px;padding:0 16px;background:#FFC400;color:#17181A;font-family:inherit;font-size:17px;font-weight:800;cursor:pointer}button:focus-visible{outline:3px solid #fff;outline-offset:2px}
.dots{display:flex;gap:5px;margin:12px 0 10px}.dots i{height:4px;flex:1;border-radius:2px;background:#54575C}.dots i.on{background:#FFC400}
@media (max-height:460px){.made{display:none}.dots{margin:8px 0 0}}
@media (prefers-reduced-motion:reduce){.s{transition:none}.s.on img{animation:none}}`;
/** Скрипт плеера: листать пальцем, стрелками и касанием края; «Пауза» останавливает и смену, и наезд. */
const PLAYER = `(() => {
const data = JSON.parse(document.getElementById('data').textContent), slides = [...document.querySelectorAll('.s')], dots = [...document.querySelectorAll('#dots i')];
const room = document.getElementById('room'), button = document.getElementById('play'), still = matchMedia('(prefers-reduced-motion:reduce)').matches;
let i = 0, auto = !still, timer, x0 = null, swiped = 0;
function restart() { clearTimeout(timer); if (auto) timer = setTimeout(() => show(i + 1), 5200); }
function show(n) { slides[i].classList.remove('on'); dots[i].classList.remove('on'); i = (n + slides.length) % slides.length;
  for (const k of [i, (i + 1) % slides.length]) slides[k].querySelector('img').loading = 'eager';
  slides[i].classList.add('on'); dots[i].classList.add('on'); room.textContent = data.rooms[i] || data.count.replace('%n', i + 1); restart(); }
function name() { button.textContent = auto ? data.pause : data.play; slides.forEach((s) => s.classList.toggle('still', !auto)); }
button.addEventListener('click', () => { auto = !auto; name(); if (auto) show(i + 1); else restart(); });
addEventListener('touchstart', (e) => { x0 = e.touches[0].clientX; }, { passive: true });
addEventListener('touchend', (e) => { if (x0 === null) return; const dx = e.changedTouches[0].clientX - x0; x0 = null; if (Math.abs(dx) > 40) { swiped = Date.now(); show(i + (dx < 0 ? 1 : -1)); } });
addEventListener('keydown', (e) => { if (e.key === 'ArrowRight') show(i + 1); if (e.key === 'ArrowLeft') show(i - 1); });
addEventListener('click', (e) => { if (e.target.closest('.bottom') || Date.now() - swiped < 500) return; show(i + (e.clientX > innerWidth / 2 ? 1 : -1)); });
name(); restart(); })();`;

/** Страница‑плеер и её заголовки: кадры с наездом и перетеканием, подпись комнаты, точки, «Пауза» в ряду с подписью. */
export function open(id, nonce = newNonce()) {
  const walk = links.alive(id);
  if (!walk) return null;
  const lang = languageOf(walk.lang), t = WALK[lang], base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  const over = walk.views ? t.views : t.over, preview = walk.preview || { file: '0' }, first = walk.rooms[0] || t.frame(1, walk.frames);
  const slides = Array.from({ length: walk.frames }, (_, i) =>
    `<figure class="s${i === 0 ? ' on' : ''}"><img src="/w/${id}/${i}.jpg" alt="${esc(walk.rooms[i] || t.frame(i + 1, walk.frames))}"${i > 1 ? ' loading="lazy"' : ''}></figure>`).join('');
  const dots = Array.from({ length: walk.frames }, (_, i) => `<i${i === 0 ? ' class="on"' : ''}></i>`).join('');
  const data = { rooms: walk.rooms, pause: t.pause, play: t.play, count: t.frame('%n', walk.frames) };
  const body = `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="robots" content="noindex"><meta name="theme-color" content="#17181A"><link rel="icon" href="data:,">
<title>${esc(walk.title)} — ${over}</title><meta property="og:type" content="website"><meta property="og:site_name" content="${APP[lang]}"><meta property="og:title" content="${esc(walk.title)}"><meta property="og:description" content="${over}"><meta property="og:url" content="${esc(base)}/w/${id}">
<meta property="og:image" content="${esc(base)}/w/${id}/${preview.file}.jpg"><meta property="og:image:type" content="image/jpeg">${preview.width ? `<meta property="og:image:width" content="${preview.width}"><meta property="og:image:height" content="${preview.height}">` : ''}<meta name="twitter:card" content="summary_large_image">
<style nonce="${nonce}">${STYLE}</style></head><body>
${slides}
<div class="top"><small>${over}</small><h1>${esc(walk.title)}</h1></div>
<div class="bottom"><div class="row"><div class="words"><div class="room" id="room" aria-live="polite">${esc(first)}</div><p class="hint">${t.hint}</p></div><button id="play" type="button">${t.pause}</button></div>
<div class="dots" id="dots" aria-hidden="true">${dots}</div><p class="made">${t.until(day(lang, links.until(walk)))} ${t.made}${lang === 'zh' ? '' : ' '}${APP[lang]}${lang === 'zh' ? '。' : '.'}</p></div>
<script type="application/json" id="data" nonce="${nonce}">${inline(data)}</script><script nonce="${nonce}">${PLAYER}</script>${seenScript(`/w/${id}`, nonce)}</body></html>`;
  return { body, headers: pageHeaders(nonce) };
}
export const page = (id) => open(id)?.body ?? null;

/** Старые прогулки удаляются первыми, если на диске больше разрешённого; просроченные — всегда. */
export function enforceCap() {
  if (!fs.existsSync(dir())) return;
  const items = fs.readdirSync(dir()).filter(validId).map((id) => {
    const folder = path.join(dir(), id);
    const size = fs.readdirSync(folder).reduce((sum, f) => sum + fs.statSync(path.join(folder, f)).size, 0);
    // По дню создания: открывали или закрыли ссылку — срок от этого не меняется.
    const at = Date.parse(links.raw(id)?.createdAt) || fs.statSync(folder).mtimeMs;
    return { id, folder, size, at, alive: Boolean(links.raw(id)) && Date.now() - at <= DAYS * 86_400_000 };
  }).sort((a, b) => a.at - b.at);
  let total = items.reduce((sum, it) => sum + it.size, 0);
  for (const it of items) {
    if (it.alive && total <= capBytes()) continue;
    fs.rmSync(it.folder, { recursive: true, force: true });
    total -= it.size;
  }
}

export function reset() { recent.clear(); }
