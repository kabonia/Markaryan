// «Отправить подрядчику ссылкой»: приложение публикует сводку объекта (текст + до 4 картинок) —
// подрядчик открывает её в браузере без приложения: /s/<id>. Хранится 30 дней в DATA_DIR/shares/<id>/.
// Лимиты: 20 ссылок в сутки на установку, текст до 20 000 знаков, картинки JPEG до 1,5 МБ.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { folderLinks, linkMeta, seenScript } from './link-kit.js';

const DAYS = 30;
const dir = () => path.join(config.dataDir, 'shares');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'share.json', days: DAYS });
const recent = new Map();
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

/** `object` — номер объекта, о котором ссылка; `body.to` — кому: имя мастера или «contractor». */
export function create(installId, body, { object } = {}) {
  const now = Date.now();
  const list = (recent.get(installId) || []).filter((t) => now - t < 86_400_000);
  if (list.length >= 20) throw new ApiError(429, 'Сегодня уже 20 ссылок — попробуйте завтра.');
  const title = String(body?.title ?? '').trim().slice(0, 120) || 'Объект';
  const text = String(body?.text ?? '').trim().slice(0, 20_000);
  if (!text) throw new ApiError(400, 'Нечего отправлять.');
  const images = (Array.isArray(body?.images) ? body.images : []).slice(0, 4).map((b64) => Buffer.from(String(b64), 'base64'))
    .filter((b) => b.length > 100 && b.length <= 1_500_000 && b[0] === 0xff && b[1] === 0xd8);
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  images.forEach((b, i) => fs.writeFileSync(path.join(folder, `${i}.jpg`), b));
  fs.writeFileSync(path.join(folder, 'share.json'), JSON.stringify({ title, text, images: images.length, createdAt: new Date().toISOString(), ...linkMeta(installId, { object, to: body?.to }) }));
  list.push(now); recent.set(installId, list);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/s/${id}`, days: DAYS };
}

export function image(id, index) {
  if (!links.alive(id) || !/^[0-3]$/.test(String(index))) return null;
  const file = path.join(dir(), id, `${index}.jpg`);
  return fs.existsSync(file) ? fs.readFileSync(file) : null;
}

export function page(id) {
  const share = links.alive(id);
  if (!share) return null;
  const lines = esc(share.text).split('\n').map((l) => {
    const linked = l.replace(/(https?:\/\/[^\s<]+)/g, '<a href="$1" rel="nofollow noopener">$1</a>');
    return /^[A-ZА-ЯЁ0-9 ·«»—().,:-]{6,}$/.test(l.trim()) ? `<h2>${linked}</h2>` : `<p>${linked || '&nbsp;'}</p>`;
  }).join('');
  const pictures = Array.from({ length: share.images }, (_, i) => `<img src="/s/${id}/${i}.jpg" alt="">`).join('');
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${esc(share.title)} — СтройПлан 3D</title>
<style>body{margin:0;font:16px/1.5 -apple-system,system-ui,sans-serif;background:#F3F0E8;color:#16241F}
header{background:linear-gradient(160deg,#116651,#07312A);color:#fff;padding:28px 20px}header small{color:#E6C888;letter-spacing:2px}
h1{margin:6px 0 0;font:700 26px Georgia,serif}main{max-width:760px;margin:0 auto;padding:16px 20px 40px}
h2{font:700 15px/1.3 -apple-system,sans-serif;color:#946F28;letter-spacing:1px;margin:22px 0 6px}p{margin:2px 0}
img{width:100%;border-radius:14px;margin:10px 0}a{color:#0F6B55;word-break:break-all}footer{color:#66645C;font-size:13px;margin-top:30px}</style></head>
<body><header><small>СТРОЙПЛАН 3D · ОБЪЕКТ</small><h1>${esc(share.title)}</h1></header><main>${pictures}${lines}
<footer>Подготовлено в приложении СтройПлан 3D ${esc(share.createdAt.slice(0, 10))}. Ссылка действует ${DAYS} дней.</footer></main>${seenScript(`/s/${id}`)}</body></html>`;
}

/** Просроченные ссылки (старше DAYS) удаляются с диска — раньше они только переставали открываться. */
export function cleanup(now = Date.now()) {
  let removed = 0;
  let names = [];
  try { names = fs.readdirSync(dir()); } catch { return 0; }
  for (const id of names) {
    const folder = path.join(dir(), id);
    let created = 0;
    try { created = Date.parse(JSON.parse(fs.readFileSync(path.join(folder, 'share.json'), 'utf8')).createdAt); } catch {
      try { created = fs.statSync(folder).mtimeMs; } catch { continue; }
    }
    if (!(now - created <= DAYS * 86_400_000)) { fs.rmSync(folder, { recursive: true, force: true }); removed += 1; }
  }
  return removed;
}
