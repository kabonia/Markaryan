// «Прогулка для клиента»: приложение публикует кадры готовой прогулки по рендеру — клиент открывает /w/<id>
// в браузере, без приложения: кадры во весь экран с медленным наездом и перетеканием, подписи комнат, листать пальцем.
// Хранится 60 дней в DATA_DIR/walks/<id>/. Лимиты: 20 ссылок в сутки на установку, до 12 кадров JPEG до 1,5 МБ,
// всего на диске не больше WALK_SHARE_CAP_MB (по умолчанию 2 000 МБ) — старые уходят первыми.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { folderLinks, linkMeta, seenScript, validId } from './link-kit.js';

export const DAYS = 60;
const MAX_FRAMES = 12;
const MAX_FRAME = 1_500_000;
const dir = () => path.join(config.dataDir, 'walks');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'walk.json', days: DAYS });
const recent = new Map();
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const capBytes = () => Number(process.env.WALK_SHARE_CAP_MB || 2000) * 1024 * 1024;

/** Тексты страницы: русский для русского приложения, иначе английский. */
const TEXT = {
  ru: { kicker: 'ПРОГУЛКА ПО ДИЗАЙНУ', hint: 'Листайте или подождите — кадры сменяются сами', made: 'Подготовлено в приложении СтройПлан 3D', days: (d) => `Ссылка действует ${d} дней.`, pause: 'Пауза', play: 'Смотреть' },
  en: { kicker: 'DESIGN WALKTHROUGH', hint: 'Swipe or wait — the frames change by themselves', made: 'Made with the BuildPlan 3D app', days: (d) => `The link works for ${d} days.`, pause: 'Pause', play: 'Play' },
};

/** { title, lang, frames: [{ image: base64 JPEG, room }] } → ссылка /w/<id>; `object` — номер объекта, о котором она. */
export function create(installId, body, { object } = {}) {
  const now = Date.now();
  const list = (recent.get(installId) || []).filter((t) => now - t < 86_400_000);
  if (list.length >= 20) throw new ApiError(429, 'Сегодня уже 20 ссылок на прогулки — попробуйте завтра.');
  const title = String(body?.title ?? '').trim().slice(0, 120) || 'Прогулка';
  const lang = String(body?.lang ?? '').toLowerCase().startsWith('ru') || !body?.lang ? 'ru' : 'en';
  const frames = (Array.isArray(body?.frames) ? body.frames : []).slice(0, MAX_FRAMES)
    .map((f) => ({ image: Buffer.from(String(f?.image ?? ''), 'base64'), room: String(f?.room ?? '').trim().slice(0, 60) }))
    .filter((f) => f.image.length > 1000 && f.image.length <= MAX_FRAME && f.image[0] === 0xff && f.image[1] === 0xd8);
  if (frames.length < 2) throw new ApiError(400, 'Нужно хотя бы 2 кадра прогулки.');
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  frames.forEach((f, i) => fs.writeFileSync(path.join(folder, `${i}.jpg`), f.image));
  fs.writeFileSync(path.join(folder, 'walk.json'), JSON.stringify({ title, lang, rooms: frames.map((f) => f.room), frames: frames.length, createdAt: new Date().toISOString(), ...linkMeta(installId, { object }) }));
  list.push(now);
  recent.set(installId, list);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/w/${id}`, days: DAYS };
}

export function image(id, index) {
  const walk = links.alive(id);
  if (!walk || !/^\d{1,2}$/.test(String(index)) || Number(index) >= walk.frames) return null;
  const file = path.join(dir(), id, `${Number(index)}.jpg`);
  return fs.existsSync(file) ? fs.readFileSync(file) : null;
}

/** Страница‑плеер: кадры с наездом и перетеканием, подпись комнаты, точки, листание пальцем и стрелками. */
export function page(id) {
  const walk = links.alive(id);
  if (!walk) return null;
  const t = TEXT[walk.lang] || TEXT.ru;
  const slides = Array.from({ length: walk.frames }, (_, i) =>
    `<figure class="s${i === 0 ? ' on' : ''}"><img src="/w/${id}/${i}.jpg" alt="${esc(walk.rooms[i] || '')}" ${i > 1 ? 'loading="lazy"' : ''}></figure>`).join('');
  const dots = Array.from({ length: walk.frames }, (_, i) => `<i${i === 0 ? ' class="on"' : ''}></i>`).join('');
  return `<!doctype html><html lang="${walk.lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="robots" content="noindex">
<meta property="og:title" content="${esc(walk.title)}"><meta property="og:image" content="/w/${id}/0.jpg">
<title>${esc(walk.title)} — ${t.kicker.toLowerCase()}</title>
<style>
*{box-sizing:border-box}html,body{margin:0;height:100%;background:#050807;color:#fff;font:16px/1.4 -apple-system,system-ui,sans-serif;overflow:hidden}
.s{position:fixed;inset:0;margin:0;opacity:0;transition:opacity 1.3s ease}.s.on{opacity:1;z-index:1}
.s img{width:100%;height:100%;object-fit:cover;transform:scale(1.02)}.s.on img{animation:kb 7s ease-out forwards}
@keyframes kb{from{transform:scale(1.02) translate(0,0)}to{transform:scale(1.13) translate(-1.5%,-1%)}}
.top{position:fixed;left:0;right:0;top:0;z-index:5;padding:calc(env(safe-area-inset-top) + 16px) 20px 40px;background:linear-gradient(#000a,#0000)}
.top small{color:#E6C888;letter-spacing:2.5px;font-size:11px;font-weight:700}.top h1{margin:4px 0 0;font:700 24px/1.2 Georgia,serif}
.bottom{position:fixed;left:0;right:0;bottom:0;z-index:5;padding:40px 20px calc(env(safe-area-inset-bottom) + 18px);background:linear-gradient(#0000,#000b)}
.room{font:700 20px Georgia,serif;color:#F3E3B6;min-height:26px;transition:opacity .6s}.hint{color:#fffa;font-size:13px;margin-top:4px}
.dots{display:flex;gap:6px;margin-top:12px}.dots i{height:4px;flex:1;border-radius:2px;background:#fff3;overflow:hidden}
.dots i.on{background:linear-gradient(90deg,#E6C888,#B98A3E)}.made{color:#fff8;font-size:12px;margin-top:12px}
button{position:fixed;z-index:6;right:16px;bottom:calc(env(safe-area-inset-bottom) + 70px);border:0;border-radius:22px;padding:10px 16px;
background:#0009;color:#fff;font:600 14px -apple-system,system-ui;backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px)}
</style></head><body>
${slides}
<div class="top"><small>${t.kicker}</small><h1>${esc(walk.title)}</h1></div>
<div class="bottom"><div class="room" id="room">${esc(walk.rooms[0] || '')}</div><div class="hint">${t.hint}</div>
<div class="dots" id="dots">${dots}</div><div class="made">${t.made} · ${esc(walk.createdAt.slice(0, 10))}. ${t.days(DAYS)}</div></div>
<button id="play">${t.pause}</button>
<script>
const rooms=${JSON.stringify(walk.rooms).replace(/</g, '\\u003c')};const s=[...document.querySelectorAll('.s')],d=[...document.querySelectorAll('#dots i')];
let i=0,auto=true,timer;const room=document.getElementById('room'),btn=document.getElementById('play');
function show(n){s[i].classList.remove('on');d[i].classList.remove('on');i=(n+s.length)%s.length;s[i].classList.add('on');d[i].classList.add('on');
const img=s[i].querySelector('img');img.style.animation='none';img.offsetWidth;img.style.animation='';room.textContent=rooms[i]||'';restart()}
function restart(){clearTimeout(timer);if(auto)timer=setTimeout(()=>show(i+1),5200)}
btn.onclick=()=>{auto=!auto;btn.textContent=auto?${JSON.stringify(t.pause)}:${JSON.stringify(t.play)};restart()};
let x0=null;addEventListener('touchstart',e=>{x0=e.touches[0].clientX},{passive:true});
addEventListener('touchend',e=>{if(x0===null)return;const dx=e.changedTouches[0].clientX-x0;if(Math.abs(dx)>40)show(i+(dx<0?1:-1));x0=null});
addEventListener('keydown',e=>{if(e.key==='ArrowRight')show(i+1);if(e.key==='ArrowLeft')show(i-1)});
addEventListener('click',e=>{if(e.target===btn)return;show(i+(e.clientX>innerWidth/2?1:-1))});restart();
</script>${seenScript(`/w/${id}`)}</body></html>`;
}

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
