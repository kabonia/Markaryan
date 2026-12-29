// «Наклейка на щиток»: приложение публикует паспорт объекта — что внутри стен и чем отделано, — и печатает код /n/<ключ>. Мастер
// через годы наводит телефон и видит фото труб и проводов по комнатам, краску, плитку и затирку. Хранится 10 лет в
// DATA_DIR/passports/<ключ>/; хозяин обновляет ту же страницу — наклейку перепечатывать не нужно — и закрывает её в «Кто видит
// объект». Денег, адреса, имён и телефонов на странице нет: приложение их не присылает, а лишние поля не берём.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { freeSpace, limiter } from './guard.js';
import { APP, day, esc, languageOf as knownLanguage, shell } from './page-kit.js';
import { folderLinks, linkMeta, objectId, ownerTag, seenScript } from './link-kit.js';

export const DAYS = 3650;
export const LIMITS = { rooms: 40, lines: 40, photos: 40, photoBytes: 700_000, passports: 30 };
const dir = () => path.join(config.dataDir, 'passports');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'passport.json', days: DAYS });
const recent = limiter({ max: 60, ms: 86_400_000 });
const line = (value, max) => String(value ?? '').replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').trim().slice(0, max);
const list = (value, max) => (Array.isArray(value) ? value.slice(0, max) : []);
const isJpeg = (b) => b.length > 100 && b.length <= LIMITS.photoBytes && b[0] === 0xff && b[1] === 0xd8;
const photoName = (value) => { const id = String(value ?? '').toLowerCase(); return /^[0-9a-f-]{8,40}$/.test(id) ? id : ''; };

/**
 * { id?, title, rooms: [{ name, lines: [{ title, value }], photos: [{ id, caption, wall, date, image? }] }] } → { id, url, need }.
 * `id` — своя прежняя страница: содержимое меняется, адрес на наклейке — нет. Фото без `image`, которых на сервере ещё нет, —
 * в `need`: приложение дошлёт их вторым запросом, а повтор после обрыва не гоняет всё заново.
 */
export function publish(installId, body, { object, lang } = {}) {
  if (recent.full(installId)) throw new ApiError(429, 'Паспорт сегодня обновляли слишком часто. Попробуйте завтра.');
  const old = links.alive(body?.id), mine = ownerTag(installId);
  if (body?.id && (!old || old.owner !== mine)) throw new ApiError(404, 'Эта наклейка закрыта. Сделайте новую.', { code: 'closed_link' });
  const rooms = list(body?.rooms, LIMITS.rooms).map((r) => ({
    name: line(r?.name, 80),
    lines: list(r?.lines, LIMITS.lines).map((l) => ({ title: line(l?.title, 80), value: line(l?.value, 200) })).filter((l) => l.title && l.value),
    photos: list(r?.photos, LIMITS.photos).map((p) => ({ id: photoName(p?.id), caption: line(p?.caption, 160), wall: line(p?.wall, 40), date: line(p?.date, 10), image: String(p?.image ?? '') })).filter((p) => p.id),
  })).filter((r) => r.name && (r.lines.length || r.photos.length));
  if (!rooms.length) throw new ApiError(400, 'Паспорт пуст: добавьте фото стен или отделку комнаты.');
  let left = LIMITS.photos;
  for (const room of rooms) { room.photos = room.photos.slice(0, left); left -= room.photos.length; }
  const own = links.of(mine).filter((id) => links.alive(id));
  if (!old && own.length >= LIMITS.passports) {
    throw new ApiError(429, `Наклеек уже ${LIMITS.passports}. Закройте те, что не нужны, в «Кто видит объект».`);
  }
  // Место одной установки (PASSPORT_OWNER_MB, 200): код уже напечатан, поэтому старое само не уходит — новое не принимаем.
  const sent = rooms.reduce((sum, room) => room.photos.reduce((all, photo) => all + photo.image.length * 0.75, sum), 0);
  if (sent && own.reduce((sum, id) => sum + links.bytes(id), sent) > Number(process.env.PASSPORT_OWNER_MB || 200) * 1024 * 1024) {
    throw new ApiError(429, 'Фото стен заняли всё место. Закройте наклейки, что не нужны, в «Кто видит объект».');
  }
  if (freeSpace() < 1_000_000_000) throw new ApiError(503, 'Сейчас паспорт не сохранить. Попробуйте позже.', { retryable: true });
  const id = old ? body.id : crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id), file = (name) => path.join(folder, `${name}.jpg`);
  fs.mkdirSync(folder, { recursive: true });
  const need = [], keep = new Set();
  for (const { photos } of rooms) {
    for (const photo of photos) {
      const image = Buffer.from(photo.image, 'base64');
      delete photo.image;
      keep.add(photo.id);
      if (isJpeg(image)) fs.writeFileSync(file(photo.id), image); else if (!fs.existsSync(file(photo.id))) need.push(photo.id);
    }
  }
  for (const name of fs.readdirSync(folder)) if (name.endsWith('.jpg') && !keep.has(name.slice(0, -4))) fs.rmSync(path.join(folder, name), { force: true });
  const now = new Date().toISOString(), meta = old ?? { createdAt: now, ...linkMeta(installId, { object }) };
  const next = { ...meta, object: objectId(object) ?? meta.object, title: line(body?.title, 120), lang: knownLanguage(body?.lang) ?? lang ?? old?.lang ?? 'ru', rooms, updatedAt: now };
  links.add(id, next);
  recent.add(installId);
  return { id, url: `${(process.env.PUBLIC_URL || '').replace(/\/$/, '')}/n/${id}`, need, updatedAt: now };
}

export function image(id, name) {
  if (!links.alive(id) || !photoName(name)) return null;
  try { return fs.readFileSync(path.join(dir(), id, `${name}.jpg`)); } catch { return null; }
}

export const languageOf = (id) => { const meta = links.alive(id); return meta && (meta.lang ?? 'ru'); };

const WORDS = {
  ru: { over: 'Паспорт объекта', title: 'Паспорт объекта', under: 'Что спрятано в стенах и чем отделано', rooms: 'Комнаты', walls: 'Внутри стен', finish: 'Чем отделано', taken: 'снято',
    warn: 'Это фото и записи хозяина, а не съёмка сквозь стену. Перед сверлением проверьте место детектором.', made: 'Записано %s в приложении' },
  en: { over: 'Home passport', title: 'Home passport', under: 'What is inside the walls and what the finishes are', rooms: 'Rooms', walls: 'Inside the walls', finish: 'Finishes', taken: 'taken',
    warn: 'These are the owner’s photos and notes, not a view through the wall. Check the spot with a detector before drilling.', made: 'Recorded on %s in' },
  es: { over: 'Pasaporte de la vivienda', title: 'Pasaporte de la vivienda', under: 'Qué hay dentro de las paredes y qué acabados tiene', rooms: 'Habitaciones', walls: 'Dentro de las paredes', finish: 'Acabados', taken: 'foto del',
    warn: 'Son fotos y notas del propietario, no una imagen a través de la pared. Antes de taladrar, compruebe el lugar con un detector.', made: 'Registrado el %s en la app' },
  zh: { over: '房屋档案', title: '房屋档案', under: '墙内有什么、用了哪些饰面材料', rooms: '房间', walls: '墙内', finish: '饰面', taken: '拍摄于',
    warn: '这是房主的照片和记录，并非透视墙体。钻孔前请用探测器检查。', made: '于 %s 记录，应用：' },
};

export function page(id, lang = 'ru') {
  const meta = links.alive(id);
  if (!meta) return null;
  const T = WORDS[lang] ?? WORDS.ru, here = (name) => fs.existsSync(path.join(dir(), id, `${name}.jpg`));
  const jump = meta.rooms.length > 2 ? `<div class="card chips">${meta.rooms.map((r, i) => `<a class="go" href="#r${i}">${esc(r.name)}</a>`).join('')}</div>` : '';
  const rooms = meta.rooms.map((room, i) => {
    const photos = room.photos.filter((p) => here(p.id)).map((p) => {
      const facts = [p.wall, p.date && `${T.taken} ${day(lang, p.date, true)}`].filter(Boolean).join(' · ');
      return `<figure><img src="/n/${id}/${p.id}.jpg" alt="${esc(p.caption || room.name)}" loading="lazy"><figcaption>${p.caption ? `<b>${esc(p.caption)}</b>` : ''}${facts ? `<span>${esc(facts)}</span>` : ''}</figcaption></figure>`;
    }).join('');
    const lines = room.lines.map((l) => `<div class="row"><div class="name">${esc(l.title)}</div><div>${esc(l.value)}</div></div>`).join('');
    return `<h2 id="r${i}">${esc(room.name)}</h2>${photos ? `<div class="card"><p class="muted">${T.walls}</p>${photos}</div>` : ''}${lines ? `<div class="card"><p class="muted">${T.finish}</p>${lines}</div>` : ''}`;
  }).join('');
  const style = '<style>figure{margin:0 0 16px}figure:last-child{margin:0}figure img{display:block;width:100%;height:auto;border-radius:14px;background:var(--calm)}figcaption{padding-top:8px}figcaption span{display:block;color:var(--muted);font-size:15px}.go{padding:11px 14px;border-radius:12px;background:var(--calm);font-weight:600;text-decoration:none}</style>';
  return shell({ lang, title: meta.title || T.title, over: T.over, heading: meta.title || T.title, under: T.under, head: style,
    body: `<div class="card note">${T.warn}</div>${jump}${rooms}`, foot: `${esc(T.made.replace('%s', day(lang, meta.updatedAt, true)))} ${APP[lang]}${seenScript(`/n/${id}`)}` });
}
