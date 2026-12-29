// «Предложение заказчику ссылкой»: приложение мастера отправляет цену, сроки, платежи и до трёх вариантов — заказчик открывает
// /p/<id> в браузере без приложения: своя комната в 3D (ссылка /m/<id> той же установки), цена, сроки, и подписывает пальцем.
// Мастер видит, что страницу открыли, на чём задержались и что выбрали; после подписи присылает копию PDF — её скачивает и заказчик.
// Хранится 60 дней в DATA_DIR/proposals/<id>/. Лимиты: 20 предложений в сутки на установку, снимок и подпись — до 1,5 МБ и 150 КБ;
// место — до PROPOSAL_OWNER_MB (500) на установку и PROPOSAL_CAP_MB (3 000) на всех: первыми уходят самые давние без подписи.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { limiter, needRoom } from './guard.js';
import { folderLinks, linkMeta, newNonce, overflow, ownerTag, pageHeaders, seenScript } from './link-kit.js';
import { languageOf } from './page-kit.js';
import * as modelShares from './model-shares.js';
import { expired, page } from './proposal-page.js';

export const DAYS = 60;
const MAX_PDF = 8 * 1024 * 1024, MAX_SIGN = 150_000, MAX_SECTIONS = 40;
const dir = () => path.join(config.dataDir, 'proposals');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'proposal.json', days: DAYS });
const recent = limiter({ max: 20, ms: 86_400_000 });
/** Со страницы: отметки «смотрит» и попытки подписать — с одного адреса, чтобы чужой скрипт не писал на диск без конца. */
const looks = limiter({ max: 600, ms: 3_600_000 }), signs = limiter({ max: 20, ms: 3_600_000 });
const at = (id, name) => path.join(dir(), id, name);
const megabytes = (name, standard) => Number(process.env[name] || standard) * 1024 * 1024;
/** Место одной установки: дальше — только закрыв прежние. */
function ownRoom(installId, add) {
  if (links.of(ownerTag(installId)).reduce((sum, id) => sum + links.bytes(id), add) <= megabytes('PROPOSAL_OWNER_MB', 500)) return;
  throw new ApiError(429, 'Предложения заняли всё место. Закройте те, что не нужны, в «Кто видит объект».');
}
const publicURL = () => (process.env.PUBLIC_URL || '').replace(/\/$/, '');

const line = (value, max = 120) => String(value ?? '').replace(/[\u0000-\u001f]+/g, ' ').trim().slice(0, max);
const text = (value, max = 1500) => String(value ?? '').replace(/[\u0000-\u0009\u000b-\u001f]+/g, ' ').trim().slice(0, max);
const sum = (value) => { const n = Number(value); return Number.isFinite(n) && n >= 0 && n < 1e12 ? Math.round(n) : 0; };
const list = (value, max) => (Array.isArray(value) ? value : []).slice(0, max);
/** Части страницы, по которым считаем, где заказчик задержался. */
export const PLACES = ['model', 'price', 'terms', 'sign'];

const parts = (value) => list(value, MAX_SECTIONS).map((s) => ({ title: line(s?.title), sum: sum(s?.sum) })).filter((s) => s.title);
const pays = (value) => list(value, 20).map((s) => ({ title: line(s?.title), note: line(s?.note, 200), sum: sum(s?.sum) })).filter((s) => s.title);
const option = (value) => ({ title: line(value?.title, 60), note: line(value?.note, 200), total: sum(value?.total), sections: parts(value?.sections), pays: pays(value?.pays) });

/** Новое предложение. `body` — { number, title, maker, client, city, term, start, until, options, model, picture, terms, notes }. */
export function create(installId, body, { object, lang } = {}) {
  if (recent.full(installId)) throw new ApiError(429, 'Сегодня уже 20 предложений — попробуйте завтра.');
  const options = list(body?.options, 3).map(option).filter((o) => o.total > 0);
  if (!options.length) throw new ApiError(400, 'В предложении нет цены.');
  needRoom();
  const picture = Buffer.from(String(body?.picture ?? ''), 'base64');
  ownRoom(installId, picture.length);
  const model = modelShares.isOwn(String(body?.model ?? ''), installId) ? String(body.model) : null;
  const id = crypto.randomBytes(9).toString('base64url');
  fs.mkdirSync(path.join(dir(), id), { recursive: true });
  const hasPicture = picture.length > 100 && picture.length <= 1_500_000 && picture[0] === 0xff && picture[1] === 0xd8;
  if (hasPicture) fs.writeFileSync(at(id, 'room.jpg'), picture);
  const client = line(body?.client, 80);
  const meta = {
    title: line(body?.title) || 'Ремонт', number: line(body?.number, 40), client, city: line(body?.city, 60), term: line(body?.term), start: line(body?.start, 60),
    until: /^\d{4}-\d{2}-\d{2}/.test(String(body?.until ?? '')) ? String(body.until).slice(0, 10) : null,
    maker: { name: line(body?.maker?.name), phone: line(body?.maker?.phone, 30), about: line(body?.maker?.about, 200) },
    options, best: Math.min(Math.max(0, Math.trunc(Number(body?.best) || 0)), options.length - 1), terms: list(body?.terms, 12).map((t) => text(t, 600)).filter(Boolean), notes: list(body?.notes, 30).map((t) => text(t, 400)).filter(Boolean),
    ...(model ? { model } : {}), ...(hasPicture ? { picture: true } : {}), ...(lang ? { lang } : {}),
    createdAt: new Date().toISOString(), seconds: {}, ...linkMeta(installId, { object, to: client }),
  };
  links.add(id, meta);
  recent.add(installId);
  return { id, url: `${publicURL()}/p/${id}`, days: DAYS, until: links.until(meta) };
}

// ---------- мастеру ----------

/** Чужая ссылка — та же «не найдена»: о ней ничего не узнать. */
function own(id, installId) {
  const meta = links.alive(id);
  if (!meta || meta.owner !== ownerTag(installId)) throw new ApiError(404, 'Предложение не найдено.');
  return meta;
}

/** Что с ним: открывали ли, где задержались, что выбрали и подписали. `sign` — сама подпись, только когда спрашивают одно. */
function state(id, meta, full = false) {
  const spent = Object.entries(meta.seconds || {}).sort((a, b) => b[1] - a[1]);
  const signed = meta.signed && { name: meta.signed.name, at: meta.signed.at, option: meta.signed.option, total: meta.options[meta.signed.option]?.total ?? 0,
    ...(full ? { image: read(id, 'sign.png')?.toString('base64') ?? null } : {}) };
  return { id, url: `${publicURL()}/p/${id}`, number: meta.number, title: meta.title, client: meta.client || '', opens: meta.opens || 0, openedAt: meta.openedAt || null, seconds: spent.reduce((all, [, s]) => all + s, 0), place: spent[0]?.[0] ?? null,
    choice: Number.isInteger(meta.choice) ? meta.choice : null, signed: signed || null, copy: Boolean(meta.copy) };
}
export const status = (installId, id) => state(id, own(id, installId), true);
/** Все живые предложения установки одним ответом — для фонового обновления и списка «Выданные». */
export function all(installId) {
  return { proposals: links.of(ownerTag(installId)).map((id) => [id, links.alive(id)]).filter(([, meta]) => meta).map(([id, meta]) => state(id, meta)) };
}

/** Копия PDF с обеими подписями: её скачает заказчик на той же странице. */
export function copy(installId, id, buffer) {
  const meta = own(id, installId);
  if (!meta.signed) throw new ApiError(409, 'Заказчик ещё не подписал.');
  if (!Buffer.isBuffer(buffer) || buffer.length < 100 || buffer.length > MAX_PDF || buffer.subarray(0, 4).toString('latin1') !== '%PDF') throw new ApiError(400, 'Копия должна быть PDF до 8 МБ.');
  needRoom();
  ownRoom(installId, buffer.length);
  fs.writeFileSync(at(id, 'copy.pdf'), buffer);
  links.update(id, { copy: true });
  return { ok: true };
}

// ---------- заказчику ----------

function read(id, name) { try { return fs.readFileSync(at(id, name)); } catch { return null; } }
const FILES = { 'room.jpg': 'image/jpeg', 'sign.png': 'image/png', 'copy.pdf': 'application/pdf' };
/** Файл страницы: снимок комнаты, подпись или копия PDF; нет — null. */
export function file(id, name) {
  const body = links.alive(id) && FILES[name] ? read(id, name) : null;
  return body && { body, type: FILES[name] };
}

/** Страница и её заголовки; ссылки нет — null. */
export function open(id, language, nonce = newNonce()) {
  const meta = links.alive(id);
  if (!meta) return null;
  const body = page({ ...meta, id, lang: language ?? languageOf(meta.lang) ?? 'ru', expires: links.until(meta), model: meta.model ? modelShares.view(meta.model) : null },
    { base: publicURL(), nonce, seen: seenScript(`/p/${id}`, nonce) });
  return { body, headers: pageHeaders(nonce) };
}
export const language = (id) => links.alive(id)?.lang ?? null;

/** Страница открыта и на экране: сколько секунд у какой части и какой вариант выбран. */
export function look(id, body, ip) {
  const meta = looks.take(ip) ? links.alive(id) : null;
  if (!meta || meta.signed) return;
  const seconds = { ...meta.seconds };
  let left = 60;
  for (const place of PLACES) {
    const add = Math.min(left, Math.max(0, Math.round(Number(body?.seconds?.[place]) || 0)));
    if (!add) continue;
    // За час на одной части — больше не считаем: страницу забыли открытой.
    seconds[place] = Math.min(3600, (seconds[place] || 0) + add);
    left -= add;
  }
  const choice = Number(body?.choice);
  links.update(id, { seconds, lookedAt: new Date().toISOString(), ...(Number.isInteger(choice) && meta.options[choice] ? { choice } : {}) });
}

/** Подпись пальцем: имя, выбранный вариант и рисунок PNG. Второй раз не подписывают — ответ тот же. */
export function sign(id, body, ip) {
  const meta = links.alive(id);
  if (!meta) throw new ApiError(404, 'Предложение больше не открывается.');
  if (meta.signed) return { ok: true, at: meta.signed.at, name: meta.signed.name, option: meta.signed.option };
  if (expired(meta)) throw new ApiError(409, 'Срок цены вышел. Попросите исполнителя обновить предложение.', { code: 'old' });
  if (!signs.take(ip)) throw new ApiError(429, 'Слишком много попыток. Подождите немного.');
  const name = line(body?.name, 80), choice = Number(body?.option);
  if (name.length < 2) throw new ApiError(400, 'Напишите имя и фамилию.', { code: 'name' });
  if (!Number.isInteger(choice) || !meta.options[choice]) throw new ApiError(400, 'Выберите вариант.', { code: 'option' });
  const image = Buffer.from(String(body?.image ?? '').replace(/^data:image\/png;base64,/, ''), 'base64');
  if (image.length < 200 || image.length > MAX_SIGN || image.readUInt32BE(0) !== 0x89504e47) throw new ApiError(400, 'Распишитесь пальцем в рамке.', { code: 'image' });
  fs.writeFileSync(at(id, 'sign.png'), image);
  const signed = { name, option: choice, at: new Date().toISOString() };
  links.update(id, { signed, choice });
  return { ok: true, ...signed };
}

/** Для «Что нового» (news.js): открыли первый раз и подписали. */
export function news(installId, since) {
  const out = [];
  for (const id of links.of(ownerTag(installId))) {
    const meta = links.alive(id);
    if (!meta) continue;
    const base = { id, title: meta.title, name: meta.signed?.name || meta.client, text: meta.number };
    if (meta.firstAt && Date.parse(meta.firstAt) > since) out.push({ ...base, kind: 'proposal', at: meta.firstAt, status: 'opened', total: meta.options[meta.best].total,
      place: Object.entries(meta.seconds || {}).sort((a, b) => b[1] - a[1])[0]?.[0] ?? null });
    if (meta.signed && Date.parse(meta.signed.at) > since) out.push({ ...base, kind: 'proposal', at: meta.signed.at, status: 'signed', total: meta.options[meta.signed.option].total });
  }
  return out;
}
/** Страницу открыл человек (links.opened): первый раз — отдельно, о нём говорит уведомление. */
export function noted(id) {
  const meta = links.alive(id);
  if (meta?.openedAt && !meta.firstAt) links.update(id, { firstAt: meta.openedAt });
}

/** Места занято больше разрешённого — лишнее (link-kit.overflow); подписанное не трогаем. */
export function enforceCap() {
  const all = links.ids().map((id) => ({ id, meta: links.raw(id), size: links.bytes(id) })).filter((one) => one.meta && !one.meta.signed);
  for (const { id } of overflow(all.map(({ id, meta, size }) => ({ id, size, at: Date.parse(meta.createdAt) || 0, owner: meta.owner ?? id })), megabytes('PROPOSAL_CAP_MB', 3000))) {
    fs.rmSync(path.join(dir(), id), { recursive: true, force: true });
  }
}

/** Просроченные — с диска. */
export function cleanup(now = Date.now()) {
  let removed = 0;
  for (const id of links.ids()) {
    const created = Date.parse(links.raw(id)?.createdAt);
    if (!(now - created <= DAYS * 86_400_000)) { fs.rmSync(path.join(dir(), id), { recursive: true, force: true }); removed += 1; }
  }
  return removed;
}
