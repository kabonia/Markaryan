// Удаление аккаунта из приложения (App Store 5.1.1(v)): всё, что сервер хранит по установке, — баланс и покупки,
// обращения, тендеры, сканы, сметы, сборки, общие объекты, ссылки на модели, ключи App Attest, заявки hh/Avito.
// Обезличенно остаются только записи о покупках (закон о бухучёте) и приёмки в рейтинге подрядчиков (без номера).
import * as billing from './billing.js';
import * as support from './support.js';
import * as tenders from './tenders.js';
import * as houseScans from './house-scans.js';
import * as smeta from './smeta.js';
import * as photo3d from './photo3d.js';
import * as media from './media.js';
import * as objectSync from './object-sync.js';
import * as modelShares from './model-shares.js';
import * as attest from './attest.js';
import * as hh from './hh.js';
import * as avito from './avito.js';

export function erase(installId) {
  const removed = {};
  const step = (name, fn) => { try { removed[name] = fn(installId); } catch (error) { removed[name] = 'error'; console.warn(`[account] ${name}:`, error.message); } };
  step('support', support.forget);
  step('tenders', tenders.forget);
  step('houseScans', houseScans.forget);
  step('smeta', smeta.forget);
  step('photo3d', photo3d.forget);
  step('media', media.forget);
  step('objects', objectSync.forgetInstall);
  step('models', modelShares.forget);
  step('hh', hh.forget);
  step('avito', avito.forget);
  step('attest', attest.forget);
  // Баланс — последним: до этого шага ошибка где‑то ещё не оставит человека без аккаунта с данными.
  step('billing', billing.forget);
  console.log('[account] удалён аккаунт', JSON.stringify(removed));
  return { ok: !Object.values(removed).includes('error'), removed };
}
