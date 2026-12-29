// «Гуляем вместе»: хозяин прогулки делает ссылку, близкий, мастер или дизайнер открывает её в своём приложении — все идут по
// одному дому, видят, кто где стоит и куда смотрит, показывают пальцем и слышат друг друга. Сервер ничего не понимает и не хранит:
// держит планы комнат в памяти и пересылает сообщения и звук между участниками. Комната живёт три часа и пропадает.
// Лимиты: 10 комнат в сутки на установку, до 6 человек, планы до 4 млн знаков, всего в памяти до TOGETHER_CAP_MB (200), с одного
// адреса — до четверти.
import crypto from 'node:crypto';
import { ApiError } from './util.js';
import { cut, limiter } from './guard.js';
import { newNonce, pageHeaders, validId } from './link-kit.js';
import { APP, languageOf } from './model-page/texts.js';
import { esc } from './model-page/kit.js';

export const HOURS = 3;
const MAX_PEOPLE = 6;
const MAX_PLANS = 4_000_000;
/** Сообщение (место, жест) и кусочек звука. */
const MAX_TEXT = 2048, MAX_SOUND = 4096;
/** В секунду от одного человека: 10 раз место, 25 кусочков звука — с запасом. */
const PER_SECOND = 60;
const rooms = new Map();
const recent = limiter({ max: 10, ms: 86_400_000 });
const capBytes = () => Number(process.env.TOGETHER_CAP_MB || 200) * 1024 * 1024;
const alive = (id) => { const room = validId(id) ? rooms.get(id) : null; return room && Date.now() < room.until ? room : null; };

/** { title, lang, plans } → ссылка /g/<id>. `plans` — строка JSON от приложения: сервер её не разбирает. */
export function create(installId, body, ip = '') {
  const now = Date.now();
  sweep(now);
  if (recent.full(installId)) throw new ApiError(429, 'Сегодня уже 10 совместных прогулок — попробуйте завтра.');
  const plans = String(body?.plans ?? '');
  if (plans.length < 2 || plans.length > MAX_PLANS) throw new ApiError(400, 'Дом слишком большой для совместной прогулки.');
  // Русские названия комнат лежат в памяти по два байта на знак.
  const size = plans.length * 2, taken = (list) => list.reduce((sum, room) => sum + room.size, size), all = [...rooms.values()];
  if (taken(all) > capBytes() || taken(all.filter((room) => room.ip === ip)) > capBytes() / 4) throw new ApiError(503, 'Сейчас слишком много совместных прогулок. Попробуйте через полчаса.', { retryable: true });
  const id = crypto.randomBytes(9).toString('base64url');
  rooms.set(id, { title: cut(String(body?.title ?? '').trim(), 120), lang: languageOf(body?.lang), plans, size, ip, until: now + HOURS * 3_600_000, people: new Map(), painted: new Map() });
  recent.add(installId);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/g/${id}`, until: new Date(now + HOURS * 3_600_000).toISOString() };
}

/** Планы для вошедшего; null — прогулка кончилась. */
export function plans(id) {
  const room = alive(id);
  return room && { title: room.title, plans: room.plans, until: new Date(room.until).toISOString(), people: room.people.size };
}

function sweep(now = Date.now()) {
  for (const [id, room] of rooms) if (now >= room.until) { for (const person of room.people.values()) person.end(1001); rooms.delete(id); }
}

// ---------- живое соединение (WebSocket, RFC 6455 — без зависимостей) ----------

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
function frame(opcode, payload) {
  const size = payload.length;
  const head = size < 126 ? Buffer.from([0x80 | opcode, size]) : Buffer.from([0x80 | opcode, 126, size >> 8, size & 255]);
  return Buffer.concat([head, payload]);
}

/** Подключение участника: `/g/<id>/live?name=…&me=…`. `me` — случайный номер телефона в этой прогулке: вернулся после обрыва — прежнее место его. Возвращает false, если адрес не наш. */
export function upgrade(req, socket) {
  let url;
  try { url = new URL(req.url, 'http://local'); } catch { return false; }
  const match = /^\/g\/([A-Za-z0-9_-]{12})\/live$/.exec(url.pathname);
  if (!match) return false;
  const refuse = (status) => { socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`); return true; };
  const room = alive(match[1]), key = String(req.headers['sec-websocket-key'] || '');
  if (!room) return refuse('410 Gone');
  if (String(req.headers.upgrade).toLowerCase() !== 'websocket' || !/^[A-Za-z0-9+/]{22}==$/.test(key)) return refuse('400 Bad Request');
  const me = /^[A-Za-z0-9-]{8,64}$/.test(url.searchParams.get('me') || '') ? url.searchParams.get('me') : null;
  if (me) for (const person of [...room.people.values()]) if (person.me === me) person.end(1000);
  if (room.people.size >= MAX_PEOPLE) return refuse('409 Conflict');
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${crypto.createHash('sha1').update(key + GUID).digest('base64')}\r\n\r\n`);
  enter(room, socket, url.searchParams.get('name'), me);
  return true;
}

function enter(room, socket, rawName, me) {
  const number = [1, 2, 3, 4, 5, 6].find((n) => !room.people.has(n));
  const name = cut(String(rawName ?? '').replace(/[\u0000-\u001f]/g, ' ').trim(), 30);
  let left = false, heard = Date.now(), second = 0, sent = 0, rest = Buffer.alloc(0), parts = [], partsCode = 0;
  const say = (opcode, payload) => { if (!left && !socket.destroyed && socket.writableLength < 512 * 1024) socket.write(frame(opcode, payload)); };
  const others = (opcode, payload) => { for (const [n, person] of room.people) if (n !== number) person.say(opcode, payload); };
  const tell = (value) => others(1, Buffer.from(JSON.stringify(value)));
  const leave = () => {
    if (left) return;
    left = true;
    clearInterval(pulse);
    room.people.delete(number);
    tell({ t: 'left', who: number });
    socket.destroy();
  };
  const end = (code = 1000) => { if (!left && !socket.destroyed) socket.write(frame(8, Buffer.from([code >> 8, code & 255]))); leave(); };
  // Связь пропала молча (телефон в кармане, метро) — через 45 секунд человека в комнате нет.
  const pulse = setInterval(() => { if (Date.now() - heard > 45_000 || Date.now() >= room.until) end(1001); else say(9, Buffer.alloc(0)); }, 15_000);
  pulse.unref?.();
  room.people.set(number, { name, say, end, me });
  say(1, Buffer.from(JSON.stringify({ t: 'hello', you: number, title: room.title, people: [...room.people].filter(([n]) => n !== number).map(([n, p]) => ({ who: n, name: p.name })) })));
  // Как перекрасили до него: дом у вошедшего — каким его сейчас видят остальные.
  for (const text of room.painted.values()) say(1, Buffer.from(text));
  tell({ t: 'joined', who: number, name });

  function message(opcode, payload) {
    const now = Math.floor(Date.now() / 1000);
    if (now !== second) { second = now; sent = 0; }
    // Быстрее человек не ходит и не говорит: лишнее не пересылаем.
    if (++sent > PER_SECOND) return;
    if (opcode === 2) { if (payload.length <= MAX_SOUND) others(2, Buffer.concat([Buffer.from([number]), payload])); return; }
    if (payload.length > MAX_TEXT) return;
    let value;
    try { value = JSON.parse(payload.toString('utf8')); } catch { return; }
    if (!value || typeof value !== 'object' || !['pose', 'point', 'say'].includes(value.t)) return;
    if (value.t === 'say' && Number.isInteger(value.r) && value.r >= 0) {
      const key = `${Number(value.l) || 0}:${value.r}`;
      room.painted.delete(key);
      room.painted.set(key, JSON.stringify({ ...value, who: number, again: true }));
      if (room.painted.size > 60) room.painted.delete(room.painted.keys().next().value);
    }
    tell({ ...value, who: number });
  }

  socket.setNoDelay?.(true);
  socket.setTimeout?.(0);
  socket.on('error', leave);
  socket.on('close', leave);
  socket.on('end', leave);
  socket.on('data', (chunk) => {
    heard = Date.now();
    rest = rest.length ? Buffer.concat([rest, chunk]) : chunk;
    while (rest.length >= 2 && !left) {
      const fin = (rest[0] & 0x80) !== 0, opcode = rest[0] & 15, masked = (rest[1] & 0x80) !== 0;
      let size = rest[1] & 127, at = 2;
      if (size === 126) { if (rest.length < 4) return; size = rest.readUInt16BE(2); at = 4; }
      // Телефон всегда маскирует, а сообщений длиннее 64 КБ здесь не бывает.
      if (!masked || size === 127 || size > 16_384 || (rest[0] & 0x70)) return end(1002);
      if (rest.length < at + 4 + size) return;
      const mask = rest.subarray(at, at + 4), payload = Buffer.from(rest.subarray(at + 4, at + 4 + size));
      for (let i = 0; i < size; i += 1) payload[i] ^= mask[i & 3];
      rest = rest.subarray(at + 4 + size);
      if (opcode === 8) return end();
      if (opcode === 9) { say(10, payload); continue; }
      if (opcode === 10) continue;
      if (opcode === 1 || opcode === 2) { parts = [payload]; partsCode = opcode; } else if (opcode === 0 && partsCode) parts.push(payload); else return end(1002);
      if (parts.reduce((sum, part) => sum + part.length, 0) > 16_384) return end(1009);
      if (fin) { const code = partsCode; partsCode = 0; message(code, parts.length === 1 ? parts[0] : Buffer.concat(parts)); }
    }
  });
}

// ---------- страница приглашения ----------

const TEXT = {
  ru: { title: 'Гуляем по дому вместе', text: 'Откройте в приложении — и вы внутри: видно, кто где стоит и куда смотрит, и слышно голос.', open: 'Войти в дом', get: 'Нет приложения? Поставьте его и откройте эту ссылку ещё раз.', store: 'Открыть App Store', find: 'Найдите в App Store: %s.' },
  en: { title: 'Walk through the home together', text: 'Open it in the app and you are inside: you see who stands where and what they look at, and hear each other.', open: 'Enter the home', get: 'No app yet? Install it and open this link again.', store: 'Open the App Store', find: 'Search the App Store for: %s.' },
  es: { title: 'Recorremos la casa juntos', text: 'Ábralo en la aplicación y estará dentro: verá dónde está cada uno y qué mira, y se oirán.', open: 'Entrar en la casa', get: '¿No tiene la aplicación? Instálela y abra este enlace otra vez.', store: 'Abrir App Store', find: 'Búsquela en App Store: %s.' },
  zh: { title: '一起逛新家', text: '在应用中打开即可进入：能看到每个人的位置和视线，也能听到彼此的声音。', open: '进入房屋', get: '还没有应用？请先安装，然后再次打开此链接。', store: '打开 App Store', find: '在 App Store 搜索：%s。' },
};

export function open(id, nonce = newNonce()) {
  const room = alive(id);
  if (!room) return null;
  const t = TEXT[room.lang] || TEXT.ru, app = APP[room.lang] || APP.ru;
  const store = String(process.env.APP_STORE_URL || '');
  const body = `<!doctype html><html lang="${room.lang === 'zh' ? 'zh-Hans' : room.lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><meta name="color-scheme" content="light dark"><link rel="icon" href="data:,"><title>${esc(room.title || t.title)}</title><meta property="og:title" content="${esc(room.title || t.title)}"><meta property="og:description" content="${t.title}"><meta property="og:site_name" content="${app}">
<style nonce="${nonce}">:root{--page:#ECECE9;--card:#fff;--ink:#17181A;--muted:#55585D}@media (prefers-color-scheme:dark){:root{--page:#17181A;--card:#26282B;--ink:#F5F5F2;--muted:#ABAEB3}}
*{box-sizing:border-box}body{margin:0;min-height:100dvh;display:flex;align-items:center;justify-content:center;padding:24px 20px;background:var(--page);color:var(--ink);font:17px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
main{width:100%;max-width:440px;background:var(--card);border-radius:18px;padding:24px 22px}h1{margin:0 0 8px;font-size:27px;line-height:1.12;font-weight:900;letter-spacing:-.03em}p{margin:0 0 16px;color:var(--muted)}
a.go{display:flex;align-items:center;justify-content:center;min-height:58px;border-radius:14px;background:#FFC400;color:#17181A;font-size:19px;font-weight:800;text-decoration:none}a.shop{margin-top:10px;background:none;color:var(--ink);box-shadow:inset 0 0 0 1.5px var(--muted)}small{display:block;margin-top:16px;color:var(--muted);font-size:15px}</style></head><body><main>
<h1>${esc(room.title || t.title)}</h1><p>${t.text}</p><a class="go" href="smetapro://together/${id}">${t.open}</a>${store ? `<a class="go shop" href="${esc(store)}">${t.store}</a>` : ''}<small>${t.get}${store ? '' : ` ${t.find.replace('%s', app)}`}</small></main></body></html>`;
  return { body, headers: pageHeaders(nonce) };
}

export function reset() { for (const room of rooms.values()) for (const person of room.people.values()) person.end(1001); rooms.clear(); recent.reset(); }
/** Для тестов: сколько людей в прогулке. */
export const people = (id) => rooms.get(id)?.people.size ?? 0;
setInterval(() => sweep(), 600_000).unref();
