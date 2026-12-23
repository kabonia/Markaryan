// «Что нового» одним запросом: только своё, после метки, коротко; повтор с той же меткой — тот же ответ.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const ME = install(91), OTHER = install(92);
const uuid = (n) => `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`;
const at = (minutes) => new Date(Date.now() + minutes * 60_000).toISOString();
const seeded = () => {
  const job = (id, installId, status, more) => ({ id, installId, status, createdAt: at(-300), ...more });
  return {
    [`smeta-jobs/${uuid(1)}.json`]: job(uuid(1), ME, 'done', { title: 'Ванная', credits: 18, updatedAt: at(-50), result: {} }),
    [`smeta-jobs/${uuid(2)}.json`]: job(uuid(2), ME, 'failed', { title: 'Кухня', credits: 18, updatedAt: at(-49), error: 'сбой' }),
    [`smeta-jobs/${uuid(3)}.json`]: job(uuid(3), ME, 'quoted', { title: 'Не запускали', updatedAt: at(-48) }),
    [`smeta-jobs/${uuid(4)}.json`]: job(uuid(4), OTHER, 'done', { title: 'Чужая', credits: 18, updatedAt: at(-47), result: {} }),
    [`smeta-jobs/${uuid(5)}.json`]: job(uuid(5), ME, 'done', { title: 'Давно', credits: 18, updatedAt: at(-60 * 24 * 40), result: {} }),
    [`house-scans/${uuid(6)}/scan.json`]: job(uuid(6), ME, 'ready', { readyAt: at(-46), summary: {}, received: [] }),
    [`cad-jobs/${uuid(7)}/job.json`]: job(uuid(7), ME, 'ready', { title: 'План', formats: ['ifc'], readyAt: at(-45) }),
    [`photo3d/${uuid(8)}/job.json`]: job(uuid(8), ME, 'failed', { finishedAt: at(-44) }),
    [`media/${uuid(9)}/job.json`]: job(uuid(9), ME, 'done', { kind: 'walk', createdAt: at(-60), finishedAt: at(-43), files: [] }),
  };
};

test('всё новое по порядку, чужого нет, метка двигается, повтор — тот же ответ', async (t) => {
  const server = await startServer(t, { files: seeded(), env: { ATTEST_MODE: 'off', SUPPORT_ADMIN_KEY: 'admin-key-for-news' } });
  const news = async (who, since) => { const r = await server.api(who, 'GET', `/v1/news${since === undefined ? '' : `?since=${encodeURIComponent(since)}`}`); assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
  // Первый запрос — точка отсчёта, а не всё прошлое.
  const start = await news(ME);
  assert.deepEqual(start.items, []);
  assert.ok(Math.abs(Date.parse(start.mark) - Date.now()) < 5000);
  assert.deepEqual((await news(ME, 'вчера')).items, [], 'непонятная метка — тоже начало');

  const first = await news(ME, at(-100));
  assert.deepEqual(first.items.map((i) => [i.kind, i.title, i.status]), [['estimate', 'Ванная', 'done'], ['estimate', 'Кухня', 'failed'], ['house', '', 'done'], ['file', 'План', 'done'], ['item3d', '', 'failed'], ['video', '', 'done']]);
  assert.equal(first.mark, first.items.at(-1).at);
  assert.equal(JSON.stringify(first).includes(ME), false);
  assert.deepEqual(await news(ME, at(-100)), first);
  const quiet = await news(ME, first.mark);
  assert.deepEqual(quiet, { mark: first.mark, items: [] });
  assert.deepEqual((await news(OTHER, at(-100))).items.map((i) => i.title), ['Чужая']);
  assert.deepEqual((await news(ME, at(-60 * 24 * 90))).items.length, 6, 'старше месяца — не новость');

  // Мастер прислал цену и поменял её, менеджер ответил.
  const { body: tender } = await server.api(ME, 'POST', '/v1/tenders', { title: 'Плитка', city: 'Сочи', lines: [{ name: 'Плитка', unit: 'м²', quantity: 10 }] });
  const bid = (price, cookie) => fetch(`${server.base}/t/${tender.id}`, { method: 'POST', body: new URLSearchParams({ name: 'Олег', phone: '+79990000003', p0: price }), headers: cookie ? { cookie } : {} });
  const sent = await bid('1000');
  const price = await news(ME, first.mark);
  assert.deepEqual(price.items.map(({ kind, id, title, name, total, changed }) => ({ kind, id, title, name, total, changed })), [{ kind: 'price', id: tender.id, title: 'Плитка', name: 'Олег', total: 10_000, changed: false }]);
  await bid('900', sent.headers.get('set-cookie').split(';')[0]);
  const changed = await news(ME, price.mark);
  assert.deepEqual(changed.items.map((i) => [i.total, i.changed]), [[9000, true]]);
  const { body: ticket } = await server.api(ME, 'POST', '/v1/support/tickets', { text: 'Не открывается смета' });
  assert.deepEqual((await news(ME, changed.mark)).items, [], 'своё сообщение — не новость');
  const auth = { authorization: `Basic ${Buffer.from('a:admin-key-for-news').toString('base64')}` };
  const page = await (await fetch(`${server.base}/support/admin/${ticket.number}`, { headers: auth })).text();
  await fetch(`${server.base}/support/admin/${ticket.number}`, { method: 'POST', headers: auth, body: new URLSearchParams({ token: /name="token" value="([^"]+)"/.exec(page)[1], text: 'Починили, проверьте' }) });
  const answer = await news(ME, changed.mark);
  assert.deepEqual(answer.items.map(({ kind, id, text, count }) => ({ kind, id, text, count })), [{ kind: 'support', id: ticket.id, text: 'Починили, проверьте', count: 1 }]);
  assert.deepEqual((await news(OTHER, at(-100))).items.map((i) => i.title), ['Чужая']);

  // Удалили — новостей о том, чего нет, не будет.
  await server.api(ME, 'DELETE', `/v1/ai/cad/jobs/${uuid(7)}`);
  await server.api(ME, 'DELETE', `/v1/ai/house/scans/${uuid(6)}`);
  assert.equal((await news(ME, at(-100))).items.some((i) => i.kind === 'file' || i.kind === 'house'), false);
  await server.api(ME, 'POST', '/v1/account/delete', { confirm: true });
  assert.deepEqual((await news(ME, at(-100))).items, []);
  assert.equal((await server.api(null, 'GET', '/v1/news')).status, 400);
  assert.equal((await server.api(ME, 'POST', '/v1/news', {})).status, 404);
  let last;
  for (let i = 0; i < 60; i += 1) last = await server.api(ME, 'GET', '/v1/news');
  assert.deepEqual([last.status, last.body.code], [429, 'busy']);
});

test('задание закончилось при работающем сервере — видно сразу и после перезапуска', async (t) => {
  const bin = path.join(fs.mkdtempSync(path.join(process.env.TMPDIR || '/tmp', 'news-worker-')), 'python');
  fs.writeFileSync(bin, '#!/bin/sh\nexit 1\n', { mode: 0o755 });
  const server = await startServer(t, { env: { ATTEST_MODE: 'off', HOUSE_WORKER_PYTHON: bin, HOUSE_WORKER_DIR: path.dirname(bin), HOUSE_WORKER_SYSTEMD: 'off' } });
  const { mark } = (await server.api(ME, 'GET', '/v1/news')).body;
  const zip = Buffer.alloc(300, 1);
  const { body } = await server.api(ME, 'POST', '/v1/ai/house/scans', { bytes: zip.length, manifest: { lidar: true } });
  await server.api(ME, 'PUT', `/v1/ai/house/scans/${body.id}/parts/0`, zip);
  await server.api(ME, 'POST', `/v1/ai/house/scans/${body.id}/complete`, {});
  await server.api(ME, 'POST', `/v1/ai/house/scans/${body.id}/wait`, {});
  const items = async () => (await server.api(ME, 'GET', `/v1/news?since=${mark}`)).body.items.map((i) => [i.kind, i.id, i.status]);
  assert.deepEqual(await items(), [['house', body.id, 'failed']]);
  await server.restart();
  assert.deepEqual(await items(), [['house', body.id, 'failed']]);
});
