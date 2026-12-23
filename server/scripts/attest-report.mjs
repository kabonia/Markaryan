// Сколько запросов приходит без подтверждения подлинности приложения и пора ли включать строгий режим.
// node scripts/attest-report.mjs [дней=14] — читает DATA_DIR/attest.json, ничего не меняет.
import fs from 'node:fs';
import path from 'node:path';
import { config } from '../src/config.js';
import { calmDays, mode, READY, startupLine } from '../src/attest.js';

const days = Math.min(60, Math.max(1, Number(process.argv[2]) || 14));
let stats = {};
try { stats = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'attest.json'), 'utf8')).stats || {}; } catch { console.log('Счёта ещё нет: сервер не получал запросов к ИИ.'); process.exit(0); }
const percent = (ok, missing) => (ok + missing ? `${((missing / (ok + missing)) * 100).toFixed(1).replace('.', ',')} %` : '—');

console.log(startupLine());
console.log(['день'.padEnd(11), 'запросов'.padStart(9), 'без него'.padStart(9), 'доля'.padStart(8), 'телефонов без него'.padStart(20)].join(''));
const from = new Date(Date.now() - (days - 1) * 86_400_000).toISOString().slice(0, 10);
const builds = {};
for (const [day, s] of Object.entries(stats).filter(([day]) => day >= from).sort()) {
  console.log([day.padEnd(11), String(s.ok + s.missing).padStart(9), String(s.missing).padStart(9), percent(s.ok, s.missing).padStart(8), String(s.phones ? `${s.phones.missing} из ${s.phones.ok + s.phones.missing}` : '—').padStart(20)].join(''));
  for (const [name, b] of Object.entries(s.builds || {})) { (builds[name] ||= { ok: 0, missing: 0 }).ok += b.ok; builds[name].missing += b.missing; }
}
console.log('\nПо сборкам (без него — запросы без подтверждения):');
for (const [name, b] of Object.entries(builds).sort((a, b) => b[1].missing - a[1].missing)) console.log(`  ${name.padEnd(14)} всего ${String(b.ok + b.missing).padStart(6)}, без него ${String(b.missing).padStart(6)} (${percent(b.ok, b.missing)})`);

const calm = calmDays(stats);
console.log(`\nСпокойных дней подряд (меньше ${READY.share * 100} % без подтверждения): ${calm} из ${READY.days}.`);
if (mode() === 'strict') console.log('Строгий режим уже включён. Вернуть мягкий: ATTEST_MODE=soft и перезапуск.');
else if (calm >= READY.days) console.log('Можно включать: ATTEST_MODE=strict в .env и перезапуск. Вернуть — ATTEST_MODE=soft.');
else {
  const able = Object.entries(builds).filter(([name, b]) => Number(name) > 0 && b.ok > 0).map(([name]) => Number(name));
  console.log('Пока рано: старые сборки потеряли бы функции ИИ.');
  if (able.length) console.log(`Мягче: ATTEST_MODE=strict вместе с ATTEST_STRICT_FROM_BUILD=${Math.min(...able)} — строго только для сборок, которые подтверждать умеют, старым — как сейчас.`);
}
