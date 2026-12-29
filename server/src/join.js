// Гость вошёл в аккаунт, который уже был: всё, что сервер хранит под номером гостя, переходит к аккаунту. Задания (сметы, сканы,
// ролики, файлы) узнают нового хозяина по прежнему номеру сами (aliases.js) — их не прервать и не потерять посреди работы;
// остальное переписывается здесь.
// Новый раздел с данными установки — строкой сюда. Не забыт ли он, проверяет test/login.test.js.
import * as aliases from './aliases.js';
import * as billing from './billing.js';
import * as objectSync from './object-sync.js';
import * as shares from './shares.js';
import * as walkShares from './walk-shares.js';
import * as voteShares from './vote-shares.js';
import * as modelShares from './model-shares.js';
import * as passport from './passport.js';
import * as proposals from './proposals.js';
import * as crew from './crew.js';
import * as tenders from './tenders.js';
import * as support from './support.js';
import * as hh from './hh.js';
import * as avito from './avito.js';
import { moved } from './links.js';
import { ownerTag } from './guard.js';

function links(from, to) {
  const was = ownerTag(from), owner = ownerTag(to);
  for (const store of [shares.links, walkShares.links, voteShares.links, modelShares.links, passport.links, proposals.links]) {
    for (const id of store.of(was)) store.update(id, { owner });
  }
}

/** Возвращает, сколько кредитов гостя пришло в аккаунт. Повтор ничего не меняет. */
export function join(from, to) {
  // Сначала новый адрес: сервер упадёт посреди переноса — остаток гостя сольётся с аккаунтом при запуске (billing.js).
  aliases.add(from, to);
  const joined = billing.join(from, to);
  for (const [name, move] of Object.entries({ objects: objectSync.moveInstall, links, crew: crew.moveInstall, tenders: tenders.moveInstall, support: support.moveInstall, hh: hh.moveInstall, avito: avito.moveInstall, seen: moved })) {
    try { move(from, to); } catch (error) { console.error(`[join] ${name}:`, error); }
  }
  return joined;
}
