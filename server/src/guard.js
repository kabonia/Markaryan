// Общие предохранители сервера: чей это адрес за прокси, «не больше N за период» с уборкой за собой, отпечатки вместо
// адресов и номеров в файлах, место на диске и память под тела запросов, обрезка текста без половинок знаков.
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';

const number = (name, fallback) => { const v = Number(process.env[name]); return process.env[name]?.trim() && Number.isFinite(v) && v >= 0 ? v : fallback; };

// ---------- адрес ----------

/** Своя сеть: прокси на этом же сервере или в Docker. Только ему верим, когда он называет адрес человека. */
const LOCAL = new net.BlockList();
for (const [address, bits] of [['127.0.0.0', 8], ['10.0.0.0', 8], ['172.16.0.0', 12], ['192.168.0.0', 16], ['169.254.0.0', 16]]) LOCAL.addSubnet(address, bits, 'ipv4');
for (const [address, bits] of [['::1', 128], ['fc00::', 7], ['fe80::', 10]]) LOCAL.addSubnet(address, bits, 'ipv6');
const isLocal = (ip) => LOCAL.check(ip, net.isIPv6(ip) ? 'ipv6' : 'ipv4');

/** Адрес без обёрток: «::ffff:1.2.3.4» → «1.2.3.4», порт, скобки и зона — прочь; не адрес — пусто. */
function plainIP(value) {
  let s = String(value ?? '').trim().replace(/^\[([^\]]+)\](?::\d+)?$/, '$1').replace(/%.*$/, '').replace(/^::ffff:(?=\d+\.)/i, '');
  if (/^\d+\.\d+\.\d+\.\d+:\d+$/.test(s)) s = s.replace(/:\d+$/, '');
  return net.isIP(s) ? s.toLowerCase() : '';
}
/** IPv6 — по сети /64: дом или телефон получает её целиком и меняет адреса внутри неё сам. */
function household(ip) {
  if (!net.isIPv6(ip)) return ip;
  const [head, tail] = ip.split('::');
  const left = head ? head.split(':') : [], right = tail ? tail.split(':') : [];
  const groups = tail === undefined ? left : [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill('0'), ...right];
  return `${groups.slice(0, 4).map((g) => Number.parseInt(g, 16).toString(16)).join(':')}::/64`;
}

/**
 * Адрес человека для пределов «с одного адреса». Прокси (Caddy, nginx) дописывает его последним в X-Forwarded-For; что
 * стояло в заголовке раньше, прислал сам отправитель. Перед прокси есть ещё своя сеть доставки — PROXY_HOPS=1.
 */
export function clientIP(req) {
  const direct = plainIP(req.socket?.remoteAddress);
  if (direct && !isLocal(direct)) return household(direct);
  const chain = String(req.headers?.['x-forwarded-for'] || '').split(',').map(plainIP).filter(Boolean);
  const outside = chain.filter((ip) => !isLocal(ip));
  return household(outside.at(-1 - number('PROXY_HOPS', 0)) ?? outside[0] ?? chain.at(-1) ?? direct);
}

// ---------- отпечатки ----------

let secretValue = null;
let secretDir = null;
function secret() {
  if (secretValue && secretDir === config.dataDir) return secretValue;
  const file = path.join(config.dataDir, 'ids-secret');
  let value = '';
  try { value = fs.readFileSync(file, 'utf8').trim(); } catch (error) { if (error.code !== 'ENOENT') throw error; }
  if (value.length < 32) {
    value = crypto.randomBytes(32).toString('base64url');
    fs.mkdirSync(config.dataDir, { recursive: true });
    fs.writeFileSync(`${file}.tmp`, value, { mode: 0o600 });
    fs.renameSync(`${file}.tmp`, file);
  }
  secretValue = value; secretDir = config.dataDir;
  return value;
}
/** Отпечаток для файлов: одинаковый у одного и того же значения, обратно не восстанавливается. `kind` — чтобы не сличить разные файлы. */
export const fingerprint = (kind, value) => crypto.createHmac('sha256', secret()).update(`${kind}:${value}`).digest('hex').slice(0, 24);

/** Чья ссылка (/s, /w, /m): хеш установки, а не сам номер. */
export const ownerTag = (installId) => crypto.createHash('sha256').update(`model-owner:${installId}`).digest('hex').slice(0, 32);

// ---------- «не больше N за период» ----------

const limiters = new Set();
const MAX_KEYS = 100_000;
/**
 * Счётчик по ключу (установка, адрес, код): не больше `max` событий за `ms`. Старое убирается само. `max` — число или
 * функция, если предел читается из настроек.
 */
export function limiter({ max, ms }) {
  const seen = new Map();
  const cap = () => (typeof max === 'function' ? max() : max);
  const recent = (key, now) => (seen.get(key) || []).filter((at) => now - at < ms);
  const self = {
    /** Предел уже выбран? Ничего не записывает. */
    full: (key, now = Date.now()) => recent(key, now).length >= cap(),
    add(key, now = Date.now()) {
      if (seen.size >= MAX_KEYS && !seen.has(key)) {
        self.sweep(now);
        if (seen.size >= MAX_KEYS) seen.delete(seen.keys().next().value);
      }
      seen.set(key, [...recent(key, now), now]);
    },
    /** Можно ещё раз — записать и вернуть true; нельзя — false. */
    take(key, now = Date.now()) { if (self.full(key, now)) return false; self.add(key, now); return true; },
    sweep(now = Date.now()) { for (const [key, list] of seen) if (now - list.at(-1) >= ms) seen.delete(key); },
    /** Событие не состоялось — не считать. */
    forget: (key) => seen.delete(key),
    size: () => seen.size,
    reset: () => seen.clear(),
  };
  limiters.add(self);
  return self;
}
setInterval(() => { for (const one of limiters) one.sweep(); }, 10 * 60_000).unref();

// ---------- место на диске ----------

let disk = { at: 0, dir: '', free: Infinity };
/** Свободно на диске с данными, байт (узнаём не чаще пяти раз в секунду); узнать нельзя — считаем, что есть. */
export function freeSpace(now = Date.now()) {
  if (disk.dir === config.dataDir && now - disk.at < 200) return disk.free;
  let free = Infinity;
  try { const s = fs.statfsSync(config.dataDir); free = s.bavail * s.bsize; } catch { /* нет папки или системы */ }
  disk = { at: now, dir: config.dataDir, free };
  return free;
}
/**
 * Перед приёмом файлов и по его ходу: последние DISK_MIN_FREE_MB (300) — для балансов и обращений, загрузки их не занимают.
 * Обещанные байты других загрузок не считаем: пустые соединения с большой длиной в заголовке заняли бы место у всех.
 */
export function needRoom(bytes = 0) {
  if (freeSpace() - bytes >= number('DISK_MIN_FREE_MB', 300) * 1024 * 1024) return;
  throw new ApiError(503, 'На сервере сейчас нет места для загрузок. Попробуйте позже.', { retryable: true, code: 'busy' });
}

// ---------- память под тела запросов ----------

const heldBy = new Map();
let held = 0;
/** Всего под тела запросов: восьмая часть памяти сервера, но не меньше 256 МБ (в четверть помещается самая большая смета) и не больше 512. */
const BODIES_MB = Math.round(Math.min(512, Math.max(256, os.totalmem() / 8 / 1024 / 1024)));
/**
 * Учёт памяти под тело запроса: всем вместе — не больше BODIES_MAX_MB, одному адресу — четверть. Держится до конца ответа
 * (`release`): фото и документы лежат в памяти, пока ИИ отвечает.
 */
export function bodyMemory(address) {
  let mine = 0;
  return {
    add(bytes) {
      const max = number('BODIES_MAX_MB', BODIES_MB) * 1024 * 1024, own = heldBy.get(address) || 0;
      if (held + bytes > max || own + bytes > max / 4) throw new ApiError(503, 'Сервер сейчас занят. Попробуйте через минуту.', { retryable: true, code: 'busy' });
      mine += bytes; held += bytes; heldBy.set(address, own + bytes);
    },
    release() {
      if (!mine) return;
      const left = (heldBy.get(address) || 0) - mine;
      if (left > 0) heldBy.set(address, left); else heldBy.delete(address);
      held -= mine; mine = 0;
    },
  };
}
export const bodiesHeld = () => held;

/**
 * Тело запроса целиком, не больше `limit` байт; память под него — в общем счёте (`req.memory`). Отказали посреди загрузки —
 * остаток дочитывается в никуда: иначе связь рвётся, и вместо «слишком большой» приложение видит «нет сети».
 */
export async function readAll(req, limit, tooBig = 'Слишком большой запрос (фото больше допустимого).') {
  const chunks = [];
  let size = 0;
  try {
    if (Number(req.headers?.['content-length']) > limit) throw new ApiError(413, tooBig);
    for await (const chunk of req.iterator?.({ destroyOnReturn: false }) ?? req) {
      size += chunk.length;
      if (size > limit) throw new ApiError(413, tooBig);
      req.memory?.add(chunk.length);
      chunks.push(chunk);
    }
  } catch (error) { req.resume?.(); throw error; }
  return Buffer.concat(chunks);
}

// ---------- текст ----------

/** Первые `n` знаков, не разрывая смайлик пополам: половинку знака приложение не прочитает. */
export function cut(value, n) {
  const s = String(value ?? '').slice(0, n);
  return /[\ud800-\udbff]$/.test(s) ? s.slice(0, -1) : s;
}
/** Строка от человека: без управляющих и невидимых знаков, меняющих порядок букв, до `n` знаков. */
export const cleanText = (value, n) => cut(String(value ?? '').replace(/[\u0000-\u001f\u007f-\u009f\u200b\u200e\u200f\u2028-\u202e\u2066-\u2069\ufeff]/g, ' ').trim(), n).trim();
/** То же, но с переводами строк (описание, комментарий). */
export const cleanLines = (value, n) => String(value ?? '').replace(/\r\n?/g, '\n').split('\n').map((line) => cleanText(line, n)).join('\n').replace(/\n{3,}/g, '\n\n').trim().slice(0, n).toWellFormed();

/** JSON для ответа: одиночная половинка знака (её не читает весь ответ целиком) заменяется на «�». */
export function jsonText(body) {
  const data = JSON.stringify(body);
  return data.includes('\\ud') ? data.replace(/(?<!\\)((?:\\\\)*)\\ud[89a-f][0-9a-f]{2}/g, '$1\ufffd') : data;
}
