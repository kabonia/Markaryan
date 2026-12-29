// Чьи цены возьмёт смета дома: свои, ближайшего города, медиана по городам или ориентир — честно и до расчёта. И сбор раз в
// неделю: служба ставится при обновлении сервера, а включает её владелец.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { startServer } from './with-server.js';

const { config } = await import('../src/config.js');
const house = await import('../src/house.js');
const tmp = (name) => fs.mkdtempSync(path.join(os.tmpdir(), `${name}-`));
const book = (city, lat, lon, day, typical = 900) => ({ city, lat, lon, updatedAt: `2026-12-${day}T03:00:00.000Z`, items: { brick: { low: 800, typical, high: 1100, sources: [{ url: 'https://x.test' }] } } });
const put = (b) => { const dir = path.join(config.dataDir, 'house-prices'); fs.mkdirSync(dir, { recursive: true }); const f = path.join(dir, `${house.slug(b.city)}.json`); fs.writeFileSync(`${f}.tmp`, JSON.stringify(b)); fs.renameSync(`${f}.tmp`, f); };
const params = { length: 10, width: 8, floors: 1, foundations: ['strip'], wall: 'gas400', roof: 'gable' };
const wording = (city, at = {}) => house.estimate({ ...params, city }, at).assumptions[0];

test('источник цен: ориентир → медиана → ближайший → свой; новые цены видны без перезапуска', () => {
  config.dataDir = tmp('house-prices');
  assert.deepEqual(house.pricesStatus(), { cities: 0, updatedAt: null });
  assert.deepEqual([house.priceSource({ city: 'Омск' }).coverage, house.priceSource({ city: 'Омск' }).cities, house.priceSource({ city: 'Омск' }).updatedAt], ['national', 0, null]);
  assert.match(wording('Омск'), /ориентир — по городам России цен пока нет/);
  assert.doesNotMatch(wording('Омск'), /медиана/);
  put(book('Краснодар', 45.04, 38.98, 10));
  assert.match(wording('Омск'), /ориентир/, 'один город — ещё не медиана');
  put(book('Сочи', 43.59, 39.72, 14));
  assert.match(wording('Омск'), /медиана по городам России \(2\)/);
  assert.deepEqual(house.priceSource({ city: 'Омск' }), { city: null, coverage: 'national', distanceKm: undefined, updatedAt: '2026-12-14T03:00:00.000Z', cities: 2 });
  const near = house.priceSource({ city: 'Адлер', lat: 43.43, lon: 39.92 });
  assert.deepEqual([near.city, near.coverage, near.distanceKm < 40], ['Сочи', 'nearby', true]);
  assert.deepEqual([house.priceSource({ city: 'сочи' }).coverage, house.priceSource({ city: 'сочи' }).updatedAt.slice(0, 10)], ['city', '2026-12-14']);
  assert.deepEqual(house.pricesStatus(), { cities: 2, updatedAt: '2026-12-14T03:00:00.000Z' });
});

test('GET /v1/house/prices — без токена, на пустой и странный запрос отвечает средними', async (t) => {
  const server = await startServer(t, { files: { 'house-prices/sochi.json': book('Сочи', 43.59, 39.72, 14) } });
  const ask = async (query) => (await server.api(null, 'GET', `/v1/house/prices${query}`)).body;
  assert.deepEqual(await ask('?city=%D0%A1%D0%BE%D1%87%D0%B8'), { city: 'Сочи', coverage: 'city', updatedAt: '2026-12-14T03:00:00.000Z', cities: 1 });
  assert.equal((await ask('')).coverage, 'national');
  assert.equal((await ask('?city=constructor&lat=abc&region=%F0%9F%98%80')).coverage, 'national');
  assert.match(server.log, /цены для сметы дома: городов 1, последний сбор 2026-12-14/);
  // Дом и навес в одном месте считаются по одной области — через маршрут, как спрашивает приложение.
  for (const [address, body] of [['/v1/house/estimate', { length: 10, width: 8 }], ['/v1/metal/estimate', { type: 'canopy', length: 6, width: 4, height: 2.7 }]]) {
    const work = async (place) => (await server.api(null, 'POST', address, { ...body, ...place })).body.sections[0].items[0].price.regional;
    assert.deepEqual([await work({ city: 'Химки', region: 'Московская область' }), await work({ city: 'Химки' })], [0.95, 0.8], address);
  }
});

test('GET /v1/house/prices/materials — только настоящие цены города, по списку из сметы', async (t) => {
  const server = await startServer(t, { files: { 'house-prices/sochi.json': book('Сочи', 43.59, 39.72, 14) } });
  const ask = async (query) => (await server.api(null, 'GET', `/v1/house/prices/materials${query}`)).body;
  const sochi = encodeURIComponent('Сочи');
  assert.deepEqual(await ask(`?city=${sochi}&codes=brick,laminate,w_brick,nothing,brick`),
    { city: 'Сочи', updatedAt: '2026-12-14T03:00:00.000Z', items: [{ code: 'brick', name: 'Кирпич керамический рядовой полнотелый', unit: 'шт', typical: 900, low: 800 }] });
  assert.deepEqual((await ask(`?city=${encodeURIComponent('Омск')}&codes=brick`)).items, [], 'чужие и средние цены за «подешевело» не выдаём');
  assert.equal((await ask(`?city=${encodeURIComponent('Адлер')}&lat=43.43&lon=39.92&codes=brick`)).items.length, 1, 'соседний город');
  assert.deepEqual((await ask('')).items, []);
});

// ---------- служба: кусок update.sh на подставных systemctl и папках ----------
const SCRIPT = fs.readFileSync(fileURLToPath(new URL('../deploy/update.sh', import.meta.url)), 'utf8');
const block = SCRIPT.match(/^HP=artstroy-house-prices;[\s\S]*?^# --- конец цен для сметы дома$/m)?.[0];
function install({ mode = 'systemd', env = 'PORT=8080\n', units = {}, prices = false } = {}) {
  assert.ok(block, 'кусок про цены дома есть в update.sh');
  const dir = tmp('update-prices'), sysd = path.join(dir, 'systemd'), bin = path.join(dir, 'bin'), app = path.join(dir, 'app');
  for (const d of [sysd, bin, path.join(app, 'data', 'house-prices')]) fs.mkdirSync(d, { recursive: true });
  for (const name of ['systemctl', 'docker']) fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >> "${dir}/calls"\n`, { mode: 0o755 });
  for (const [name, text] of Object.entries(units)) fs.writeFileSync(path.join(sysd, name), text);
  if (prices) fs.writeFileSync(path.join(app, 'data', 'house-prices', 'sochi.json'), '{}');
  fs.writeFileSync(path.join(dir, 'env'), env);
  const script = `set -uo pipefail\nMODE=${mode} S="${app}" ENVF="${dir}/env" SYSD="${sysd}" HPSRC="${fileURLToPath(new URL('../deploy', import.meta.url))}"\n${block}\n`;
  const r = spawnSync('bash', ['-c', script], { encoding: 'utf8', env: { PATH: `${bin}:${process.env.PATH}` } });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stderr, '');
  const read = (f) => { try { return fs.readFileSync(f, 'utf8'); } catch { return ''; } };
  return { out: r.stdout, calls: read(path.join(dir, 'calls')), service: read(path.join(sysd, 'artstroy-house-prices.service')), timer: read(path.join(sysd, 'artstroy-house-prices.timer')), app, dir };
}

test('update.sh: служба ставится со своими путями, но не включается, пока владелец не решил', () => {
  const off = install();
  assert.match(off.out, /сбор выключен\. Включить \(до \$6 в неделю с баланса OpenRouter\): echo HOUSE_PRICES_WEEKLY=1/);
  assert.match(off.out, /ещё не собирались/);
  assert.match(off.service, new RegExp(`WorkingDirectory=${off.app}\\nEnvironmentFile=${off.dir}/env\\nExecStart=\\S*node scripts/weekly-prices\\.mjs\\n`));
  assert.match(off.timer, /OnCalendar=Mon/);
  assert.doesNotMatch(off.calls, / enable/);
  const on = install({ env: 'HOUSE_PRICES_WEEKLY=1\n', prices: true });
  assert.match(on.calls, /systemctl enable --now artstroy-house-prices\.timer/);
  assert.match(on.out, /раз в неделю, понедельник 04:00 МСК/);
  assert.match(on.out, /городов 1, последний сбор \d{4}-\d\d-\d\d/);
  const docker = install({ mode: 'docker', env: 'HOUSE_PRICES_WEEKLY=1\n' });
  assert.match(docker.service, /ExecStart=\S*docker compose exec -T ai node scripts\/weekly-prices\.mjs/);
  assert.doesNotMatch(docker.service, /^EnvironmentFile/m);
  // Владелец уже поставил свой таймер руками — второй не нужен.
  const own = install({ units: { 'smetapro-prices.service': 'ExecStart=node scripts/weekly-prices.mjs\n' } });
  assert.match(own.out, /сбор уже настроен \(smetapro-prices\.service\)/);
  assert.equal(own.service, '');
});
