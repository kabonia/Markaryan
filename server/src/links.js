// «Кто видит объект», часть «по ссылкам»: все живые ссылки объекта одним списком — подрядчику и мастеру (/s), прогулка (/w),
// 3D‑модель (/m), запрос цен (/t), страница мастера (/b), предложение заказчику (/p), наклейка на щиток (/n) — и закрытие любой раньше срока. Хозяин общего объекта видит и закрывает и те ссылки,
// которые сделали другие участники (в том числе бывшие); остальные участники видят тот же список и закрывают только свои.
// Адрес ссылки отдаётся только тому, кто её сделал: остальным — короткая метка.
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError, dayOf } from './util.js';
import { objectId, ownerTag } from './link-kit.js';
import * as shares from './shares.js';
import * as walkShares from './walk-shares.js';
import * as voteShares from './vote-shares.js';
import * as modelShares from './model-shares.js';
import * as passport from './passport.js';
import * as tenders from './tenders.js';
import * as crew from './crew.js';
import * as proposals from './proposals.js';
import * as objectSync from './object-sync.js';

/** Вид ссылки → буква её адреса и хранилище (`links` модуля). Новый вид добавляется одной строкой. */
const KINDS = {
  summary: { letter: 's', store: shares.links },
  walk: { letter: 'w', store: walkShares.links },
  vote: { letter: 'v', store: voteShares.links },
  model: { letter: 'm', store: modelShares.links },
  prices: { letter: 't', store: tenders.links },
  crew: { letter: 'b', store: crew.links },
  passport: { letter: 'n', store: passport.links },
  proposal: { letter: 'p', store: proposals.links },
};
const byLetter = (letter) => Object.values(KINDS).find((kind) => kind.letter === letter)?.store;

// ---------- чьи ссылки ----------
// Запись каждой ссылки читается с диска один раз, дальше — только список папок: объект у неё не меняется, а хозяин — только
// при входе в аккаунт (moved).
const known = new Map();
let knownDir = null;
function catalog() {
  if (knownDir !== config.dataDir) { known.clear(); knownDir = config.dataDir; }
  const present = new Set();
  for (const [kind, { store }] of Object.entries(KINDS)) {
    for (const id of store.ids()) {
      const key = `${kind}/${id}`;
      present.add(key);
      if (known.has(key)) continue;
      const meta = store.raw(id);
      if (meta) known.set(key, { kind, id, key: label(key), owner: meta.owner || null, object: meta.object || null, until: meta.closedAt ? null : store.until(meta) });
    }
  }
  for (const key of known.keys()) if (!present.has(key)) known.delete(key);
  return [...known.values()];
}
/** Гость вошёл в аккаунт: его ссылки — аккаунта. */
export function moved(from, to) {
  const was = ownerTag(from), owner = ownerTag(to);
  for (const link of known.values()) if (link.owner === was) link.owner = owner;
}
/** Метка ссылки для списка: по ней саму ссылку не открыть. */
const label = (key) => crypto.createHash('sha256').update(`link:${key}`).digest('base64url').slice(0, 12);

/** Метка только что сделанной ссылки: по ней приложение закроет её само, если человек передумал отправлять. */
export const keyOf = (kind, id) => label(`${kind}/${id}`);

/** Люди общего объекта; доступ закрыт или сменился — null: свои ссылки человек видит и закрывает всё равно. */
function insiders(installId, code, object) {
  try { return code ? objectSync.insiders(installId, code, object) : null; } catch (error) {
    if (error instanceof ApiError && [403, 404, 410].includes(error.status)) return null;
    throw error;
  }
}
/** Кто спрашивает: свои ссылки — всегда; участник общего объекта — ещё и ссылки остальных. */
function asker(installId, { object, code } = {}) {
  const me = ownerTag(installId);
  const inside = insiders(installId, code, object);
  const names = new Map((inside?.people || []).map((p) => [ownerTag(p.install), p]));
  return { me, object: objectId(object), owner: Boolean(inside?.owner), names };
}
/** Относится ли ссылка к объекту и к кому‑то из его людей. Чужая с тем же номером объекта в список не попадёт. */
const ofObject = (who, link) => Boolean(who.object) && link.object === who.object && (link.owner === who.me || who.names.has(link.owner));
const mayClose = (who, link) => link.owner === who.me || (who.owner && ofObject(who, link));

/** Последний день старых ссылок, у которых хозяин не записан: закрыть их раньше нельзя, они доживают срок. */
function unsignedUntil(all) {
  const days = all.filter((link) => !link.owner && link.until && Date.parse(link.until) > Date.now()).map((link) => link.until);
  return days.length ? days.sort().at(-1) : null;
}

// ---------- для приложения ----------

/**
 * Живые ссылки объекта: что это, для кого, до какого дня, дольше какого дня не живёт (`last`), открывали ли (`opens: null` — у старой ссылки не считали). Свои
 * ссылки, у которых объект не записан (сделаны прежней версией приложения), — тоже, с `bound: false`.
 */
export function list(installId, { object, code } = {}) {
  const who = asker(installId, { object, code });
  const all = catalog();
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  const links = [];
  for (const link of all) {
    const mine = link.owner === who.me;
    const bound = ofObject(who, link);
    if (!bound && !(mine && !link.object)) continue;
    const meta = KINDS[link.kind].store.alive(link.id);
    if (!meta) continue;
    const maker = mine ? null : who.names.get(link.owner);
    links.push({
      key: link.key, kind: link.kind, title: meta.title || '', to: meta.to || null, bound, mine,
      by: maker ? { name: maker.name, gone: maker.gone } : null, canClose: mayClose(who, link),
      createdAt: meta.createdAt, until: KINDS[link.kind].store.until(meta), last: KINDS[link.kind].store.last?.(meta) ?? null, limits: Boolean(KINDS[link.kind].store.limit), opens: Number.isInteger(meta.opens) ? meta.opens : null, openedAt: meta.openedAt || null,
      ...(link.kind === 'prices' ? { bids: meta.bids?.length || 0, chosen: Boolean(meta.winner) } : {}),
      ...(mine ? { url: `${base}/${KINDS[link.kind].letter}/${link.id}` } : {}),
    });
  }
  links.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
  return { links, unsignedUntil: unsignedUntil(all) };
}

/**
 * Закрыть ссылку раньше срока — `{ key }` или все ссылки объекта — `{ all: true }`. Повтор после обрыва связи — не ошибка:
 * ссылки уже нет, значит, она и не открывается.
 */
export function close(installId, body = {}) {
  const who = asker(installId, body);
  const all = catalog();
  if (body.all === true) {
    const mine = all.filter((link) => ofObject(who, link) && mayClose(who, link) && isAlive(link));
    for (const link of mine) shut(link);
    return { ok: true, closed: mine.length };
  }
  const link = all.find((x) => x.key === String(body.key ?? ''));
  if (!link || !isAlive(link)) return { ok: true, closed: 0 };
  if (!mayClose(who, link)) throw new ApiError(403, 'Закрыть ссылку может тот, кто её сделал, или хозяин объекта.', { code: 'not_owner' });
  shut(link);
  return { ok: true, closed: 1 };
}
/** «До пятницы»: в названный день ссылка перестанет открываться сама. `until` null — снова общий срок. */
export function limit(installId, body = {}) {
  const who = asker(installId, body), closesAt = dayOf(body.until);
  const link = catalog().find((x) => x.key === String(body.key ?? ''));
  if (!link || !isAlive(link)) throw new ApiError(404, 'Ссылка уже закрыта.', { code: 'closed_link' });
  if (!mayClose(who, link)) throw new ApiError(403, 'Менять срок ссылки может тот, кто её сделал, или хозяин объекта.', { code: 'not_owner' });
  const { store } = KINDS[link.kind];
  if (!store.limit) throw new ApiError(400, 'У этой ссылки срок не меняется.', { code: 'no_limit' });
  store.limit(link.id, closesAt);
  return { ok: true, until: store.until(store.alive(link.id)) };
}
const isAlive = (link) => Boolean(KINDS[link.kind].store.alive(link.id));
const shut = (link) => KINDS[link.kind].store.close(link.id);

/** Все ссылки установки (удалили аккаунт). */
export function closeAll(installId) {
  const me = ownerTag(installId);
  const mine = catalog().filter((link) => link.owner === me && isAlive(link));
  for (const link of mine) shut(link);
  return mine.length;
}

// ---------- для страниц ----------

/** Человек открыл страницу ссылки: `letter` — буква адреса. Ссылки нет — молча. */
export function opened(letter, id, agent) {
  try { byLetter(letter)?.opened(id, agent); } catch { /* удалена параллельно */ }
}

/** Закрыта хозяином (а не вышел срок). */
export const isClosed = (letter, id) => Boolean(byLetter(letter)?.closed(id));
