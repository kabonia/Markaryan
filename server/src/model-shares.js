// «Ссылка на 3D‑модель» (как у Polycam): приложение загружает USDZ скана и снимок — получатель открывает /m/<id>
// в браузере: на iPhone и iPad модель сразу встаёт в комнату (AR Quick Look), на компьютере — снимок и скачивание USDZ.
// Хранится 30 дней в DATA_DIR/models/<id>/. Лимиты: 10 ссылок в сутки на установку, модель до 80 МБ, снимок JPEG до 2 МБ,
// всего на диске не больше MODEL_SHARE_CAP_MB (по умолчанию 3 000 МБ) — старые уходят первыми.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

export const DAYS = 30;
export const MAX_MODEL = 80 * 1024 * 1024;
const MAX_POSTER = 2 * 1024 * 1024;
const dir = () => path.join(config.dataDir, 'models');
const recent = new Map();
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const validId = (id) => /^[A-Za-z0-9_-]{12}$/.test(String(id));
const capBytes = () => Number(process.env.MODEL_SHARE_CAP_MB || 3000) * 1024 * 1024;

/** Принять модель потоком из запроса (USDZ — это zip: первые байты «PK»). */
export async function create(installId, req, title) {
  const now = Date.now();
  const list = (recent.get(installId) || []).filter((t) => now - t < 86_400_000);
  if (list.length >= 10) throw new ApiError(429, 'Сегодня уже 10 ссылок на модели — попробуйте завтра.');
  const declared = Number(req.headers['content-length'] || 0);
  if (declared > MAX_MODEL) throw new ApiError(413, 'Модель больше 80 МБ — отправьте файлом.');
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  const file = path.join(folder, 'model.usdz');
  let size = 0;
  let head = Buffer.alloc(0);
  await new Promise((resolve, reject) => {
    const out = fs.createWriteStream(file);
    req.on('data', (chunk) => {
      size += chunk.length;
      if (head.length < 4) head = Buffer.concat([head, chunk.subarray(0, 4 - head.length)]);
      if (size > MAX_MODEL) { req.destroy(); out.destroy(); reject(new ApiError(413, 'Модель больше 80 МБ — отправьте файлом.')); return; }
      if (!out.write(chunk)) req.pause();
    });
    out.on('drain', () => req.resume());
    req.on('end', () => out.end(resolve));
    req.on('error', reject);
    out.on('error', reject);
  }).catch((error) => { fs.rmSync(folder, { recursive: true, force: true }); throw error; });
  if (size < 100 || head[0] !== 0x50 || head[1] !== 0x4b) {
    fs.rmSync(folder, { recursive: true, force: true });
    throw new ApiError(400, 'Это не модель USDZ.');
  }
  const clean = String(title ?? '').trim().slice(0, 120) || '3D‑модель';
  // Владелец — хеш установки (не сам номер): снимок к ссылке может положить только тот, кто её создал.
  fs.writeFileSync(path.join(folder, 'meta.json'), JSON.stringify({ title: clean, size, createdAt: new Date().toISOString(), owner: ownerOf(installId) }));
  list.push(now); recent.set(installId, list);
  enforceCap();
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/m/${id}`, days: DAYS };
}

const ownerOf = (installId) => crypto.createHash('sha256').update(`model-owner:${installId}`).digest('hex').slice(0, 32);

/** Снимок модели для страницы и превью в мессенджерах — только от создателя ссылки (иначе чужую страницу можно подменить). */
export function poster(id, buffer, installId) {
  const m = validId(id) ? meta(id) : null;
  if (!m) throw new ApiError(404, 'Ссылка не найдена.');
  // Старые ссылки без владельца: снимок можно положить один раз (как раньше — сразу после создания), заменить — нет.
  if (m.owner ? m.owner !== ownerOf(installId) : fs.existsSync(path.join(dir(), id, 'poster.jpg'))) throw new ApiError(404, 'Ссылка не найдена.');
  if (!Buffer.isBuffer(buffer) || buffer.length < 100 || buffer.length > MAX_POSTER || buffer[0] !== 0xff || buffer[1] !== 0xd8) {
    throw new ApiError(400, 'Снимок должен быть JPEG до 2 МБ.');
  }
  fs.writeFileSync(path.join(dir(), id, 'poster.jpg'), buffer);
  return { ok: true };
}

function meta(id) {
  if (!validId(id)) return null;
  try {
    const m = JSON.parse(fs.readFileSync(path.join(dir(), id, 'meta.json'), 'utf8'));
    if (Date.now() - Date.parse(m.createdAt) > DAYS * 86_400_000) return null;
    return m;
  } catch { return null; }
}

/** Файл ссылки: модель или снимок (null — нет или срок вышел). */
export function file(id, kind) {
  if (!meta(id)) return null;
  const name = kind === 'usdz' ? 'model.usdz' : 'poster.jpg';
  const full = path.join(dir(), id, name);
  try { return { path: full, size: fs.statSync(full).size, type: kind === 'usdz' ? 'model/vnd.usdz+zip' : 'image/jpeg' }; } catch { return null; }
}

/** Страница ссылки. */
export function page(id) {
  const m = meta(id);
  if (!m) return null;
  const title = esc(m.title);
  const hasPoster = Boolean(file(id, 'jpg'));
  const mb = (m.size / 1048576).toFixed(1).replace('.', ',');
  const picture = hasPoster ? `<img src="/m/${id}.jpg" alt="${title}" style="width:100%;border-radius:16px;display:block">` : '<div class="ph">3D</div>';
  return `<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title} — 3D‑модель</title>
<meta property="og:title" content="${title} — 3D‑модель">${hasPoster ? `<meta property="og:image" content="/m/${id}.jpg">` : ''}
<style>
body{font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;margin:0;background:#0f1f1a;color:#f3efe6}
main{max-width:640px;margin:0 auto;padding:24px 18px 50px}h1{font-family:Georgia,serif;font-size:26px;margin:.2em 0 .6em}
a.btn{display:block;text-align:center;font-weight:600;padding:14px;border-radius:14px;background:#d8b46a;color:#13261f;text-decoration:none;margin-top:14px}
a.alt{background:transparent;border:1px solid #d8b46a55;color:#f3efe6}.muted{color:#b9c2bd;font-size:14px}
.ph{height:260px;border-radius:16px;background:#1d3a31;display:flex;align-items:center;justify-content:center;font-size:48px;color:#d8b46a}
</style>
<main><h1>${title}</h1>
<a rel="ar" href="/m/${id}.usdz">${picture}</a>
<a class="btn" rel="ar" href="/m/${id}.usdz">Открыть в AR на iPhone или iPad</a>
<a class="btn alt" href="/m/${id}.usdz" download>Скачать USDZ (${mb} МБ)</a>
<p class="muted">USDZ открывают Blender, Unreal Engine, Reality Composer. Размеры модели — в метрах. Ссылка работает 30 дней.</p>
<p class="muted">Сделано в приложении СметаПро.</p></main></html>`;
}

/** Убрать просроченные и держать общий объём не больше лимита (старые — первыми). */
export function enforceCap() {
  let entries = [];
  try {
    entries = fs.readdirSync(dir()).filter(validId).map((id) => {
      const folder = path.join(dir(), id);
      let createdAt = 0, size = 0;
      try { const m = JSON.parse(fs.readFileSync(path.join(folder, 'meta.json'), 'utf8')); createdAt = Date.parse(m.createdAt) || 0; } catch { /* битая — уйдёт первой */ }
      for (const name of ['model.usdz', 'poster.jpg']) { try { size += fs.statSync(path.join(folder, name)).size; } catch { /* нет файла */ } }
      return { folder, createdAt, size };
    });
  } catch { return; }
  const now = Date.now();
  for (const e of entries) if (now - e.createdAt > DAYS * 86_400_000) fs.rmSync(e.folder, { recursive: true, force: true });
  entries = entries.filter((e) => now - e.createdAt <= DAYS * 86_400_000).sort((a, b) => a.createdAt - b.createdAt);
  let total = entries.reduce((s, e) => s + e.size, 0);
  while (total > capBytes() && entries.length > 1) {
    const oldest = entries.shift();
    fs.rmSync(oldest.folder, { recursive: true, force: true });
    total -= oldest.size;
  }
}

/** Для тестов. */
export function reset() { recent.clear(); }

/** Удаление аккаунта: ссылки на 3D‑модели, созданные установкой (старые ссылки без владельца истекут сами). */
export function forget(installId) {
  if (!fs.existsSync(dir())) return 0;
  const owner = ownerOf(installId);
  let n = 0;
  for (const id of fs.readdirSync(dir())) {
    if (meta(id)?.owner === owner) { fs.rmSync(path.join(dir(), id), { recursive: true, force: true }); n += 1; }
  }
  return n;
}
