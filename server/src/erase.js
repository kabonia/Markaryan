// «Удалить данные»: одним разом всё, что сервер хранит об установке приложения. Своё удаляется; из чужого (объект другого
// хозяина, рейтинг мастера) уходит только след этой установки; журналы денег нужны учёту — они обезличиваются: операции
// остаются, а чьи они, узнать нельзя. Повторять можно сколько угодно раз.
// Новый раздел, который хранит данные установки, — строкой в STEPS. Не забыт ли он, проверяет test/erase.test.js: после
// удаления номера установки не должно быть ни в одном файле.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError } from './util.js';
import { ownerTag } from './guard.js';
import { namesIn, rewriteLog, writeWhole } from './files.js';
import * as billing from './billing.js';
import * as costs from './costs.js';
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
import * as smeta from './smeta.js';
import * as houseScans from './house-scans.js';
import * as photo3d from './photo3d.js';
import * as media from './media.js';
import * as cad from './cad.js';
import * as hh from './hh.js';
import * as avito from './avito.js';
import * as attest from './attest.js';
import * as people from './people.js';
import * as aliases from './aliases.js';
import * as freePhrases from './free-phrases.js';
import * as answerVoice from './answer-voice.js';
import * as voiceAhead from './voice-ahead.js';
import * as assistant from './assistant.js';

/** Что удаляем: `forget(installId, { dry })` возвращает, сколько нашлось; `dry` — только посчитать. */
const STEPS = [
  { key: 'objects', title: 'Общие объекты', forget: objects },
  { key: 'links', title: 'Ссылки, которые вы отправляли', forget: links },
  { key: 'crew', title: 'Ссылки мастерам и их ответы', forget: crew.forgetInstall },
  { key: 'prices', title: 'Запросы цен мастеров', forget: tenders.forgetInstall },
  { key: 'support', title: 'Обращения в поддержку', forget: support.forgetInstall },
  { key: 'estimates', title: 'Сметы по документам', forget: smeta.forgetInstall },
  { key: 'houses', title: 'Сканы дома снаружи', forget: houseScans.forgetInstall },
  { key: 'items', title: 'Предметы и участки в 3D', forget: photo3d.forgetInstall },
  { key: 'videos', title: 'Видеопрогулки и улучшенные картинки', forget: media.forgetInstall },
  { key: 'drawings', title: 'Файлы IFC и STEP', forget: cad.forgetInstall },
  { key: 'vacancies', title: 'Заявки на сайтах с работой', forget: (id, options) => hh.forgetInstall(id, options) + avito.forgetInstall(id, options) },
  { key: 'account', title: 'Аккаунт: имя и способы входа', forget: people.forgetInstall },
];
/** Что остаётся и почему — человеку. */
const KEPT = [
  { key: 'payments', title: 'Операции с кредитами и покупками — для учёта, без связи с вами' },
  { key: 'gift', title: 'Отметка, что подарок новичку уже был' },
  { key: 'common', title: 'Общие цены, нормы и звук фраз помощника — в них нет, чьи они' },
];

/** Общие объекты: свои закрываются, из чужих установка выходит — и её следа в них не остаётся. */
async function objects(installId, { dry = false } = {}) {
  const root = path.join(config.dataDir, 'objects');
  let count = 0;
  for (const name of namesIn(root)) {
    const code = /^([A-Z0-9]{8})\.json$/.exec(name)?.[1];
    if (!code) continue;
    const file = path.join(root, name);
    // Ищем, пропуская вперёд остальные запросы (объект — до 5 МБ), а меняем одним тактом, по свежей записи.
    if (!(await fs.promises.readFile(file).catch(() => '')).includes(installId)) continue;
    const now = () => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; } };
    const entry = now();
    if (entry?.owner === installId || entry?.members?.includes(installId)) {
      count += 1;
      if (!dry) objectSync.leave(installId, code);
    }
    if (dry) continue;
    // Сам объект (`workspace`) — работа людей, номеров установок в нём нет: совпало с чем‑то внутри — это не след установки.
    const { workspace, ...marks } = now() || {};
    if (JSON.stringify(marks).includes(installId)) writeWhole(file, { ...without(marks, installId), workspace });
  }
  if (!dry) objectSync.forgetKeys(installId);
  return count;
}
/** То же значение, но без записей с номером установки — ни ключом, ни значением. */
function without(value, installId) {
  if (value === installId) return null;
  if (Array.isArray(value)) return value.filter((item) => item !== installId).map((item) => without(item, installId));
  if (!value || typeof value !== 'object') return value;
  return Object.fromEntries(Object.entries(value).filter(([key]) => key !== installId).map(([key, item]) => [key, without(item, installId)]));
}

/** Ссылки: сводка (/s), прогулка (/w), 3D‑модель (/m), предложение (/p), наклейка на щиток (/n). Содержимое удаляется, а по адресу до конца срока видно, что доступ закрыт. */
function links(installId, { dry = false } = {}) {
  const mine = ownerTag(installId);
  let count = 0;
  for (const store of [shares.links, walkShares.links, voteShares.links, modelShares.links, passport.links, proposals.links]) {
    for (const id of store.of(mine)) {
      count += 1;
      if (!dry) store.close(id);
    }
  }
  return count;
}

/** Что хранится сейчас — для экрана подтверждения. Просмотр читает с диска все общие объекты, поэтому они идут по одному. */
let look = Promise.resolve();
let looking = 0;
export function preview(installId) {
  if (looking >= 20) throw new ApiError(503, 'Сервер сейчас занят. Попробуйте через минуту.', { retryable: true, code: 'busy' });
  looking += 1;
  const job = look.then(async () => {
    const items = [];
    for (const { key, title, forget } of STEPS) {
      const count = await forget(installId, { dry: true });
      if (count) items.push({ key, title, count });
    }
    return { items, ...billing.holdings(installId), kept: KEPT };
  }).finally(() => { looking -= 1; });
  look = job.catch(() => {});
  return job;
}

/** Удаления идут по одному. `memory(installId)` — забыть и то, что в памяти маршрутов; `phone` — номер телефона, с которого просят. */
let turn = Promise.resolve();
let queued = 0;
export function run(installId, { memory, phone = installId } = {}) {
  if (queued >= 20) throw new ApiError(503, 'Сервер сейчас занят. Попробуйте через минуту.', { retryable: true, code: 'busy' });
  queued += 1;
  const job = turn.then(() => erase(installId, memory, phone)).finally(() => { queued -= 1; });
  turn = job.catch(() => {});
  return job;
}

async function erase(installId, memory, phone) {
  // Прежние номера этого человека, пока он был гостем: в журналах они ещё есть.
  const before = aliases.of(installId);
  const deleted = [], failed = [], { subscription } = billing.holdings(installId);
  for (const { key, title, forget } of STEPS) {
    try {
      const count = await forget(installId);
      if (count) deleted.push({ key, title, count });
    } catch (error) { failed.push(key); console.error(`[erase] ${key}:`, error); }
  }
  for (const id of new Set([installId, phone])) attest.forgetInstall(id);
  freePhrases.forgetInstall(installId);
  answerVoice.forgetInstall(installId);
  voiceAhead.forgetInstall(installId);
  assistant.forgetInstall(installId);
  memory?.(installId);
  // Баланс и журналы — последними: остановленные задания ещё дописывают туда свои строки.
  const name = billing.forgetInstall(installId, before);
  if (name) for (const id of [installId, ...before]) await cleanLogs(id, name);
  aliases.drop(installId);
  if (failed.length) throw new ApiError(503, 'Удалилось не всё. Попробуйте ещё раз через минуту.', { retryable: true });
  console.log(`[erase] данные установки удалены: ${deleted.map(({ key, count }) => `${key} ${count}`).join(', ') || 'только баланс'}`);
  return { ok: true, deleted, kept: KEPT, subscription };
}

async function cleanLogs(installId, name) {
  await rewriteLog(path.join(config.dataDir, 'billing-ledger.log'), (line) => withoutPerson(line, installId, name));
  const who = `"who":"${costs.ownerHash(installId)}"`, nobody = `"who":"${costs.ownerHash(name)}"`;
  await rewriteLog(path.join(config.dataDir, 'costs.log'), (line) => line.replace(who, nobody));
  billing.erasureDone(installId);
}
/** Сервер остановили посреди удаления: при запуске дописать журналы. */
export async function resume() {
  for (const [installId, name] of billing.unfinishedErasures()) { await cleanLogs(installId, name); aliases.drop(installId); }
}

/** Строки, где нужен номер платежа: по нему сверяют покупки и находят возврат денег. */
const PAYMENTS = new Set(['grant', 'trial', 'monthly', 'sandbox', 'sandbox-limit', 'sandbox-renewal', 'sandbox-revoke', 'revoke', 'prorate', 'moved']);
/** Чужая строка, где упомянута эта установка: номер меняется на имя; номер платежа (`ref`) — чужой, его не трогаем. */
function renamed(value, installId, name) {
  if (typeof value === 'string') return value.replaceAll(installId, name);
  if (Array.isArray(value)) return value.map((item) => renamed(item, installId, name));
  if (!value || typeof value !== 'object') return value;
  return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, key === 'ref' ? item : renamed(item, installId, name)]));
}
/** Строка журнала операций без человека: вместо номера установки — случайное имя, без названий его смет, ключей задач и адресов. */
function withoutPerson(line, installId, name) {
  if (!line.includes(installId)) return line;
  let entry;
  try { entry = JSON.parse(line); } catch { return null; } // оборванная строка
  if (entry.installId !== installId) return JSON.stringify(renamed(entry, installId, name));
  entry.installId = name;
  for (const key of ['title', 'ip', 'proof', ...(PAYMENTS.has(entry.type) ? [] : ['ref'])]) delete entry[key];
  return JSON.stringify(entry);
}
