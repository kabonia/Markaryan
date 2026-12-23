// Ожидание одним запросом до конца: заголовки и пробелы — сразу, ответ — когда готово; связь закрыли — ждать перестаём.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { startServer, install, until } from './with-server.js';

const ME = install(81), OTHER = install(82);
const pause = (ms) => new Promise((r) => setTimeout(r, ms));
/** Обработчик‑заглушка: ждёт, пока в папке скана не появится `go`, и заканчивает так, как в нём сказано. */
function worker() {
  const bin = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'wait-worker-')), 'python');
  fs.writeFileSync(bin, `#!/bin/sh
for a in "$@"; do case "$a" in */scan.zip) d=$(dirname "$a");; esac; done
while [ ! -f "$d/go" ]; do [ -d "$d" ] || exit 1; sleep 0.05; done
[ "$(cat "$d/go")" = ok ] || { echo "FAIL мало кадров" >&2; exit 1; }
mkdir -p "$d/result"; echo '{"footprint":{"length":{"value":9}}}' > "$d/result/house.json"
`, { mode: 0o755 });
  return { HOUSE_WORKER_PYTHON: bin, HOUSE_WORKER_DIR: path.dirname(bin), HOUSE_WORKER_SYSTEMD: 'off' };
}
/** Запрос с ответом по частям: когда пришло что. */
function ask(base, id, url, body) {
  const seen = { status: 0, text: '', chunks: 0, headers: {}, request: null };
  seen.done = new Promise((resolve, reject) => {
    seen.request = http.request(base + url, { method: 'POST', headers: { 'X-Install-ID': id, 'Content-Type': 'application/json' } }, (res) => {
      Object.assign(seen, { status: res.statusCode, headers: res.headers });
      res.on('data', (chunk) => { seen.text += chunk; seen.chunks += 1; });
      res.on('end', () => resolve(seen));
      res.on('error', reject);
    }).on('error', reject);
    seen.request.end(JSON.stringify(body));
  });
  return seen;
}

test('макет дома: ждём до конца, связь живая, чужой и удалённый — не найден, лишние ожидания — отказ', async (t) => {
  const server = await startServer(t, { env: { ATTEST_MODE: 'off', WAIT_PING_MS: '40', ...worker() } });
  const zip = Buffer.alloc(300, 1);
  const scan = async () => {
    const { body } = await server.api(ME, 'POST', '/v1/ai/house/scans', { bytes: zip.length, manifest: { frames: 3, lidar: true } });
    await server.api(ME, 'PUT', `/v1/ai/house/scans/${body.id}/parts/0`, zip);
    await server.api(ME, 'POST', `/v1/ai/house/scans/${body.id}/complete`, {});
    return body.id;
  };
  const go = (id, how) => fs.writeFileSync(path.join(server.dir, 'house-scans', id, 'go'), how);
  const wait = (who, id, body = { until: 'end' }) => ask(server.base, who, `/v1/ai/house/scans/${id}/wait`, body);

  const first = await scan();
  const waiting = wait(ME, first);
  assert.ok(await until(() => waiting.text.length >= 3), 'связь живая');
  assert.equal(waiting.status, 200, 'заголовки — сразу');
  assert.equal(waiting.headers['x-accel-buffering'], 'no');
  assert.match(waiting.text, /^ {2,}$/, 'пока ждём — пробелы');
  // Прежний вид: без признака — обычный ответ, когда готово.
  const old = wait(ME, first, {});
  const stranger = await wait(OTHER, first).done;
  assert.deepEqual([JSON.parse(stranger.text).httpStatus, JSON.parse(stranger.text).error], [404, 'Скан не найден.']);
  go(first, 'ok');
  const answer = JSON.parse((await waiting.done).text);
  assert.deepEqual([answer.id, answer.status, answer.result.footprint.length.value], [first, 'ready', 9]);
  assert.equal(JSON.parse((await old.done).text).status, 'ready');
  const now = Date.now();
  assert.equal(JSON.parse((await wait(ME, first).done).text).status, 'ready');
  assert.ok(Date.now() - now < 1000, 'готово — ждать нечего');

  const second = await scan();
  const failed = wait(ME, second);
  await until(() => failed.status);
  go(second, 'нет');
  const bad = JSON.parse((await failed.done).text);
  assert.deepEqual([bad.status, /мало кадров/.test(bad.message)], ['failed', true]);

  // Скан удалили вместе со всеми данными — ожидание заканчивается, а не висит.
  const third = await scan();
  const cut = wait(ME, third);
  await until(() => cut.status);
  assert.equal((await server.api(ME, 'POST', '/v1/account/delete', { confirm: true })).status, 200);
  assert.equal(JSON.parse((await cut.done).text).httpStatus, 404);

  // Не больше четырёх сразу; закрыли связь — место освобождается.
  const fourth = await scan();
  const many = [1, 2, 3, 4].map(() => wait(ME, fourth));
  await until(() => many.every((one) => one.status === 200));
  assert.equal((await wait(ME, fourth).done).status, 429);
  many[0].done.catch(() => {});
  many[0].request.destroy();
  let again;
  for (let i = 0; i < 100 && again?.status !== 200; i += 1) {
    if (i) await pause(20); // сервер узнаёт об обрыве не в тот же миг
    again = wait(ME, fourth);
    await until(() => again.status);
  }
  assert.equal(again.status, 200);
  go(fourth, 'ok');
  for (const one of [...many.slice(1), again]) assert.equal(JSON.parse((await one.done).text).status, 'ready');
});

test('смета: ожидание с обрывом связи не оставляет следов, удаление — «не найдена»', async (t) => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'wait-smeta-'));
  const smeta = await import('../src/smeta.js');
  const { bell } = await import('../src/long-wait.js');
  let release;
  const held = new Promise((resolve) => { release = resolve; });
  smeta.setAgents({ json: async () => { await held; return { pages: [] }; } });
  t.after(() => { release(); smeta.setAgents(); });
  const { id } = smeta.quote({ text: 'Стяжка 20 м²', docs: [{ name: 'А', pages: [{ image: 'x'.repeat(200) }] }] }, ME);
  const gone = new AbortController();
  const waiting = smeta.wait(id, ME, 60_000, gone.signal);
  gone.abort();
  assert.equal((await waiting).status, 'quote');
  const cut = smeta.wait(id, ME, 60_000);
  await smeta.forgetInstall(ME);
  await assert.rejects(cut, (e) => e.status === 404);

  const one = bell();
  await one.wait('a', 10);
  const stop = new AbortController(); stop.abort();
  await one.wait('a', 60_000, stop.signal);
  const two = [one.wait('a', 60_000), one.wait('a', 60_000)];
  one.ring('b'); one.ring('a');
  await Promise.all(two);
  assert.equal(one.size(), 0);
});
