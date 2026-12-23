// Учёт расходов на ИИ по функциям: каждая платная функция пишет строку в data/costs.log
// {t, kind, usd, calls, credits, estimated}. Отчёт: node scripts/cost-report.mjs [дней].
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { newMeter, withCost } from './util.js';
import * as billing from './billing.js';

const file = () => path.join(config.dataDir, 'costs.log');
/** Чей расход — хеш установки (не сам ID): по нему и номеру операции журнал сводится с billing-ledger без личных данных. */
export const ownerHash = (installId) => crypto.createHash('sha256').update(`costs:${installId}`).digest('hex').slice(0, 16);
/** Установка удалила свои данные, пока шёл вызов, — расход остаётся ничьим. */
export const owner = (installId) => (installId && !billing.isErased(installId) ? ownerHash(installId) : undefined);

export function record(entry) {
  try {
    fs.mkdirSync(config.dataDir, { recursive: true });
    fs.appendFileSync(file(), `${JSON.stringify({ t: new Date().toISOString(), ...entry })}\n`);
  } catch { /* учёт не должен ломать ответ */ }
}

/**
 * Расход вне metered (видеокарта, смета по этапам) — в счёт аккаунта: платная часть — отдельно (защита
 * от перерасхода), `free` — за счёт сервера (сбой, после которого всё вернулось; перерасход сверх бюджета).
 */
export function bill(installId, usd, { free = false } = {}) {
  if (installId && usd > 0) billing.spent(installId, usd, { free });
}
/** Расход задания: платная часть — не больше `capUsd` (что покрыла оплата), остальное — за счёт сервера. */
export function billSplit(installId, usd, capUsd) {
  const paid = Math.max(0, Math.min(usd, Number(capUsd) || 0));
  bill(installId, paid);
  bill(installId, usd - paid, { free: true });
  return paid;
}

/**
 * Выполняет `fn`, считая стоимость всех вызовов ИИ внутри (usage.cost OpenRouter), и пишет строку учёта.
 * `budgetUsd` — потолок расхода этого вызова (дальше ИИ не вызывается), `installId` — чей расход (учёт по аккаунту),
 * `free` — бесплатный вызов (или функция (ok) → bool: расход сервера при таком исходе). Потраченное ($) — в `track.usd`
 * и, при ошибке, в `error.costUsd` (для честного возврата).
 */
export async function metered(kind, credits, fn, { budgetUsd = Infinity, installId, free = false, track, units, op, ref, paidBy } = {}) {
  const meter = newMeter(budgetUsd);
  let ok = false;
  try {
    const result = await withCost(meter, fn);
    ok = true;
    return result;
  } catch (error) {
    if (error && typeof error === 'object') error.costUsd = meter.total;
    throw error;
  } finally {
    if (track) { track.usd = meter.total; track.unmetered = Boolean(meter.unmetered); }
    // free может зависеть от исхода: сбой, после которого вернулось всё (пакет, бесплатное), — расход сервера.
    if (installId) billing.spent(installId, meter.total, { free: typeof free === 'function' ? Boolean(free(ok)) : free });
    // Для цены по размеру задачи — что это была за задача (модель, разрешение, оценка): по журналу уточняются оценки.
    const about = units?.v2 ? { est: units.estUsd, quote: units.credits, ...(units.model ? { model: units.model } : {}), ...(units.resolution ? { res: units.resolution } : {}),
      ...(units.images ? { images: units.images } : {}), ...(units.chars ? { chars: units.chars } : {}), ...(units.missing !== undefined ? { missing: units.missing } : {}) } : {};
    // op — номер операции в billing-ledger, ref — ключ задачи приложения, who — хеш установки.
    // paidBy — чем оплачен вызов: credits, pack, free (квота дня, бесплатная функция), redraw (перерисовка за счёт сервера).
    const by = typeof paidBy === 'function' ? paidBy() : paidBy;
    const link = { ...(by ? { paidBy: by } : {}), ...(op ? { op } : {}), ...(typeof ref === 'string' && ref.length <= 300 ? { ref } : {}), ...(installId ? { who: owner(installId) } : {}) };
    // Расход за счёт сервера, не входящий в цену: прерванные кадры подстраховки, провайдеры без цены (оценка).
    const hidden = { ...(meter.wasted ? { wasted: Number(meter.wasted.toFixed(5)) } : {}), ...(meter.unmeteredCalls ? { unmetered: meter.unmeteredBy, unmeteredUsd: Number((meter.unmeteredUsd || 0).toFixed(5)) } : {}) };
    record({ kind, ...link, ...hidden, usd: Number(meter.total.toFixed(5)), calls: meter.calls, credits: credits || 0, ok, estimated: Boolean(meter.estimated), ...(Number.isFinite(budgetUsd) ? { budget: Number(budgetUsd.toFixed(4)) } : {}), ...about });
  }
}
