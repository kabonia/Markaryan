// Номера, которые теперь значат другой номер. Гость вошёл в аккаунт, который уже был: его прежний номер дальше ведёт на номер
// аккаунта (people.js), и всё, что он начал гостем — оплаченная смета, задание видеокарты, платёж, — доходит до аккаунта.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { readState, renewCopies, writeWhole } from './files.js';

const file = () => path.join(config.dataDir, 'aliases.json');
let map = null, dir = null;
function load() {
  if (map && dir === config.dataDir) return map;
  dir = config.dataDir;
  map = new Map(Object.entries(readState(file()).state));
  return map;
}
function save() {
  fs.mkdirSync(config.dataDir, { recursive: true });
  writeWhole(file(), Object.fromEntries(load()));
}

/** Чей это номер сейчас. */
export function resolve(id) {
  let at = id;
  for (let step = 0; step < 8 && load().has(at); step += 1) at = load().get(at);
  return at;
}
/** Прежние номера этого аккаунта. */
export const of = (id) => [...load().keys()].filter((from) => from !== id && resolve(from) === id);
export const pairs = () => [...load().keys()].map((from) => [from, resolve(from)]);
export function add(from, to) {
  if (from === to || resolve(to) === from) return;
  load().set(from, to);
  save();
}
/** Аккаунт удалён: его прежних номеров больше нет — и в копиях файла тоже. */
export function drop(id) {
  const mine = of(id);
  if (!mine.length) return;
  for (const from of mine) load().delete(from);
  save();
  renewCopies(file());
}
