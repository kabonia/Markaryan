// Учёт расходов на ИИ по функциям: каждая платная функция пишет строку в data/costs.log
// {t, kind, usd, calls, credits, estimated}. Отчёт: node scripts/cost-report.mjs [дней].
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { newMeter, withCost } from './util.js';
import * as billing from './billing.js';

const file = () => path.join(config.dataDir, 'costs.log');

export function record(entry) {
  try {
    fs.mkdirSync(config.dataDir, { recursive: true });
    fs.appendFileSync(file(), `${JSON.stringify({ t: new Date().toISOString(), ...entry })}\n`);
  } catch { /* учёт не должен ломать ответ */ }
}

/**
 * Выполняет `fn`, считая стоимость всех вызовов ИИ внутри (usage.cost OpenRouter), и пишет строку учёта.
 * `budgetUsd` — потолок расхода этого вызова (дальше ИИ не вызывается), `installId` — чей расход (учёт по аккаунту),
 * `free` — бесплатный вызов. Потраченное ($) — в `track.usd` и, при ошибке, в `error.costUsd` (для честного возврата).
 */
export async function metered(kind, credits, fn, { budgetUsd = Infinity, installId, free = false, track, units } = {}) {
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
    if (installId) billing.spent(installId, meter.total, { free });
    // Для цены по размеру задачи — что это была за задача (модель, разрешение, оценка): по журналу уточняются оценки.
    const about = units?.v2 ? { est: units.estUsd, quote: units.credits, ...(units.model ? { model: units.model } : {}), ...(units.resolution ? { res: units.resolution } : {}),
      ...(units.images ? { images: units.images } : {}), ...(units.chars ? { chars: units.chars } : {}), ...(units.missing !== undefined ? { missing: units.missing } : {}) } : {};
    record({ kind, usd: Number(meter.total.toFixed(5)), calls: meter.calls, credits: credits || 0, ok, estimated: Boolean(meter.estimated), ...(Number.isFinite(budgetUsd) ? { budget: Number(budgetUsd.toFixed(4)) } : {}), ...about });
  }
}
