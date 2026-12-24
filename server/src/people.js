// Аккаунт человека: вход по номеру или почте, один баланс, покупки и ссылки на всех его телефонах.
//
// Весь сервер ведёт счёт по номеру установки. Аккаунт — это номер, на который ведут все телефоны человека (`wallet`):
//   • вошёл новый человек — его номером становится номер этого телефона: всё сделанное гостем уже в аккаунте;
//   • вошёл с другого телефона — тот дальше работает под номером аккаунта, а сделанное на нём гостем переходит туда же
//     (join.js), прежний номер гостя запоминается (aliases.js);
//   • вышел — телефон получает новый пустой номер гостя: баланс и покупки остались в аккаунте.
//
// DATA_DIR/people.json. Номер телефона и почта целиком не хранятся: для входа — отпечаток, на экран — «+7 900 ••• •• 67».
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError } from './util.js';
import { cleanText, fingerprint } from './guard.js';
import { keepCopy, readState, renewCopies, writeWhole } from './files.js';
import * as aliases from './aliases.js';
import * as billing from './billing.js';
import { join } from './join.js';

/** Телефонов на одном аккаунте: на одиннадцатом выходит тот, где входили раньше всех. */
const MAX_PHONES = 10;
const file = () => path.join(config.dataDir, 'people.json');
let state = null, dir = null;
function load() {
  if (state && dir === config.dataDir) return state;
  dir = config.dataDir;
  state = readState(file()).state;
  // people — аккаунты; keys — способ входа → аккаунт; phones — телефон → аккаунт; guests — телефон после выхода → номер гостя.
  for (const part of ['people', 'keys', 'phones', 'guests']) state[part] ||= {};
  return state;
}
function save() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  keepCopy(file());
  writeWhole(file(), state);
}

const phoneTag = (raw) => fingerprint('phone-install', raw);
const keyOf = (kind, value) => `${kind}:${fingerprint(`login-${kind}`, value)}`;
const personOf = (raw) => { const at = load().phones[phoneTag(raw)]; return at ? load().people[at.person] ?? null : null; };

/** Под каким номером этот телефон сейчас: аккаунта, гостя после выхода или своим. */
export function idFor(raw) {
  const person = personOf(raw);
  return person ? person.wallet : load().guests[phoneTag(raw)] ?? aliases.resolve(raw);
}

/** Под этим номером — чей-то аккаунт, а не гость. */
export const isWallet = (installId) => Object.values(load().people).some((p) => p.wallet === installId);

/** Аккаунт для экрана приложения; null — гость. */
export function look(raw) {
  const person = personOf(raw);
  if (!person) return null;
  const phones = Object.values(load().phones).filter((p) => p.person === person.id).length;
  return { name: person.name || '', since: person.at, phones, ways: Object.entries(person.ways).map(([kind, { shown, at }]) => ({ kind, shown, at })) };
}

/** Телефон больше не в аккаунте: дальше он — новый гость. Свой прежний номер ему не вернуть: под ним теперь аккаунт. */
function detach(tag) {
  const s = load();
  delete s.phones[tag];
  s.guests[tag] = freshGuest();
}
function freshGuest() {
  const id = crypto.randomUUID().toUpperCase();
  billing.guest(id);
  return id;
}

function attach(raw, person, now) {
  const s = load(), tag = phoneTag(raw);
  s.phones[tag] = { person: person.id, at: now };
  delete s.guests[tag];
  const mine = Object.entries(s.phones).filter(([, p]) => p.person === person.id).sort(([, a], [, b]) => a.at.localeCompare(b.at));
  for (const [old] of mine.slice(0, -MAX_PHONES)) detach(old);
}

/**
 * Способ входа подтверждён: войти, завести аккаунт или (`link`) добавить способ к своему. `shown` — как показать его на экране.
 * Возвращает { status: 'new' | 'known' | 'linked', joined } — `joined` — что перешло от гостя.
 */
export function enter(raw, { kind, value, shown }, { link = false, name = '', now = new Date().toISOString() } = {}) {
  const s = load(), key = keyOf(kind, value), owner = s.people[s.keys[key]] ?? null, me = personOf(raw);
  const way = { key, shown, at: now };
  if (me) {
    if (owner && owner !== me) {
      throw link ? new ApiError(409, kind === 'phone' ? 'Этот номер уже привязан к другому аккаунту.' : 'Эта почта уже привязана к другому аккаунту.', { code: 'taken' })
        : new ApiError(409, 'На этом iPhone уже открыт другой аккаунт. Сначала выйдите из него.', { code: 'signed_in' });
    }
    if (!owner && !link) throw new ApiError(409, 'На этом iPhone уже открыт другой аккаунт. Сначала выйдите из него.', { code: 'signed_in' });
    // Сменили номер или почту — прежние больше не входят.
    if (!owner && me.ways[kind]) delete s.keys[me.ways[kind].key];
    me.ways[kind] = way; s.keys[key] = me.id;
    save();
    return { status: owner && !link ? 'known' : 'linked', joined: null };
  }
  const from = idFor(raw);
  if (!owner) {
    const id = crypto.randomBytes(9).toString('base64url');
    const person = { id, wallet: from, name: cleanName(name), at: now, ways: { [kind]: way } };
    s.people[id] = person; s.keys[key] = id;
    attach(raw, person, now);
    save();
    return { status: 'new', joined: null };
  }
  if (owner.ways[kind]?.key === key) owner.ways[kind].shown = shown;
  const joined = from === owner.wallet ? null : join(from, owner.wallet);
  attach(raw, owner, now);
  save();
  return { status: 'known', joined };
}

/** Имя: его видят мастера и участники общих объектов. */
const cleanName = (value) => cleanText(value, 40).replace(/\s+/g, ' ');
export function rename(raw, name) {
  const person = personOf(raw);
  if (!person) throw new ApiError(401, 'Сначала войдите в аккаунт.', { code: 'signed_out' });
  person.name = cleanName(name);
  save();
}

/** Выйти на этом телефоне; `everywhere` — на всех (телефон потеряли). Повтор — не ошибка. */
export function leave(raw, { everywhere = false } = {}) {
  const person = personOf(raw);
  if (!person) return;
  const mine = Object.entries(load().phones).filter(([, p]) => p.person === person.id).map(([tag]) => tag);
  for (const tag of everywhere ? mine : [phoneTag(raw)]) detach(tag);
  save();
}

/** «Удалить данные» (erase.js): аккаунта больше нет, его телефоны — снова сами по себе. */
export function forgetInstall(installId, { dry = false } = {}) {
  const s = load(), person = Object.values(s.people).find((p) => p.wallet === installId);
  const guests = Object.entries(s.guests).filter(([, id]) => id === installId);
  if (dry) return person ? 1 : 0;
  if (!person && !guests.length) return 0;
  if (person) {
    delete s.people[person.id];
    for (const [key, id] of Object.entries(s.keys)) if (id === person.id) delete s.keys[key];
    for (const [tag, p] of Object.entries(s.phones)) if (p.person === person.id) detach(tag);
  }
  for (const [tag] of guests) s.guests[tag] = freshGuest();
  save();
  renewCopies(file());
  return person ? 1 : 0;
}

/** Для тестов. */
export function reset() { state = null; }
