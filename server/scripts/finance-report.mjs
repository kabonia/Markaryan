#!/usr/bin/env node
// Финансовый отчёт за период: приход, расход и множитель (приход / расход) по видам функций,
// подсказки для формулы v4 (НАКЛ — бесплатный расход к оплаченному, РАЗБРОС — 85-й перцентиль факта к оценке),
// подарки и постоянные расходы. Сигнал: вид ниже цели при ≥ 20 вызовах — код выхода 2 (cron шлёт отчёт в чат).
//   node scripts/finance-report.mjs [дней=7] [--json] [--target 3] [--fx 90] [--fixed 0]
// Данные: DATA_DIR (по умолчанию ./data) — costs.log и billing-ledger.log. Постоянные расходы за месяц, ₽:
// --fixed или FIN_FIXED_RUB_MONTH (сервер + видеокарта + сбор цен), в отчёте — их доля за период.
import fs from 'node:fs';
import path from 'node:path';
import { PRODUCTS, PACKS, PRICES, netRub } from '../src/billing.js';
import { owner } from '../src/costs.js';
import { pricesStatus } from '../src/house.js';

const args = process.argv.slice(2);
const opt = (name, fallback) => { const i = args.indexOf(`--${name}`); return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : fallback; };
const days = Number(args.find((a) => /^\d+(\.\d+)?$/.test(a)) || 7);
const asJson = args.includes('--json');
const target = Number(opt('target', process.env.FIN_TARGET || 3));
const fx = Number(opt('fx', process.env.BILLING_RUB_PER_USD_COST || 90));
const fixedMonth = Number(opt('fixed', process.env.FIN_FIXED_RUB_MONTH || 0));
const dir = path.resolve(opt('data', process.env.DATA_DIR || 'data'));
const now = Date.now();
const since = now - days * 86_400_000;
const MIN_CALLS = 20;
/** Дневная квота помощника и прогрев его подсказки — маркетинговый бюджет, не накладные функции. */
const QUOTA_KINDS = new Set(['helper', 'assistant', 'assistantWarm']);

function readLog(name, timeKey) {
  const file = path.join(dir, name);
  if (!fs.existsSync(file)) return [];
  return fs.readFileSync(file, 'utf8').split('\n').flatMap((line) => {
    if (!line) return [];
    try { const r = JSON.parse(line); return Date.parse(r[timeKey]) >= since ? [r] : []; } catch { return []; }
  });
}
// Установки только с тестовыми покупками App Store (за всё время журнала): их расход — не цена функций,
// а отдельная статья (как подарки); в таблице видов их нет.
const sandboxOnly = (() => {
  const file = path.join(dir, 'billing-ledger.log');
  if (!fs.existsSync(file)) return new Set();
  const sandbox = new Set(), paying = new Set();
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    if (!line.includes('"type":"sandbox"') && !line.includes('"type":"grant"')) continue;
    try { const e = JSON.parse(line); if (e.type === 'sandbox') sandbox.add(e.installId); else if (Number(e.net) > 0) paying.add(e.installId); } catch { /* битая строка */ }
  }
  return new Set([...sandbox].filter((id) => !paying.has(id)));
})();
const sandboxOwners = new Set([...sandboxOnly].map((id) => owner(id)));
const allCosts = readLog('costs.log', 't');
const allLedger = readLog('billing-ledger.log', 'at');
const costs = allCosts.filter((r) => !(r.who && sandboxOwners.has(r.who)));
const ledger = allLedger.filter((e) => !sandboxOnly.has(e.installId) || e.type === 'sandbox');
const round = (x, d = 2) => (Number.isFinite(x) ? Math.round(x * 10 ** d) / 10 ** d : null);
const quantile = (xs, q) => {
  if (!xs.length) return null;
  const s = [...xs].sort((a, b) => a - b);
  const i = (s.length - 1) * q, lo = Math.floor(i), hi = Math.ceil(i);
  return s[lo] + (s[hi] - s[lo]) * (i - lo);
};

// ---------- цена кредита ----------
/** Кредитов за всю покупку: годовая даёт месячные кредиты 12 раз. */
const lifeCredits = (p) => (p.monthly ? p.credits * 12 : p.credits);
/** Худший кредит: минимум чистых за кредит по товарам с кредитами в обоих каналах. */
const worstCredit = Math.min(...PRODUCTS.filter((p) => p.credits > 0).flatMap((p) => ['appstore', 'yookassa'].map((s) => netRub(p, s) / lifeCredits(p))));
/** Пакет: единицы по цене в кредитах (прайс без размера задачи) — чтобы оценить, сколько прихода приходится на единицу. */
const unitListCredits = (k) => (k === 'priceEstimateItem' ? PRICES.priceEstimate25 / 25 : PRICES[k] ?? 1);
const listCredits = (p) => Object.entries(p.grants || {}).reduce((t, [k, n]) => t + n * unitListCredits(k), 0);

const grants = ledger.filter((e) => e.type === 'grant');
const creditSales = grants.map((e) => ({ e, p: PRODUCTS.find((x) => x.id === e.product) })).filter(({ p }) => p && p.credits > 0);
const packSales = grants.map((e) => ({ e, p: PACKS.find((x) => x.id === e.product) })).filter(({ p }) => p);
const soldNet = creditSales.reduce((t, { e }) => t + (Number(e.net) || 0), 0);
const soldCredits = creditSales.reduce((t, { p }) => t + lifeCredits(p), 0);
/** Средняя цена кредита за период (по продажам); продаж нет — худшая. */
const avgCredit = soldCredits > 0 ? soldNet / soldCredits : worstCredit;
const packNet = packSales.reduce((t, { e }) => t + (Number(e.net) || 0), 0);
const packList = packSales.reduce((t, { p }) => t + listCredits(p), 0);
/** ₽ прихода на «кредит по прайсу» единицы пакета: по продажам периода, иначе — по сайту. */
const packRubPerListCredit = packList > 0 ? packNet / packList
  : PACKS.reduce((t, p) => t + netRub(p, 'yookassa') / listCredits(p), 0) / Math.max(1, PACKS.length);

// ---------- по видам ----------
const kinds = {};
const K = (kind) => (kinds[kind] ||= { calls: 0, paidCalls: 0, zeroCalls: 0, failed: 0, usd: 0, paidUsd: 0, zeroUsd: 0, ratios: [], credits: 0, packUses: 0, packListCredits: 0, refunds: 0 });
for (const r of costs) {
  if (r.kind === 'overspend') continue; // справочная строка: расход этого вызова уже в его собственной строке
  const k = K(r.kind || 'unknown');
  // Плюс расход за счёт сервера вне цены: прерванные кадры подстраховки, оценка провайдеров без цены.
  const usd = (Number(r.usd) || 0) + (Number(r.wasted) || 0) + (Number(r.unmeteredUsd) || 0);
  k.calls += 1; k.usd += usd;
  if (r.ok === false) k.failed += 1;
  if ((Number(r.credits) || 0) > 0) { k.paidCalls += 1; k.paidUsd += usd; } else { k.zeroCalls += 1; k.zeroUsd += usd; }
  if (r.ok !== false && Number(r.est) > 0 && usd > 0) k.ratios.push(usd / Number(r.est));
}
for (const e of ledger) {
  if (!e.kind) continue;
  const k = K(e.kind);
  const n = Number(e.credits) || 0;
  if (e.type === 'charge' || e.type === 'extra') k.credits += -n;
  else if (e.type === 'trueup') k.credits -= n;
  else if (e.type === 'refund') { k.credits -= Math.max(0, n); if (e.reason === 'rejected') k.refunds += 1; }
  else if (e.type === 'pack') {
    k.credits += -n;
    k.packUses += 1;
    for (const [unit, count] of Object.entries(e.used || {})) k.packListCredits += count * unitListCredits(unit);
  } else if (e.type === 'pack-refund') {
    for (const [unit, count] of Object.entries(e.used || {})) k.packListCredits -= count * unitListCredits(unit);
  }
}

const rows = Object.entries(kinds).map(([kind, k]) => {
  const costRub = k.usd * fx;
  const revenueAvg = k.credits * avgCredit + k.packListCredits * packRubPerListCredit;
  const revenueWorst = k.credits * worstCredit + k.packListCredits * packRubPerListCredit;
  // Вызовы без кредитов — это и оплаченные пакетом (в costs.log credits = 0), и бесплатные (перерисовки, квота).
  // Пакетные вычитаем по средней цене оплаченного вызова: остаток — бесплатный расход (оценка).
  const paidAvgUsd = k.paidCalls ? k.paidUsd / k.paidCalls : (k.calls ? k.usd / k.calls : 0);
  const freeUsd = Math.max(0, k.zeroUsd - k.packUses * paidAvgUsd);
  const paidUsd = k.usd - freeUsd;
  const overhead = QUOTA_KINDS.has(kind) || !(paidUsd > 0) ? null : freeUsd / paidUsd;
  const p85 = k.ratios.length >= 30 ? quantile(k.ratios, 0.85) : null;
  const multiple = costRub > 0 ? revenueAvg / costRub : null;
  return {
    kind, calls: k.calls, failed: k.failed, costRub: round(costRub), credits: k.credits, packUses: k.packUses, rejected: k.refunds,
    revenueRub: round(revenueAvg), multiple: round(multiple), multipleWorst: round(costRub > 0 ? revenueWorst / costRub : null),
    overhead: round(overhead), spread: p85 === null ? null : round(Math.max(0.05, p85 - 1)), estSamples: k.ratios.length,
    alert: multiple !== null && k.calls >= MIN_CALLS && !QUOTA_KINDS.has(kind) && multiple < target,
  };
}).sort((a, b) => (b.costRub || 0) - (a.costRub || 0));

// ---------- подарки и итог ----------
const GIFT_TYPES = { welcome: 'подарок за установку', trial: 'пробный период', dev: 'подарок разработчикам', support: 'компенсация поддержки' };
const gifts = Object.fromEntries(Object.keys(GIFT_TYPES).map((t) => [t, ledger.filter((e) => e.type === t).reduce((s, e) => s + (Number(e.credits) || 0), 0)]));
// Тестовые покупки App Store (проверка Apple, TestFlight): денег нет — это подарок, а не продажа. Их цена — настоящий
// расход ИИ установок только с ними (лимит — запас, выданный за сутки), а не кредиты на экране.
const sandboxRows = allLedger.filter((e) => e.type === 'sandbox');
const sandboxUsd = allCosts.filter((r) => r.who && sandboxOwners.has(r.who)).reduce((t, r) => t + (Number(r.usd) || 0) + (Number(r.wasted) || 0) + (Number(r.unmeteredUsd) || 0), 0);
const sandbox = {
  purchases: sandboxRows.length, installs: new Set(sandboxRows.map((e) => e.installId)).size, credits: sandboxRows.reduce((t, e) => t + (Number(e.credits) || 0), 0),
  allowanceRub: round(sandboxRows.reduce((t, e) => t + (Number(e.free) || 0), 0)), costRub: round(sandboxUsd * fx),
};
const totalCost = rows.reduce((t, r) => t + (r.costRub || 0), 0);
const totalCredits = rows.reduce((t, r) => t + (r.credits || 0), 0);
const totalRevenue = rows.reduce((t, r) => t + (r.revenueRub || 0), 0);
const fixedRub = fixedMonth * days / 30;
// Возврат тестовой покупки — не возврат денег.
const refunds = ledger.filter((e) => (e.type === 'revoke' || e.type === 'prorate') && !e.sandbox);
const report = {
  period: { days, from: new Date(since).toISOString(), to: new Date(now).toISOString() },
  fx, target, worstCredit: round(worstCredit), avgCredit: round(avgCredit),
  sales: { net: round(soldNet + packNet), credits: soldCredits, packs: packSales.length, purchases: grants.length, moneyRefunds: refunds.length },
  kinds: rows,
  gifts: { credits: gifts, costRubEstimate: round(Object.values(gifts).reduce((t, n) => t + n, 0) * (totalCredits > 0 ? totalCost / totalCredits : 0)) },
  sandbox,
  total: {
    costRub: round(totalCost), revenueRub: round(totalRevenue), multiple: round(totalCost > 0 ? totalRevenue / totalCost : null),
    fixedRub: round(fixedRub), multipleWithFixed: round(totalCost + fixedRub > 0 ? totalRevenue / (totalCost + fixedRub) : null),
  },
  alerts: rows.filter((r) => r.alert).map((r) => r.kind),
  housePrices: pricesStatus(),
};

if (asJson) console.log(JSON.stringify(report, null, 2));
else {
  const f = (x) => (x === null || x === undefined ? '—' : String(x).replace('.', ','));
  console.log(`Финансы за ${days} дн. (курс расходов ${fx} ₽/$, цель ${target}×). Кредит: средний ${f(report.avgCredit)} ₽, худший ${f(report.worstCredit)} ₽.`);
  console.log(`Продажи: покупок ${report.sales.purchases}, чистыми ${f(report.sales.net)} ₽; возвратов денег ${report.sales.moneyRefunds}.`);
  console.log(['вид'.padEnd(14), 'вызовов'.padStart(7), 'расход ₽'.padStart(10), 'кредитов'.padStart(9), 'приход ₽'.padStart(10), '×'.padStart(6), '× худш.'.padStart(8), 'НАКЛ'.padStart(6), 'РАЗБРОС'.padStart(8), ' пометки'].join(' '));
  for (const r of rows) {
    const notes = [r.alert ? `⚠ ниже ${target}×` : '', r.failed ? `сбоев ${r.failed}` : '', r.packUses ? `пакетом ${r.packUses}` : '', r.rejected ? `брак ${r.rejected}` : '', QUOTA_KINDS.has(r.kind) ? 'в т. ч. бесплатная квота' : '', r.calls < MIN_CALLS ? 'мало данных' : ''].filter(Boolean).join(', ');
    console.log([r.kind.padEnd(14), String(r.calls).padStart(7), f(r.costRub).padStart(10), String(r.credits).padStart(9), f(r.revenueRub).padStart(10), f(r.multiple).padStart(6), f(r.multipleWorst).padStart(8), f(r.overhead).padStart(6), f(r.spread).padStart(8), ` ${notes}`].join(' '));
  }
  const g = report.gifts.credits;
  console.log(`Подарено кредитов: ${Object.entries(g).map(([t, n]) => `${GIFT_TYPES[t]} ${n}`).join(', ')} — расход ≈ ${f(report.gifts.costRubEstimate)} ₽ (если их потратят).`);
  const sb = report.sandbox;
  if (sb.purchases || sb.costRub) console.log(`Тестовые покупки App Store: за период ${sb.purchases} на ${sb.installs} установках, кредитов ${sb.credits}; запас на ИИ ${f(sb.allowanceRub)} ₽, расход ИИ установок только с тестовыми покупками ${f(sb.costRub)} ₽ (в таблице выше его нет).`);
  console.log(`Итого: расход ${f(report.total.costRub)} ₽, приход ${f(report.total.revenueRub)} ₽, × ${f(report.total.multiple)}; с постоянными (${f(report.total.fixedRub)} ₽) — × ${f(report.total.multipleWithFixed)}.`);
  const hp = report.housePrices, age = hp.updatedAt ? Math.floor((now - Date.parse(hp.updatedAt)) / 86_400_000) : null;
  console.log(`Цены для сметы дома: ${age === null ? 'не собирались' : `городов ${hp.cities}, последний сбор ${hp.updatedAt.slice(0, 10)}`}${age === null || age > 10 ? ' — ⚠ проверьте таймер artstroy-house-prices (HOUSE_PRICES_WEEKLY=1)' : ''}.`);
  if (report.alerts.length) console.log(`⚠ Ниже ${target}×: ${report.alerts.join(', ')}.`);
}
process.exitCode = report.alerts.length ? 2 : 0;
